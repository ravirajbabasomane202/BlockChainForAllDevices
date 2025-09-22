import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../blockchain/block.dart';
import '../blockchain/transaction.dart';
import '../storage/state_store.dart';
import '../services/reward_service.dart';
import '../blockchain/consensus.dart';
import '../utils/logger.dart';
import '../utils/constants.dart';
import '../network/p2p_service.dart';
import '../network/message.dart';

class Blockchain {
  static final Blockchain _instance = Blockchain._internal();
  factory Blockchain() => _instance;
  Blockchain._internal();

  List<Block> chain = [];
  final Set<String> _chainHashes = {};
  List<Transaction> pendingTransactions = [];
  final Map<String, double> _balances = {}; // Cache for confirmed balances.
  final Set<String> _pendingTransactionIds = {};
  Consensus consensus = Consensus();
  Timer? _blockProposalTimer;
  Timer? _reportingTimer;

  Future<void> init() async {
    chain = await StateStore.getChain();

    // If the main chain is empty or invalid, try loading from the latest snapshot for recovery.
    if (chain.isEmpty || !await isValidChain()) {
      if (chain.isNotEmpty) { // Only log invalidity if it wasn't empty
        Logger.error('Main chain is invalid. Attempting to load from snapshot.');
      }
      final snapshotChain = await StateStore.getLatestSnapshot();
      if (snapshotChain.isNotEmpty) {
        chain = snapshotChain;
        // Re-validate the chain loaded from snapshot
        if (!await isValidChain()) {
          Logger.error('Snapshot is also invalid. Starting with a genesis block.');
          chain.clear(); // Clear invalid snapshot chain
        } else {
          Logger.log('Successfully loaded chain from snapshot.');
        }
      }
    }

    if (chain.isEmpty) {
      final gBlock = genesisBlock();
      chain.add(gBlock);
      _chainHashes.add(gBlock.hash);
      await StateStore.saveChain(chain);
    } else {
      _chainHashes.clear(); // Ensure hash set is rebuilt from loaded chain
      for (final block in chain) {
        _chainHashes.add(block.hash);
      }
      _rebuildBalancesFromChain(); // Rebuild balance cache from loaded chain.
    }

    // Sync any transactions that were queued while offline.
    await StateStore.syncOfflineTxs();
    await consensus.init();
    await RewardService().init();
    await reportStats(); // Initial report on startup
    _startBlockProposal();
    _startReporting();
  }

  Block genesisBlock() {
    return Block(
      index: 0,
      timestamp: DateTime.fromMillisecondsSinceEpoch(0), // Fixed for consistency.
      transactions: [],
      previousHash: '0',
      leaderId: 'genesis',
      contributionScore: 0.0,
    );
  }

  Future<void> addBlock(Block newBlock) async {
  if (await consensus.validateBlock(newBlock, chain.last)) {
    chain.add(newBlock);
    _chainHashes.add(newBlock.hash);

    final blockTxIds = newBlock.transactions.map((tx) => tx.id).toSet();
    pendingTransactions.removeWhere((tx) => blockTxIds.contains(tx.id));
    _pendingTransactionIds.removeWhere((id) => blockTxIds.contains(id));

    _updateBalances(newBlock.transactions);

    // ✅ Just await here, no assignment
    await StateStore.saveChain(chain);

    _chainHashes.clear();
    for (final block in chain) {
      _chainHashes.add(block.hash);
    }

    const snapshotInterval = 50;
    if (newBlock.index > 0 && newBlock.index % snapshotInterval == 0) {
      Logger.log('Block index ${newBlock.index} is a snapshot point. Creating snapshot...');
      await StateStore.saveSnapshot(chain);
    }

    await RewardService.distributeRewards(newBlock);
    await consensus.updateToNextLeader(newBlock.index + 1);
    Logger.log('Added block #${newBlock.index} by ${newBlock.leaderId}');
    await reportStats();
  } else {
    Logger.error('Failed to add block #${newBlock.index}');
  }
}


  Future<void> addTransaction(Transaction tx) async {
    if (await tx.isValid()) {
      if (_pendingTransactionIds.contains(tx.id)) return; // Duplicate check
      pendingTransactions.add(tx);
      _pendingTransactionIds.add(tx.id);
      if (await StateStore.isOnline()) {
        await P2PService.broadcast(TransactionMessage(tx));
      } else {
        await StateStore.queueTransaction(tx);
      }
      Logger.log('Added transaction ${tx.id}');
      await reportStats();
    } else {
      Logger.error('Invalid transaction ${tx.id}');
    }
  }

  Future<void> replaceChain(List<Block> newChain) async {
    if (newChain.length > chain.length) {
      Logger.log(
          'Received new chain of length ${newChain.length}. Current length: ${chain.length}. Validating...');

      // Backup original state
      final originalChain = List<Block>.from(chain);
      final originalChainHashes = Set<String>.from(_chainHashes);

      // Temporarily set new chain for validation
      chain = newChain;

      if (await isValidChain()) {
        // Validation successful, commit the changes

        // Pruning for mobile-friendliness
        if (chain.length > pruneAfter) {
          chain = chain.sublist(chain.length - pruneAfter);
          Logger.log(
              'Pruned received blockchain to the latest $pruneAfter blocks.');
        }

        _chainHashes.clear();
        for (final block in chain) {
          _chainHashes.add(block.hash);
        }

        // Rebuild the entire balance cache from the new, longer chain.
        _rebuildBalancesFromChain();

        await StateStore.saveChain(chain);

        // Remove pending transactions that are now in the new chain.
        final newChainTxIds =
            chain.expand((block) => block.transactions).map((tx) => tx.id).toSet();

        pendingTransactions.removeWhere((tx) => newChainTxIds.contains(tx.id));
        _pendingTransactionIds.removeWhere((txId) => newChainTxIds.contains(txId));

        Logger.log('Chain replaced with new valid longer chain.');
        await reportStats();
      } else {
        // Revert to the old chain if validation fails.
        chain = originalChain;
        _chainHashes.clear();
        _chainHashes.addAll(originalChainHashes);
        Logger.error('Received chain is invalid. Ignoring.');
      }
    } else {
      Logger.log('Received chain is not longer than current chain. Ignoring.');
    }
  }

  void _startBlockProposal() {
    // Optimized for mobile: run less frequently to save battery.
    // A 10-second interval is a good balance between responsiveness and energy efficiency.
    _blockProposalTimer = Timer.periodic(const Duration(seconds: 10), (timer) async {
      if (pendingTransactions.isNotEmpty &&
          await consensus.canMine(P2PService.localPeerId)) {
        final newBlock = await consensus.proposeBlock(
            pendingTransactions.map((tx) => tx.toJson()).toList(), chain.last);
        if (newBlock != null) {
          await addBlock(newBlock);
        }
      }
    });
  }

  void _startReporting() {
    _reportingTimer = Timer.periodic(const Duration(seconds: 10), (timer) async {
      await reportStats();
      // Sync any transactions that were queued while offline.
      await StateStore.syncOfflineTxs();
    });
  }

  Future<bool> isValidChain() async {
    for (int i = 1; i < chain.length; i++) {
      if (!await chain[i].isValid() || chain[i].previousHash != chain[i - 1].hash) {
        Logger.error('Invalid chain at block $i');
        return false;
      }
    }
    return true;
  }

  bool hasBlock(String hash) {
    return _chainHashes.contains(hash);
  }

  bool hasPendingTransaction(String txId) {
    return _pendingTransactionIds.contains(txId);
  }

  /// Calculates the balance for a given address.
  /// This is now optimized to use a cache for confirmed transactions
  /// and then applies pending transactions on top.
  double getBalance(String address) {
    // Start with the confirmed balance from the cache.
    double balance = _balances[address] ?? 0.0;

    // Adjust for pending transactions that aren't yet in a block.
    for (final tx in pendingTransactions) {
      if (tx.fromAddress == address) {
        balance -= tx.amount;
      }
      if (tx.toAddress == address) {
        balance += tx.amount;
      }
    }
    return balance;
  }

  // Rebuilds the entire balance cache by iterating through the current chain.
  void _rebuildBalancesFromChain() {
    _balances.clear();
    _updateBalances(chain.expand((block) => block.transactions).toList());
  }

  // Incrementally updates the balance cache from a list of transactions.
  void _updateBalances(List<Transaction> txs) {
    for (final tx in txs) {
      // 'network' is a source of funds (rewards, faucet) and doesn't have a balance.
      if (tx.fromAddress != 'network') {
        _balances.update(tx.fromAddress, (val) => val - tx.amount, ifAbsent: () => -tx.amount);
      }
      _balances.update(tx.toAddress, (val) => val + tx.amount, ifAbsent: () => tx.amount);
    }
  }

  void dispose() {
    _blockProposalTimer?.cancel();
    _reportingTimer?.cancel();
  }

  Future<void> reportStats() async {
    // Don't report if we don't have a peer ID yet.
    if (P2PService.localPeerId.isEmpty) return;

    final stats = {
      'peer_id': P2PService.localPeerId,
      'stats': {
        'chain_length': chain.length,
        'latest_block': chain.isNotEmpty ? chain.last.toJson() : null,
        'pending_transactions': pendingTransactions.length,
      },
    };
    try {
      final response = await http.post(
        Uri.parse('$bootstrapServerUrl/api/network_stats'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(stats),
      );
      
      if (response.statusCode == 200) {
        Logger.log('Reported stats to server');
      } else {
        // Log as a regular message, not an error, since this endpoint is optional.
        Logger.log('Could not report stats to server (status ${response.statusCode}). This is expected if the server does not support it.');
      }
    } catch (e) {
      Logger.error('Failed to report stats: $e');
    }
  }
}
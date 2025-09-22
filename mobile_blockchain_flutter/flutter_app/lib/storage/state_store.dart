import 'dart:io';
import '../blockchain/block.dart';
import '../blockchain/blockchain.dart';
import '../blockchain/crypto.dart';
import '../blockchain/transaction.dart';
import '../utils/logger.dart';
import 'db_service.dart';

class StateStore {
  static Future<void> saveChain(List<Block> chain) async {
    await DbService.saveChain(chain);
  }

  static Future<List<Block>> getChain() async {
    return await DbService.getChain();
  }

  static Future<void> saveSnapshot(List<Block> chain) async {
    if (chain.isEmpty) return;
    final latestBlockIndex = chain.last.index;
    final snapshotKey = 'snapshot_$latestBlockIndex';
    // With TypeAdapters, we can save the List<Block> directly.
    await DbService.saveValue(snapshotKey, chain);
    await DbService.saveValue('snapshot_latest_index', latestBlockIndex);
    Logger.log('Saved snapshot at block index $latestBlockIndex.');
  }

  static Future<List<Block>> getLatestSnapshot() async {
    final latestSnapshotIndex =
        await DbService.getValue('snapshot_latest_index') as int?;
    if (latestSnapshotIndex == null) {
      return [];
    }
    final snapshotKey = 'snapshot_$latestSnapshotIndex';
    // The data is stored as List<Block>, but Hive reads it as List<dynamic>
    final snapshotData = await DbService.getValue(snapshotKey) as List?;
    if (snapshotData == null) {
      Logger.error(
          'Found latest snapshot index $latestSnapshotIndex but failed to load snapshot data.');
      return [];
    }
    Logger.log('Loading chain from snapshot at index $latestSnapshotIndex.');
    return snapshotData.cast<Block>().toList();
  }

  static Future<void> queueTransaction(Transaction tx) async {
    await DbService.queueTransaction(tx);
  }

  static Future<bool> isOnline() async {
    const List<String> hosts = [
      'google.com',
      'cloudflare.com',
      '1.1.1.1', // Cloudflare DNS
      '8.8.8.8', // Google DNS
    ];
    for (final host in hosts) {
      try {
        final result = await InternetAddress.lookup(host);
        if (result.isNotEmpty && result[0].rawAddress.isNotEmpty) {
          return true; // Connected
        }
      } on SocketException catch (_) {
        // Try next host
      }
    }
    return false; // Not connected
  }

  static Future<void> syncOfflineTxs() async {
    if (!await isOnline()) return;
    final queuedTxs = await DbService.getQueuedTransactions();
    if (queuedTxs.isEmpty) return;
    Logger.log('Found ${queuedTxs.length} queued transactions. Syncing...');
    final blockchain = Blockchain();
    await CryptoService.loadKeyPair(); // Ensure keys are loaded for signing
    for (final tx in queuedTxs) {
      if (blockchain.chain.any((block) =>
          block.transactions.any((blockTx) => blockTx.id == tx.id))) {
        Logger.log('Skipping already processed transaction: ${tx.id}');
        continue;
      }
      if (tx.isOffline) {
        Logger.log('Signing offline transaction: ${tx.id}');
        await tx.sign();
        tx.isOffline = false;
      }
      await blockchain.addTransaction(tx);
    }
    await DbService.clearQueue();
    Logger.log('Offline transaction queue cleared.');
  }
}
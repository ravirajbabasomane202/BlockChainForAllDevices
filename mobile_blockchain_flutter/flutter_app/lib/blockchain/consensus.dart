import '../blockchain/block.dart';
import '../network/p2p_service.dart';
import '../blockchain/blockchain.dart';
import '../blockchain/transaction.dart';
import '../services/reward_service.dart';
import '../utils/logger.dart';
import '../network/bootstrap.dart';
import '../network/message.dart';
import '../blockchain/blockchain.dart';

class Consensus {
  String currentLeader = '';
  List<String> peerIds = []; // This is now a cache, refreshed from the bootstrap server.
  static const double minContributionScore = 5.0; // Minimum score to mine
  // A generous upper bound for contribution scores to prevent abuse or overflow issues.
  // This is a sanity check, as the score can grow indefinitely with uptime.
  static const double maxContributionScore = 100000.0;

  Future<void> init() async {
    // Initialize with the current state of the network.
    await _updatePeerList();
    if (peerIds.isNotEmpty) {
      // Set leader for the next block to be mined.
      final nextBlockIndex = 
          Blockchain().chain.isNotEmpty ? Blockchain().chain.last.index + 1 : 0;
      currentLeader = _getLeaderForIndex(nextBlockIndex, peerIds);
    }
  }

  /// Fetches and sorts the peer list from the bootstrap server to ensure a
  /// deterministic order across all nodes.
  Future<void> _updatePeerList() async {
    peerIds = await P2PService.getPeers();
    peerIds.sort();
  }

  /// Calculates the deterministic leader for a given block index.
  /// The leader is chosen from the sorted list of peers in a round-robin fashion.
  String _getLeaderForIndex(int index, List<String> peers) {
    if (peers.isEmpty) return '';
    // Using modulo ensures we cycle through the peer list.
    return peers[index % peers.length];
  }

  Future<bool> validateBlock(Block block, Block previous) async {
    // Validate block structure, transactions, and chain continuity
    if (!await block.isValid()) {
      Logger.error('Invalid block structure for block ${block.index}');
      return false;
    }
    if (block.previousHash != previous.hash) {
      Logger.error('Invalid previous hash for block ${block.index}');
      return false;
    }
    if (block.index != previous.index + 1) {
      Logger.error('Invalid index for block ${block.index}');
      return false;
    }
    // Proof-of-contribution validation
    final contributionScore = await RewardService.calculateContribution();
    if (contributionScore < minContributionScore) {
      Logger.error('Insufficient contribution score for block ${block.index} from peer ${block.leaderId}');
      return false;
    }
    // Ensure the block's leader has sufficient contribution score
    if (block.contributionScore < minContributionScore) {
      Logger.error('Insufficient contribution score for block ${block.index} by ${block.leaderId}');
      return false;
    }
    // Sanity check for an excessively high score.
    if (block.contributionScore > maxContributionScore) {
      Logger.error('Excessive contribution score for block ${block.index} by ${block.leaderId}. Score: ${block.contributionScore}');
      return false;
    }
    // Robust leader validation: Calculate the expected leader for this block index
    // based on a canonical, sorted list of peers from the bootstrap server.
    final allPeers = await BootstrapService.getPeers();
    if (allPeers.isEmpty) {
      Logger.error('Cannot validate leader for block ${block.index}: no peers found.');
      return false;
    }
    allPeers.sort();

    final expectedLeader = _getLeaderForIndex(block.index, allPeers);

    if (block.leaderId != expectedLeader) {
      Logger.error(
          'Block ${block.index} rejected: proposed by ${block.leaderId}, but expected leader was $expectedLeader.');
      // This strict check prevents forks due to inconsistent leader state.
      return false;
    }

    return true;
  }

  /// Replaces `rotateLeader`. It's now async and deterministically sets the
  /// leader for the next block based on its index.
  Future<void> updateToNextLeader(int nextBlockIndex) async {
    await _updatePeerList();
    if (peerIds.isEmpty) {
      Logger.error('Peer list is empty, cannot rotate leader.');
      currentLeader = '';
      return;
    }
    if (peerIds.isEmpty) {
      currentLeader = '';
      return;
    }
    currentLeader = _getLeaderForIndex(nextBlockIndex, peerIds);
    Logger.log('Leader for block #$nextBlockIndex is now $currentLeader');

    // Broadcasting the new leader helps other peers sync their state faster.
    await P2PService.broadcast(LeaderRotationMessage(currentLeader));
  }

  bool canPropose(String peerId) {
    // Quick synchronous check against the cached leader state.
    return peerId == currentLeader;
  }

  Future<bool> canMine(String peerId) async {
    // To determine if this peer can mine the *next* block, we must calculate
    // the leader for that block's index deterministically.
    await _updatePeerList(); // Get the latest peer list.
    if (peerIds.isEmpty) return false;

    final nextBlockIndex = Blockchain().chain.last.index + 1;
    final nextLeader = _getLeaderForIndex(nextBlockIndex, peerIds);
    currentLeader = nextLeader; // Update local state

    if (peerId != nextLeader) {
      return false;
    }
    final score = await RewardService.calculateContribution();
    if (score < minContributionScore) {
      Logger.log('Peer $peerId cannot mine: contribution score $score < $minContributionScore');
      return false;
    }
    return true;
  }

  Future<Block?> proposeBlock(List<dynamic> pendingTxs, Block lastBlock) async {
    final List<Transaction> transactions = pendingTxs.map((txJson) => Transaction.fromJson(txJson)).toList();
    // `canMine` now handles the robust leader check.
    if (!await canMine(P2PService.localPeerId)) {
      Logger.log('Peer ${P2PService.localPeerId} not eligible to mine');
      return null;
    }
  
    double score = await RewardService.calculateContribution();
    Block newBlock = Block(
      index: lastBlock.index + 1,
      timestamp: DateTime.now(),
      transactions: pendingTxs.map((txJson) => Transaction.fromJson(txJson)).toList(),
      previousHash: lastBlock.hash,
      leaderId: P2PService.localPeerId, // Validated by canMine
      contributionScore: score,
    );

    Logger.log('Proposed block #${newBlock.index} by ${newBlock.leaderId} with score $score');
    await P2PService.broadcast(BlockMessage(newBlock));
    return newBlock;
  }
}
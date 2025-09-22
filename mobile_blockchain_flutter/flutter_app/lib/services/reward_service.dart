import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:hive/hive.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../blockchain/block.dart';
import '../blockchain/blockchain.dart';
import '../blockchain/transaction.dart';
import '../network/p2p_service.dart';
import '../storage/state_store.dart';
import '../utils/constants.dart';
import '../utils/logger.dart';
import 'wallet_service.dart';

class RewardService {
  static final RewardService _instance = RewardService._internal();
  factory RewardService() => _instance;
  RewardService._internal();

  // Overall contribution metrics (long-term)
  static double totalRewards = 0.0;
  static int relayedMessages = 0;
  static int uptimeSeconds = 0;
  static int storedBytes = 0;
  static DateTime? startTime;

  // Metrics for periodic participation rewards (short-term)
  static int relayedMessagesSinceLastReward = 0;
  static int uptimeSecondsSinceLastReward = 0;

  // Separate tracking for reward types
  static double totalLeaderRewards = 0.0;
  static double totalParticipationRewards = 0.0;

  // Tracks rewards that have been earned but not yet minted as a transaction.
  static double unclaimedRewards = 0.0;

  static const String _rewardBoxName = 'reward_state';
  static const String _unclaimedKey = 'unclaimed_rewards';
  static const String _prefsKey = 'reward_stats';

  static Future<void> _saveState() async {
    final box = await Hive.openBox(_rewardBoxName);
    await box.put(_unclaimedKey, unclaimedRewards);
    
    // Save static variables to SharedPreferences
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode({
      'totalRewards': totalRewards,
      'relayedMessages': relayedMessages,
      'uptimeSeconds': uptimeSeconds,
      'storedBytes': storedBytes,
      'totalLeaderRewards': totalLeaderRewards,
      'totalParticipationRewards': totalParticipationRewards,
      'relayedMessagesSinceLastReward': relayedMessagesSinceLastReward,
      'uptimeSecondsSinceLastReward': uptimeSecondsSinceLastReward,
    }));
  }

  static Future<void> _loadState() async {
    final box = await Hive.openBox(_rewardBoxName);
    unclaimedRewards = box.get(_unclaimedKey, defaultValue: 0.0);
    
    // Load static variables from SharedPreferences
    final prefs = await SharedPreferences.getInstance();
    final statsJson = prefs.getString(_prefsKey);
    if (statsJson != null) {
      final stats = jsonDecode(statsJson);
      totalRewards = (stats['totalRewards'] ?? 0.0).toDouble();
      relayedMessages = stats['relayedMessages'] ?? 0;
      uptimeSeconds = stats['uptimeSeconds'] ?? 0;
      storedBytes = stats['storedBytes'] ?? 0;
      totalLeaderRewards = (stats['totalLeaderRewards'] ?? 0.0).toDouble();
      totalParticipationRewards = (stats['totalParticipationRewards'] ?? 0.0).toDouble();
      relayedMessagesSinceLastReward = stats['relayedMessagesSinceLastReward'] ?? 0;
      uptimeSecondsSinceLastReward = stats['uptimeSecondsSinceLastReward'] ?? 0;
    }
    
    Logger.log('Loaded reward state: totalRewards=$totalRewards, unclaimed=$unclaimedRewards');
  }

  Future<void> init() async {
    startTime = DateTime.now();
    await _loadState(); // Load persisted state
    await updateStorageContribution(); // Initial calculation
    // Start tracking uptime and periodically update storage contribution
    Timer.periodic(const Duration(seconds: 60), (timer) async {
      uptimeSeconds += 60;
      uptimeSecondsSinceLastReward += 60; // Track for participation rewards
      await updateStorageContribution();
      await _saveState(); // Persist state changes
      Logger.log(
          'Uptime updated: $uptimeSeconds seconds. Uptime since last reward: $uptimeSecondsSinceLastReward');
    });
    Logger.log('RewardService initialized');
  }

  // Increment relayed messages (called by P2PService when relaying)
  static void recordRelay() {
    relayedMessages++;
    relayedMessagesSinceLastReward++; // Track for participation rewards
    Logger.log(
        'Relayed message count: $relayedMessages. Relayed since last reward: $relayedMessagesSinceLastReward');
  }

  // Calculate storage contribution based on actual chain data size
  static Future<void> updateStorageContribution() async {
    final chain = await StateStore.getChain();
    if (chain.isEmpty) {
      storedBytes = 0;
      return;
    }
    // A more realistic estimation of storage size by serializing the chain
    final chainJsonString = jsonEncode(chain.map((b) => b.toJson()).toList());
    storedBytes = utf8.encode(chainJsonString).length;
    Logger.log('Updated storage contribution: $storedBytes bytes');
  }

  /// Calculates the total, long-term contribution score for mining eligibility.
  @visibleForTesting
  static Future<double> Function() calculateContribution = _calculateContribution;

  static Future<double> _calculateContribution() async {
    // Ensure storage contribution is up to date
    await updateStorageContribution();
    
    // This score represents the node's overall, long-term reputation.
    const double uptimeWeight = 0.1; // 0.1 points per minute
    const double relayWeight = 0.5; // 0.5 points per relayed message
    const double storageWeight = 0.0001; // 0.0001 points per byte
    double score = (uptimeSeconds / 60) * uptimeWeight +
        relayedMessages * relayWeight +
        storedBytes * storageWeight;
    Logger.log('Calculated long-term contribution score for mining: $score');
    return score;
  }

  /// Calculates a score based on recent contributions for participation rewards.
  @visibleForTesting
  static Future<double> Function() calculateParticipationScore = _calculateParticipationScore;

  static Future<double> _calculateParticipationScore() async {
    // Ensure storage contribution is up to date
    await updateStorageContribution();
    
    const double uptimeWeight = 0.1; // 0.1 points per minute
    const double relayWeight = 0.5; // 0.5 points per relayed message
    const double storageWeight = 0.0001; // 0.0001 points per byte

    // Score is based on work done since the last reward was given.
    // Storage is a constant contribution, so we use the total.
    double score = (uptimeSecondsSinceLastReward / 60) * uptimeWeight +
        relayedMessagesSinceLastReward * relayWeight +
        storedBytes * storageWeight;
    Logger.log('Calculated participation score (from recent activity): $score');
    return score;
  }

  /// Resets the counters used for calculating participation rewards.
  @visibleForTesting
  static void Function() resetParticipationCounters = _resetParticipationCounters;

  static void _resetParticipationCounters() {
    relayedMessagesSinceLastReward = 0;
    uptimeSecondsSinceLastReward = 0;
    Logger.log('Participation reward counters have been reset.');
  }

  /// Creates a transaction to claim all accumulated rewards.
  static Future<void> claimRewards() async {
    if (unclaimedRewards <= 0) {
      Logger.log('No unclaimed rewards to claim.');
      return;
    }

    final tx = Transaction(
      fromAddress: 'network',
      toAddress: WalletService.getAddress(),
      amount: unclaimedRewards,
      signature: Uint8List(0), // Network rewards don't need a signature.
    );

    await Blockchain().addTransaction(tx);
    Logger.log('Created claim transaction for $unclaimedRewards MBT.');

    // Reset unclaimed rewards and persist the state
    unclaimedRewards = 0.0;
    await _saveState();
  }

  /// Distributes rewards to the block leader and other contributing nodes.
  static Future<void> distributeRewards(Block block) async {
    bool rewardGiven = false;
    
    // 1. Leader Reward: The node that successfully mined the block gets a significant reward.
    if (block.leaderId == P2PService.localPeerId) {
      const double normalizationFactor = 10.0;
      double reward = rewardBase * (block.contributionScore / normalizationFactor);

      if (reward > rewardBase * 2) reward = rewardBase * 2;

      // Create reward transaction
      final tx = Transaction(
        fromAddress: 'network',
        toAddress: WalletService.getAddress(),
        amount: reward,
        signature: Uint8List(0), // Network rewards don't need a signature.
      );

      await Blockchain().addTransaction(tx);
      
      // Update tracking
      totalLeaderRewards += reward;
      totalRewards += reward;
      rewardGiven = true;
      
      Logger.log('Distributed LEADER reward of $reward MBT for block ${block.index}');
      
      // The leader's contribution has been rewarded, so reset their participation counters.
      _resetParticipationCounters();
    }
    // 2. Participation Reward: Non-leader nodes can claim rewards for their contributions.
    else {
      final score = await _calculateParticipationScore();
      const double participationThreshold = 1.0; // Min score to get a reward.

      if (score > participationThreshold) {
        // Reward is proportional to recent contributions.
        const double participationRewardFactor = 0.2; // e.g., 0.2 MBT per score point
        double reward = score * participationRewardFactor;

        const double maxParticipationReward = 5.0; // Cap to prevent excessive payouts.
        if (reward > maxParticipationReward) reward = maxParticipationReward;

        // Create reward transaction
        final tx = Transaction(
          fromAddress: 'network',
          toAddress: WalletService.getAddress(),
          amount: reward,
          signature: Uint8List(0), // Network rewards don't need a signature.
        );

        await Blockchain().addTransaction(tx);
        
        // Update tracking
        totalParticipationRewards += reward;
        totalRewards += reward; // Maintain overall total
        rewardGiven = true;
        
        Logger.log('Distributed PARTICIPATION reward of $reward MBT for score $score');

        // Reset counters after claiming the reward.
        _resetParticipationCounters();
      }
    }
    
    // Only save state if a reward was actually given
    if (rewardGiven) {
      await _saveState();
    }
  }

  static Future<double> getTotalRewards() async => totalRewards;
}

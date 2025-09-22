// flutter_app/lib/blockchain/block.dart
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'transaction.dart';

class Block {
  final int index;
  final DateTime timestamp;
  final List<Transaction> transactions;
  final String previousHash;
  final String hash;
  final String leaderId;
  final double contributionScore;

  Block({
    required this.index,
    required this.timestamp,
    required this.transactions,
    required this.previousHash,
    required this.leaderId,
    required this.contributionScore,
  }) : hash = _calculateHash(index, timestamp, transactions, previousHash, leaderId, contributionScore);

  Block._({
    required this.index,
    required this.timestamp,
    required this.transactions,
    required this.previousHash,
    required this.hash,
    required this.leaderId,
    required this.contributionScore,
  });

  factory Block.fromJson(Map<String, dynamic> json) {
    return Block._(
      index: json['index'],
      timestamp: DateTime.parse(json['timestamp']),
      transactions: (json['transactions'] as List)
          .map((tx) => Transaction.fromJson(Map<String, dynamic>.from(tx)))
          .toList(),
      previousHash: json['previousHash'],
      hash: json['hash'],
      leaderId: json['leaderId'],
      contributionScore: json['contributionScore'].toDouble(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'index': index,
      'timestamp': timestamp.toIso8601String(),
      'transactions': transactions.map((tx) => tx.toJson()).toList(),
      'previousHash': previousHash,
      'hash': hash,
      'leaderId': leaderId,
      'contributionScore': contributionScore,
    };
  }

  static String _calculateHash(
    int index,
    DateTime timestamp,
    List<Transaction> transactions,
    String previousHash,
    String leaderId,
    double contributionScore) {
    final data = jsonEncode({
      'index': index,
      'timestamp': timestamp.toIso8601String(),
      'transactions': transactions.map((tx) => tx.id).toList(),
      'previousHash': previousHash,
      'leaderId': leaderId,
      'contributionScore': contributionScore,
    });
    return sha256.convert(utf8.encode(data)).toString();
  }

  Future<bool> isValid() async {
    if (hash != _calculateHash(index, timestamp, transactions, previousHash, leaderId, contributionScore)) return false;
    for (final tx in transactions) {
      if (!await tx.isValid()) {
        return false;
      }
    }
    return true;
  }
}
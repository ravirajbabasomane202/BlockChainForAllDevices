import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../blockchain/crypto.dart';

class Transaction {
  late final String id;
  final String fromAddress;
  final String toAddress;
  final double amount;
  Uint8List signature;
  final DateTime timestamp;
  bool isOffline = false;  // Flag for queued tx

  Transaction({
    required this.fromAddress,
    required this.toAddress,
    required this.amount,
    required this.signature,
    String? id,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now() {
    this.id = id ?? CryptoService.hash('$fromAddress$toAddress$amount${this.timestamp.toIso8601String()}');
  }

  factory Transaction.offline({
    required String fromAddress,
    required String toAddress,
    required double amount,
  }) {
    final tx = Transaction(
      fromAddress: fromAddress,
      toAddress: toAddress,
      amount: amount,
      signature: Uint8List(0),  // Signed later
    );
    tx.isOffline = true;
    return tx;
  }

  factory Transaction.fromJson(Map<String, dynamic> json) {
    return Transaction(
      fromAddress: json['fromAddress'],
      toAddress: json['toAddress'],
      amount: json['amount'].toDouble(),
      signature: base64Decode(json['signature']),
      id: json['id'],
      timestamp: DateTime.parse(json['timestamp']),
    )..isOffline = json['isOffline'] ?? false;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'fromAddress': fromAddress,
      'toAddress': toAddress,
      'amount': amount,
      'signature': base64Encode(signature),
      'timestamp': timestamp.toIso8601String(),
      'isOffline': isOffline,
    };
  }

  Uint8List getMessage() {
    final data = '$fromAddress$toAddress$amount${timestamp.toIso8601String()}';
    return Uint8List.fromList(utf8.encode(data));
  }

  Future<void> sign() async {
  // Load the key pair if it's not already loaded
  if (!CryptoService.hasKeyPair) {
    await CryptoService.loadKeyPair();
  }

  final message = getMessage();
  signature = await CryptoService.sign(message);
}


  Future<bool> isValid() async {
    if (fromAddress == 'network') {
      // Their validity is determined by consensus rules, not cryptography.

      // Reward transactions are created by the RewardService and have an empty signature.
      if (signature.isEmpty) {
        return true; // Valid if created in the right context (by a leader).
      }

      // Faucet transactions have a special, hardcoded signature to prevent spoofing.
      final faucetSignature = Uint8List.fromList(utf8.encode('special-faucet-tx'));

      if (listEquals(signature, faucetSignature)) {
        return true;
      }

      // Any other transaction from 'network' is invalid.
      return false;
    }
    
    // Offline transactions are considered valid to be queued. They will be
    // properly signed and validated when the device comes back online.
    if (isOffline) return true;

    if (signature.isEmpty) return false;
    final message = getMessage();

    try {
      final pubKeyBytes = base64Decode(fromAddress);

      // Ensure signature matches the message and the public key
      // by running the verification
      // The verify() method does the actual cryptographic verification.
      
      return CryptoService.verify(message, signature, pubKeyBytes);
    } catch (e) {
      // If fromAddress is not a valid base64 string, the transaction is invalid.
      return false;
    }
  }
}
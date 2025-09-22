import 'dart:convert';
import 'dart:typed_data';

import '../blockchain/blockchain.dart';
import '../blockchain/transaction.dart';
import '../utils/logger.dart';

class FaucetService {
  // A hardcoded, non-cryptographic "signature" to identify faucet transactions.
  // This prevents any peer from spoofing faucet transactions. In a real-world
  // scenario, the faucet would be a separate service with its own cryptographic key.
  static final Uint8List _faucetSignature =
      Uint8List.fromList(utf8.encode('special-faucet-tx'));

  static Future<void> requestTestTokens(String toAddress, double amount) async {
    final tx = Transaction(
      fromAddress: 'network', // Network-issued tokens
      toAddress: toAddress,
      amount: amount,
      signature: _faucetSignature, // Special signature for faucet tx
    );
    await Blockchain().addTransaction(tx);
    Logger.log('Faucet issued $amount MBT to $toAddress');
  }
}
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../blockchain/transaction.dart';
import '../../network/p2p_service.dart';
import '../../services/wallet_service.dart';
import '../../utils/logger.dart';

class QrScreen extends StatefulWidget {
  const QrScreen({super.key});

  @override
  State<QrScreen> createState() => _QrScreenState();
}

class _QrScreenState extends State<QrScreen> {
  final MobileScannerController cameraController = MobileScannerController();
  bool _isScanning = true;
  String? _transactionQrData;

  // For showing own QR to receive payment
  final String _receiveQrData = WalletService.getAddress();

  @override
  void initState() {
    super.initState();
    _requestCameraPermission();
  }

  Future<void> _requestCameraPermission() async {
    final status = await Permission.camera.request();
    if (status != PermissionStatus.granted && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Camera permission is required to scan QR codes.')),
      );
    }
  }
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('QR Pay')),
      body: Column(
        children: [
          Expanded(
            flex: 2,
            child: _isScanning
                ? MobileScanner(
                    controller: cameraController,
                    onDetect: _handleScan,
                  )
                : Center(
                    child: QrImageView(
                      data: _transactionQrData ?? _receiveQrData,
                      version: QrVersions.auto,
                      size: 200.0,
                    ),
                  ),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ElevatedButton(
                  onPressed: () => setState(() {
                    _isScanning = !_isScanning;
                    _transactionQrData =
                        null; // Clear any old transaction QR to show personal QR
                  }),
                  child: Text(_isScanning ? 'Show My QR' : 'Scan a QR'),
                ),
                const SizedBox(height: 8),
                Text(_isScanning
                    ? 'Scan a QR to pay or receive an offline transaction.'
                    : 'Show your QR to receive a payment.'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _handleScan(BarcodeCapture capture) {
    if (!_isScanning || capture.barcodes.isEmpty) {
      return; // Prevent multiple scans or processing empty captures
    }

    final String? code = capture.barcodes.first.rawValue;
    if (code != null && code.isNotEmpty) {
      // Stop scanning to process the code
      setState(() {
        _isScanning = false;
      });
      _processQrCode(code.trim());
    }
  }

  Future<void> _processQrCode(String code) async {
    try {
      // Case 1: Scanned a full offline transaction (handshake receive)
      if (code.startsWith('TX:')) {
        await _handleOfflineTransaction(code);
      }
      // Case 2: Scanned a payment request (handshake pay) or simple address
      else {
        await _handlePaymentRequest(code);
      }
    } catch (e) {
      Logger.error('Failed to process QR code: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Invalid or unsupported QR code.')));
        // Re-enable scanning after an error
        setState(() {
          _isScanning = true;
        });
      }
    }
  }

  Future<void> _handleOfflineTransaction(String code) async {
    final txJsonString = code.substring(3);
    final tx = Transaction.fromJson(jsonDecode(txJsonString));

    // Queue the offline transaction. It will be broadcast when online.
    await P2PService.receiveOfflineTransaction(tx);

    if (mounted) {
      final senderName = await WalletService.getContactName(tx.fromAddress);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Received ${tx.amount} MBT from $senderName offline!')));
      Navigator.of(context).pop(); // Go back after success
    }
  }

  Future<void> _handlePaymentRequest(String code) async {
    String toAddress;
    double amount = 0.0;

    if (code.startsWith('MBT:')) {
      final parts = code.split(':');
      if (parts.length < 2 || parts[1].isEmpty) {
        throw const FormatException('Invalid payment request: Missing address.');
      }
      toAddress = parts[1];
      if (parts.length == 3) {
        final parsedAmount = double.tryParse(parts[2]);
        if (parsedAmount == null || parsedAmount <= 0) {
          throw const FormatException('Invalid payment request: Invalid amount.');
        }
        amount = parsedAmount;
      } else if (parts.length > 3) {
        throw const FormatException('Invalid payment request: Malformed QR data.');
      }
    } else {
      // Fallback for simple address QR.
      toAddress = code;
    }

    // Create the transaction to be shown as a QR
    await _createAndShowTransactionQr(toAddress, amount);
  }

  Future<void> _createAndShowTransactionQr(
      String toAddress, double amount) async {
    final tx =
        await WalletService.createTransaction(toAddress: toAddress, amount: amount);

    // Show the transaction as a QR code for the other person to scan
    setState(() {
      _transactionQrData = 'TX:${jsonEncode(tx.toJson())}';
    });

    if (mounted) {
      final recipientName = await WalletService.getContactName(toAddress);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text('Show this QR to $recipientName to complete the payment.')));
    }
  }

  @override
  void dispose() {
    cameraController.dispose();
    super.dispose();
  }
}
import 'dart:typed_data';

import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../blockchain/blockchain.dart';
import '../blockchain/crypto.dart';
import '../blockchain/transaction.dart';
import '../utils/logger.dart';
import '../storage/state_store.dart'; // Added for offline tx
import 'dart:convert';

class WalletService {
  static final Blockchain _blockchain = Blockchain();
  // Use SharedPreferences for persistent in-app contacts
  static Map<String, String> _contacts = {};
  static String Function() getAddress = () {
    return CryptoService.getPublicKeyString();
  };

  // Initialize the wallet service
  static Future<void> init() async {
    try {
      // Ensure blockchain is initialized
      await _blockchain.init();
      // Load in-app contacts from SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      final contactsJson = prefs.getString('wallet_contacts') ?? '{}';
      _contacts = Map<String, String>.from(jsonDecode(contactsJson));
      Logger.log('WalletService initialized with ${_contacts.length} contacts');
    } catch (e) {
      Logger.error('WalletService init failed: $e');
      rethrow;
    }
  }

  // Get DID: did:mbt:<hash-of-pubkey>
  static String getDID() {
    final pubKey = getAddress();
    final hash = CryptoService.hash(pubKey);
    return 'did:mbt:$hash';
  }

  // Add or update a contact in-app
  static Future<void> addContact(String name, String address) async {
    if (name.isEmpty || address.isEmpty) {
      throw Exception('Name and address cannot be empty');
    }
    _contacts[name] = address;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('wallet_contacts', jsonEncode(_contacts));
    Logger.log('Added contact: $name -> $address');
  }

  static double getBalance() {
    final balance = _blockchain.getBalance(getAddress());
    if (balance < 0) {
      Logger.error('Negative balance detected for ${getAddress()}');
      return 0.0;
    }
    return balance;
  }

  static Future<Transaction> createTransaction({
    required String toAddress,
    required double amount,
  }) async {
    try {
      // Validate inputs
      if (toAddress.isEmpty) throw Exception('Recipient address is empty');
      if (amount <= 0) throw Exception('Amount must be positive');
      final balance = getBalance();
      if (amount > balance) throw Exception('Insufficient balance: $balance MBT');

      // Resolve contact to address
      final resolvedAddress = await resolveContact(toAddress);
      if (resolvedAddress == getAddress()) {
        throw Exception('Cannot send to self');
      }

      final tx = Transaction(
        fromAddress: getAddress(),
        toAddress: resolvedAddress,
        amount: amount,
        signature: Uint8List(0),
      );
      await tx.sign();
      Logger.log('Created transaction: ${tx.id}');
      return tx;
    } catch (e) {
      Logger.error('Create transaction failed: $e');
      rethrow;
    }
  }

  static Future<void> sendTransaction(Transaction tx) async {
    try {
      if (!await tx.isValid()) throw Exception('Invalid transaction');
      await _blockchain.addTransaction(tx);
      Logger.log('Sent transaction: ${tx.id}');
    } catch (e) {
      Logger.error('Send transaction failed: $e');
      rethrow;
    }
  }

  static Future<String> resolveContact(String nameOrAddress) async {
    try {
      // 1. Check in-app contacts
      if (_contacts.containsKey(nameOrAddress)) {
        return _contacts[nameOrAddress]!;
      }

      // 2. Check device contacts (non-web only)
      if (!kIsWeb) {
        if (await FlutterContacts.requestPermission()) {
          final contacts = await FlutterContacts.getContacts(withProperties: true);
          for (final contact in contacts) {
            if (contact.displayName == nameOrAddress) {
              for (final note in contact.notes) {
                if (note.note.startsWith('MBT_ADDRESS:')) {
                  final address = note.note.substring('MBT_ADDRESS:'.length).trim();
                  Logger.log('Resolved contact "$nameOrAddress" to $address');
                  return address;
                }
              }
            }
          }
        } else {
          throw Exception('Contacts permission denied');
        }
      }

      // 3. Validate address format (assume base64)
      if (nameOrAddress.length < 8) {
        throw Exception('Invalid address format');
      }
      Logger.log('Assuming "$nameOrAddress" is an address');
      return nameOrAddress;
    } catch (e) {
      Logger.error('Resolve contact failed: $e');
      rethrow;
    }
  }

  static Future<String> getContactName(String address) async {
    try {
      // 1. Reverse lookup in-app contacts
      for (final entry in _contacts.entries) {
        if (entry.value == address) {
          return entry.key;
        }
      }

      // 2. Reverse lookup in device contacts
      if (!kIsWeb) {
        if (await FlutterContacts.requestPermission()) {
          final contacts = await FlutterContacts.getContacts(withProperties: true);
          for (final contact in contacts) {
            for (final note in contact.notes) {
              if (note.note.startsWith('MBT_ADDRESS:')) {
                final contactAddress = note.note.substring('MBT_ADDRESS:'.length).trim();
                if (contactAddress == address) {
                  return contact.displayName;
                }
              }
            }
          }
        } else {
          throw Exception('Contacts permission denied');
        }
      }

      // 3. Return truncated address
      return '${address.substring(0, 8)}...${address.substring(address.length - 4)}';
    } catch (e) {
      Logger.error('Get contact name failed: $e');
      return address; // Fallback
    }
  }
}
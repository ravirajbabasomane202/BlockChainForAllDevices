import 'dart:typed_data';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'dart:convert';
import 'package:cryptography/cryptography.dart';

import '../utils/logger.dart';

class KeyService {
  static late FlutterSecureStorage _storage;

  static Future<void> init(FlutterSecureStorage storage) async {
    _storage = storage;
  }

  static Future<void> storeKeyPair(Uint8List privateKey, Uint8List publicKey) async {
    try {
      await _storage.write(key: 'private_key', value: base64Encode(privateKey));
      await _storage.write(key: 'public_key', value: base64Encode(publicKey));
    } catch (e) {
      Logger.error('Failed to store key pair securely: $e');
      // This is a critical failure. Rethrow to let the caller handle it.
      rethrow;
    }
  }

  static Future<Map<String, Uint8List>?> getKeyPair() async {
    try {
      final privateKeyString = await _storage.read(key: 'private_key');
      final publicKeyString = await _storage.read(key: 'public_key');
      if (privateKeyString == null || publicKeyString == null) {
        return null;
      }
      return {
        'private': base64Decode(privateKeyString),
        'public': base64Decode(publicKeyString),
      };
    } catch (e) {
      Logger.error('Failed to read key pair from secure storage: $e');
      // On failure, return null to indicate keys are not available.
      return null;
    }
  }

  static Future<Uint8List> getPublicKey(String address) async {
    // In this system, the address *is* the base64-encoded public key.
    // This method simply decodes it. For systems with address aliasing,
    // this would involve a lookup (e.g., in a local contact book or a DHT).
    try {
      return base64Decode(address);
    } catch (e) {
      Logger.error('Could not decode public key from address "$address": $e');
      return Uint8List(0); // Return empty list for an invalid address format.
    }
  }

  static Future<String?> exportEncryptedPrivateKey(String password) async {
    String? privateKeyString;
    try {
      privateKeyString = await _storage.read(key: 'private_key');
    } catch (e) {
      Logger.error('Failed to read private key for export: $e');
      return null;
    }
    if (privateKeyString == null) return null;

    final privateKey = base64Decode(privateKeyString);

    // 1. Derive key from password using PBKDF2
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: 100000, // NIST recommended minimum
      bits: 256,
    );
    // A new random salt for each export, 16 bytes is a good length
    final salt = SecretKeyData.random(length: 16).bytes;

    final secretKey = await pbkdf2.deriveKeyFromPassword(
      password: password,
      nonce: salt, // In PBKDF2, the 'nonce' is the salt
    );

    // 2. Encrypt private key using AES-GCM
    final algorithm = AesGcm.with256bits();
    final nonce = algorithm.newNonce(); // A new random nonce for each encryption
    final secretBox = await algorithm.encrypt(
      privateKey,
      secretKey: secretKey,
      nonce: nonce,
    );

    // 3. Combine and encode for export. Format: salt:nonce:ciphertext:mac
    final saltB64 = base64Encode(salt);
    final nonceB64 = base64Encode(nonce);
    final ciphertextB64 = base64Encode(secretBox.cipherText);
    final macB64 = base64Encode(secretBox.mac.bytes);

    return '$saltB64:$nonceB64:$ciphertextB64:$macB64';
  }

  static Future<Uint8List?> importEncryptedPrivateKey(
      String encryptedKey, String password) async {
    try {
      final parts = encryptedKey.split(':');
      if (parts.length != 4) {
        Logger.error('Invalid encrypted key format.');
        return null;
      }

      final salt = base64Decode(parts[0]);
      final nonce = base64Decode(parts[1]);
      final ciphertext = base64Decode(parts[2]);
      final macBytes = base64Decode(parts[3]);

      // 1. Derive key from password using PBKDF2 (must use same parameters)
      final pbkdf2 = Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: 100000,
        bits: 256,
      );

      final secretKey = await pbkdf2.deriveKeyFromPassword(
        password: password,
        nonce: salt,
      );

      // 2. Reconstruct SecretBox and decrypt
      final algorithm = AesGcm.with256bits();
      final secretBox = SecretBox(
        ciphertext,
        nonce: nonce,
        mac: Mac(macBytes),
      );

      final decryptedBytes = await algorithm.decrypt(
        secretBox,
        secretKey: secretKey,
      );

      return Uint8List.fromList(decryptedBytes);
    } on SecretBoxAuthenticationError {
      Logger.error('Failed to decrypt private key. The password may be incorrect.');
      return null;
    } catch (e) {
      // This can happen from a bad format, or if the password is wrong (SecretBoxAuthenticationError).
      // For security, we don't leak the specific error, just return null.
      Logger.error('An unexpected error occurred during private key import: $e');
      return null;
    }
  }
}
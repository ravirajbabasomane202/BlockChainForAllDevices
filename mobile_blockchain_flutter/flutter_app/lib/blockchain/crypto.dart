import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart';
import 'package:bs58/bs58.dart';
import 'dart:convert';
import '../services/key_service.dart';

class CryptoService {
  static final _algorithm = Ed25519();
  static SimpleKeyPair? _keyPair;
  static Uint8List? _privateKey;
  static Uint8List? _publicKey;

  static Future<void> generateKeyPair() async {
    try {
      _keyPair = await _algorithm.newKeyPair();
      final publicKey = await _keyPair!.extractPublicKey();
      final privateKeyBytes = await _keyPair!.extractPrivateKeyBytes();
      _privateKey = Uint8List.fromList(privateKeyBytes);
      _publicKey = Uint8List.fromList(publicKey.bytes);
      await KeyService.storeKeyPair(_privateKey!, _publicKey!);
    } catch (e) {
      print('Error generating key pair: $e');
      _keyPair = null;
      _privateKey = null;
      _publicKey = null;
    }
  }

  static bool get hasKeyPair => _keyPair != null;



  static Future<void> loadKeyPair() async {
    try {
      final keys = await KeyService.getKeyPair();
      if (keys != null) {
        _privateKey = keys['private'];
        _publicKey = keys['public'];
        _keyPair = await _algorithm.newKeyPairFromSeed(_privateKey!);
      } else {
        await generateKeyPair();
      }
    } catch (e) {
      print('Error loading key pair: $e');
      await generateKeyPair();
    }
  }

  static String getPublicKeyString() {
    if (_publicKey == null) return '';
    return base64Encode(_publicKey!);
  }

  // Note: Add `bs58: ^5.0.0` to your pubspec.yaml
  static String getDid() {
    if (_publicKey == null) throw Exception('Public key not loaded');
    // Per did:key spec for Ed25519, prefix with multicodec 0xed
    final multicodecBytes = Uint8List.fromList([0xed, ..._publicKey!]);
    // Encode with base58btc and prepend 'z' multibase prefix
    final multibaseKey = 'z${base58.encode(multicodecBytes)}';
    return 'did:key:$multibaseKey';
  }

  static Map<String, dynamic> generateDidDocument() {
    if (_publicKey == null) throw Exception('Public key not loaded');
    final did = getDid();
    final publicKeyBase58 = base58.encode(_publicKey!);
    final keyId = '$did#$publicKeyBase58';

    return {
      '@context': [
        'https://www.w3.org/ns/did/v1',
        'https://w3id.org/security/suites/ed25519-2018/v1'
      ],
      'id': did,
      'verificationMethod': [
        {
          'id': keyId,
          'type': 'Ed25519VerificationKey2018',
          'controller': did,
          'publicKeyBase58': publicKeyBase58,
        }
      ],
      'authentication': [
        keyId,
      ],
      'assertionMethod': [
        keyId,
      ],
    };
  }

  static Future<Uint8List> sign(Uint8List message) async {
    if (_keyPair == null) throw Exception('Key not loaded');
    final signature = await _algorithm.sign(message, keyPair: _keyPair!);
    return Uint8List.fromList(signature.bytes);
  }

  static Future<bool> verify(
      Uint8List message, Uint8List signatureBytes, Uint8List publicKeyBytes) async {
    try {
      final signature = Signature(signatureBytes,
          publicKey: SimplePublicKey(publicKeyBytes, type: KeyPairType.ed25519));
      return await _algorithm.verify(message, signature: signature);
    } catch (e) {
      print('Error during verification: $e');
      return false;
    }
  }

  static String hash(String data) {
    return sha256.convert(utf8.encode(data)).toString();
  }
}
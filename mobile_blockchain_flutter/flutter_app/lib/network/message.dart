import '../blockchain/block.dart';
import '../blockchain/transaction.dart';
import '../utils/logger.dart';

/// Abstract base class for all network messages to ensure a standard structure.
abstract class NetworkMessage {
  const NetworkMessage();

  String get type;
  dynamic get payload;

  /// Serializes the message to a JSON-encodable map.
  Map<String, dynamic> toJson() => {'type': type, 'payload': payload};

  /// Deserializes a JSON map into a specific `NetworkMessage` subclass.
  factory NetworkMessage.fromJson(Map<String, dynamic> json) {
    final type = json['type'] as String? ?? 'unknown';
    try {
      final payload = json['payload'];

      switch (type) {
        case TransactionMessage.TYPE:
          return TransactionMessage.fromPayload(payload);
        case BlockMessage.TYPE:
          return BlockMessage.fromPayload(payload);
        case LeaderRotationMessage.TYPE:
          return LeaderRotationMessage.fromPayload(payload);
        case GetChainRequestMessage.TYPE:
          return GetChainRequestMessage.fromPayload(payload);
        case ChainResponseMessage.TYPE:
          return ChainResponseMessage.fromPayload(payload);
        default:
          // For forward compatibility, don't throw an error.
          // The handler can decide what to do with an unknown message.
          return UnknownMessage(type, payload);
      }
    } on FormatException catch (e) {
      Logger.error('Failed to parse message of type "$type": ${e.message}');
      return UnknownMessage(type, json['payload']);
    }
  }
}

/// Represents an unknown or unsupported message type.
class UnknownMessage extends NetworkMessage {
  @override
  final String type;
  @override
  final dynamic payload;

  UnknownMessage(this.type, this.payload);
}

/// Message for broadcasting a new transaction.
class TransactionMessage extends NetworkMessage {
  static const String TYPE = 'transaction';
  final Transaction transaction;

  TransactionMessage(this.transaction);

  factory TransactionMessage.fromPayload(dynamic payload) {
    const schema = {
      'id': String,
      'fromAddress': String,
      'toAddress': String,
      'amount': double,
      'signature': String,
      'timestamp': String,
      'isOffline': bool,
    };
    _validate(type: TYPE, payload: payload, schema: schema);
    return TransactionMessage(
        Transaction.fromJson(Map<String, dynamic>.from(payload)));
  }

  @override
  String get type => TYPE;

  @override
  Map<String, dynamic> get payload => transaction.toJson();
}

/// Message for broadcasting a new block.
class BlockMessage extends NetworkMessage {
  static const String TYPE = 'block';
  final Block block;

  BlockMessage(this.block);

  factory BlockMessage.fromPayload(dynamic payload) {
    const schema = {
      'index': int,
      'timestamp': String,
      'transactions': List,
      'previousHash': String,
      'hash': String,
      'leaderId': String,
      'contributionScore': double,
    };
    _validate(type: TYPE, payload: payload, schema: schema);
    return BlockMessage(Block.fromJson(Map<String, dynamic>.from(payload)));
  }

  @override
  String get type => TYPE;

  @override
  Map<String, dynamic> get payload => block.toJson();
}

/// Message for announcing a new consensus leader.
class LeaderRotationMessage extends NetworkMessage {
  static const String TYPE = 'leader_rotation';
  final String newLeader;

  LeaderRotationMessage(this.newLeader);

  factory LeaderRotationMessage.fromPayload(dynamic payload) {
    const schema = {'leader': String};
    _validate(type: TYPE, payload: payload, schema: schema);
    // The payload for leader rotation is a map {'leader': 'peer_id'}
    return LeaderRotationMessage((payload as Map<String, dynamic>)['leader'] as String);
  }

  @override
  String get type => TYPE;

  @override
  Map<String, String> get payload => {'leader': newLeader};
}

/// Message to request the full blockchain from a peer.
class GetChainRequestMessage extends NetworkMessage {
  static const String TYPE = 'get_chain_request';

  GetChainRequestMessage();

  factory GetChainRequestMessage.fromPayload(dynamic payload) {
    return GetChainRequestMessage();
  }

  @override
  String get type => TYPE;

  @override
  dynamic get payload => null;
}

/// Message containing the blockchain in response to a request.
class ChainResponseMessage extends NetworkMessage {
  static const String TYPE = 'chain_response';
  final List<Block> chain;

  ChainResponseMessage(this.chain);

  factory ChainResponseMessage.fromPayload(dynamic payload) {
    const schema = {'chain': List};
    _validate(type: TYPE, payload: payload, schema: schema);
    final chainData = List<Map<String, dynamic>>.from(payload['chain']);
    return ChainResponseMessage(
        chainData.map((b) => Block.fromJson(b)).toList());
  }

  @override
  String get type => TYPE;

  @override
  Map<String, dynamic> get payload =>
      {'chain': chain.map((b) => b.toJson()).toList()};
}

/// Validates that the [payload] map contains all keys from the [schema]
/// and that their values match the expected type.
/// Throws a [FormatException] if validation fails.
void _validate(
    {required String type,
    required dynamic payload,
    required Map<String, Type> schema}) {
  if (payload is! Map<String, dynamic>) {
    throw FormatException('Payload for message type "$type" must be a map.');
  }
  for (final entry in schema.entries) {
    final key = entry.key;
    final expectedType = entry.value;
    if (!payload.containsKey(key)) {
      throw FormatException(
          'Payload for message type "$type" is missing required key "$key".');
    }
    final value = payload[key];
    bool isValid = false;

    // Using `is` is more robust than checking runtimeType directly, especially for numbers.
    if (expectedType == double && value is num) {
      isValid = true;
    } else if (expectedType == int && value is int) {
      isValid = true;
    } else if (expectedType == String && value is String) {
      isValid = true;
    } else if (expectedType == bool && value is bool) {
      isValid = true;
    } else if (expectedType == List && value is List) {
      isValid = true;
    } else if (expectedType == Map && value is Map) {
      isValid = true;
    }

    if (!isValid) {
      throw FormatException(
          'Payload for message type "$type" has an invalid type for key "$key". Expected $expectedType but got ${value.runtimeType}.');
    }
  }
}
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../blockchain/block.dart';
import '../blockchain/blockchain.dart';
import '../blockchain/transaction.dart';
import '../services/reward_service.dart';
import '../utils/constants.dart';
import '../utils/logger.dart';
import 'bootstrap.dart';
import 'message.dart';
// import '../storage/state_store.dart'; // Uncomment when StateStore supports message queuing

class P2PService {
  static String localPeerId = '';
  static final Map<String, RTCPeerConnection> _peerConnections = {};
  static final Map<String, RTCDataChannel> _dataChannels = {};
  static final ValueNotifier<List<String>> connectedPeersNotifier =
      ValueNotifier([]);
  static final List<String> _connectedPeers = [];
  static Timer? _signalPollingTimer;
  static Timer? _discoveryTimer;

  // For reconnection strategy
  static final Map<String, int> _reconnectAttempts = {};
  static const int _maxReconnectAttempts = 5;
  static const Duration _initialReconnectDelay = Duration(seconds: 5);

  static Future<void> init() async {
    localPeerId = await BootstrapService.registerPeer();
    if (localPeerId.isEmpty) {
      Logger.error("Failed to register peer, P2P service cannot start.");
      return;
    }

    // Start polling for signals from other peers
    _startSignalPolling();

    // Periodically discover and connect to new peers
    _discoveryTimer =
        Timer.periodic(const Duration(seconds: 30), (_) => _discoverAndConnect());
    await _discoverAndConnect(); // Initial discovery
  }

  static void _startSignalPolling() {
    _signalPollingTimer =
        Timer.periodic(const Duration(seconds: 5), (timer) async {
      if (localPeerId.isEmpty) return;
      final signals = await BootstrapService.getSignals(localPeerId);
      for (final signal in signals) {
        await _handleSignal(signal);
      }
    });
  }

  static Future<void> _discoverAndConnect() async {
    try {
      List<String> allPeers = await BootstrapService.getPeers();
      allPeers.remove(localPeerId); // Don't connect to self

      for (final peerId in allPeers) {
        if (_peerConnections.containsKey(peerId)) continue;
        await _connectToPeer(peerId);
      }
    } catch (e) {
      Logger.error('Peer discovery failed: $e. Will retry on next cycle.');
    }
  }

  static Future<void> _connectToPeer(String peerId,
      {bool isOfferer = true}) async {
    try {
      Logger.log('Attempting to connect to peer: $peerId');
      final pc = await createPeerConnection({
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'}
        ]
      });
      _peerConnections[peerId] = pc;

      pc.onIceCandidate = (candidate) {
        if (candidate != null) {
          BootstrapService.sendSignal(
              localPeerId, peerId, 'ice', candidate.toMap());
        }
      };

      pc.onDataChannel = (channel) {
        _setupDataChannel(peerId, channel);
      };

      pc.onSignalingState = (state) {
        Logger.log('Signaling state with $peerId: $state');
      };

      pc.onConnectionState = (state) {
        Logger.log('Connection state with $peerId: $state');
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
            state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
            state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
          _cleanupConnection(peerId);
        }
      };

      if (isOfferer) {
        final dataChannel =
            await pc.createDataChannel('blockchain', RTCDataChannelInit());
        _setupDataChannel(peerId, dataChannel);

        final offer = await pc.createOffer();
        await pc.setLocalDescription(offer);
        BootstrapService.sendSignal(
            localPeerId, peerId, 'offer', offer.toMap());
      }
    } catch (e, s) {
      Logger.error('Error connecting to peer $peerId: $e\n$s');
      _cleanupConnection(peerId);
    }
  }

  static void _setupDataChannel(String peerId, RTCDataChannel channel) {
    _dataChannels[peerId] = channel;
    channel.onDataChannelState = (state) {
      Logger.log('Data channel state with $peerId: $state');
      if (state == RTCDataChannelState.RTCDataChannelOpen) {
        Logger.log('Data channel with $peerId opened!');
        _reconnectAttempts.remove(peerId); // Reset reconnect attempts on success
        if (!_connectedPeers.contains(peerId)) {
          _connectedPeers.add(peerId);
          connectedPeersNotifier.value = List.from(_connectedPeers);
        }
        // When a data channel opens, we can request the latest blockchain state from this new peer.
        _requestChainSync(peerId);
        // And send any messages that were queued for this peer while they were offline.
        _sendQueuedMessages(peerId);
      } else if (state == RTCDataChannelState.RTCDataChannelClosed) {
        _cleanupConnection(peerId);
      }
    };
    channel.onMessage = (message) {
      try {
        // Don't trust the message content blindly
        final decoded = jsonDecode(message.text);
        if (decoded is Map<String, dynamic>) {
          final msg = NetworkMessage.fromJson(decoded);
          _handleMessage(peerId, msg);
        } else {
          Logger.error('Received invalid message format from $peerId');
        }
      } catch (e, s) {
        Logger.error('Failed to parse message from $peerId: $e\n$s');
      }
    };
  }

  static Future<void> _handleSignal(Map<String, dynamic> signal) async {
    try {
      final fromPeerId = signal['from'];
      final type = signal['type'];
      final data = signal['data'];

      RTCPeerConnection? pc = _peerConnections[fromPeerId];

      if (type == 'offer') {
        if (pc != null) {
          Logger.log(
              'Received offer from $fromPeerId, but connection already exists/in progress.');
          return;
        }
        await _connectToPeer(fromPeerId, isOfferer: false);
        pc = _peerConnections[fromPeerId]!;

        await pc
            .setRemoteDescription(RTCSessionDescription(data['sdp'], data['type']));
        final answer = await pc.createAnswer();
        await pc.setLocalDescription(answer);
        await BootstrapService.sendSignal(
            localPeerId, fromPeerId, 'answer', answer.toMap());
      } else if (type == 'answer') {
        if (pc == null) {
          Logger.error(
              'Received answer from $fromPeerId, but no peer connection found.');
          return;
        }
        await pc
            .setRemoteDescription(RTCSessionDescription(data['sdp'], data['type']));
      } else if (type == 'ice') {
        if (pc == null) {
          Logger.error(
              'Received ICE from $fromPeerId, but no peer connection found.');
          return;
        }
        await pc.addCandidate(RTCIceCandidate(
            data['candidate'], data['sdpMid'], data['sdpMLineIndex']));
      }
    } catch (e, s) {
      Logger.error('Error handling signal: $e. Signal: $signal\n$s');
      final fromPeerId = signal['from'];
      if (fromPeerId != null) {
        _cleanupConnection(fromPeerId);
      }
    }
  }

  static void _cleanupConnection(String peerId) {
    Logger.log('Cleaning up connection with $peerId');
    _peerConnections[peerId]?.close();
    _peerConnections.remove(peerId);
    _dataChannels.remove(peerId);
    if (_connectedPeers.remove(peerId)) {
      connectedPeersNotifier.value = List.from(_connectedPeers);
    }
    // Schedule a reconnect attempt
    _scheduleReconnect(peerId);
  }

  static void _scheduleReconnect(String peerId) {
    if ((_reconnectAttempts[peerId] ?? 0) >= _maxReconnectAttempts) {
      Logger.log(
          'Max reconnect attempts reached for peer $peerId. Giving up for now.');
      _reconnectAttempts.remove(peerId);
      return;
    }

    final attempt = (_reconnectAttempts[peerId] ?? 0) + 1;
    _reconnectAttempts[peerId] = attempt;

    // Exponential backoff
    final delaySeconds = pow(2, attempt - 1) * _initialReconnectDelay.inSeconds;
    final delay = Duration(seconds: delaySeconds.toInt());

    Logger.log(
        'Scheduling reconnect for $peerId in ${delay.inSeconds} seconds (attempt #$attempt)');

    Timer(delay, () async {
      if (_peerConnections.containsKey(peerId)) {
        Logger.log(
            'Peer $peerId is already connected/connecting. Cancelling scheduled reconnect.');
        _reconnectAttempts.remove(peerId);
        return;
      }
      Logger.log('Attempting scheduled reconnect to $peerId');
      await _connectToPeer(peerId);
    });
  }

  static void _requestChainSync(String peerId) {
    Logger.log('Requesting chain sync from $peerId');
    final channel = _dataChannels[peerId];
    if (channel != null && channel.state == RTCDataChannelState.RTCDataChannelOpen) {
      final message = GetChainRequestMessage();
      channel.send(RTCDataChannelMessage(jsonEncode(message.toJson())));
    }
  }

  static Future<void> _sendQueuedMessages(String peerId) async {
    // NOTE: This requires implementation in StateStore/DbService to
    // get and clear messages queued for a specific peer.
    // final messages = await StateStore.getQueuedMessagesForPeer(peerId);
    // if (messages.isEmpty) return;

    final channel = _dataChannels[peerId];
    if (channel == null || channel.state != RTCDataChannelState.RTCDataChannelOpen) {
      Logger.error('Cannot send queued messages to $peerId, channel not ready.');
      return;
    }

    // Logger.log('Sending ${messages.length} queued messages to $peerId.');
    // for (final message in messages) {
    //   await _sendMessage(peerId, message);
    // }

    // await StateStore.clearQueuedMessagesForPeer(peerId);
    Logger.log(
        'Placeholder for sending queued messages to $peerId. StateStore implementation needed.');
  }

  /// Sends a single message to a specific peer with retry logic.
  static Future<void> _sendMessage(String peerId, NetworkMessage message) async {
    final channel = _dataChannels[peerId];
    if (channel != null &&
        channel.state == RTCDataChannelState.RTCDataChannelOpen) {
      final messageString = jsonEncode(message.toJson());
      await _sendWithRetry(peerId, channel, messageString);
    }
  }

  static void _handleMessage(String fromPeerId, NetworkMessage msg) {
    // Handle direct messages that should not be gossiped first.
    if (msg is GetChainRequestMessage) {
      Logger.log('Received chain request from $fromPeerId. Sending local chain.');
      final response = ChainResponseMessage(Blockchain().chain);
      final channel = _dataChannels[fromPeerId];
      if (channel != null && channel.state == RTCDataChannelState.RTCDataChannelOpen) {
        channel.send(RTCDataChannelMessage(jsonEncode(response.toJson())));
      }
      return; // Do not gossip this message.
    }

    if (msg is ChainResponseMessage) {
      Logger.log('Received chain response from $fromPeerId.');
      Blockchain().replaceChain(msg.chain);
      return; // Do not gossip this message.
    }

    // Gossip protocol: relay message to other connected peers.
    final messageString = jsonEncode(msg.toJson());
    _dataChannels.forEach((peerId, channel) {
      if (peerId != fromPeerId &&
          channel.state == RTCDataChannelState.RTCDataChannelOpen) {
        channel.send(RTCDataChannelMessage(messageString));
        RewardService.recordRelay(); // Count as a contribution
      }
    });

    if (msg is TransactionMessage) {
      Logger.log('Received transaction from $fromPeerId');
      final tx = msg.transaction;
      // Basic duplicate check
      if (Blockchain().hasPendingTransaction(tx.id)) return;
      Blockchain().addTransaction(tx);
    } else if (msg is BlockMessage) {
      Logger.log('Received block from $fromPeerId');
      final block = msg.block;
      // Basic duplicate check
      if (Blockchain().hasBlock(block.hash)) return;
      Blockchain().addBlock(block);
    } else if (msg is LeaderRotationMessage) {
      final newLeader = msg.newLeader;
      Logger.log(
          'Received leader rotation from $fromPeerId. New leader: $newLeader');
      Blockchain().consensus.currentLeader = newLeader;
    } else if (msg is UnknownMessage) {
      Logger.log('Received unknown message type: ${msg.type}');
    } else {
      Logger.error('Received unhandled message type for gossiping: ${msg.runtimeType}');
    }
  }

  @visibleForTesting
  static Future<List<String>> Function() getPeers = _getPeers;

  static Future<List<String>> _getPeers() async {
    // Return locally connected peers
    return List.from(_connectedPeers);
  }

  @visibleForTesting
  static Future<void> Function(NetworkMessage) broadcast = _broadcast;

  static Future<void> _broadcast(NetworkMessage message) async {
    // NOTE on Encryption: The user request mentioned AES encryption.
    // This is a complex topic. WebRTC data channels are already encrypted
    // via DTLS. Adding another layer (end-to-end) would require a key
    // exchange mechanism (like ECDH) between peers, which is not currently
    // implemented. The current Ed25519 keys are for signing, not encryption.
    // For now, we rely on the default WebRTC security.
    // A placeholder for where per-peer encryption would happen:
    // final encryptedPayload = await _encrypt(messageString, peerId);

    final messageString = jsonEncode(message.toJson());
    final allPeers = await BootstrapService.getPeers();
    allPeers.remove(localPeerId);

    if (allPeers.isEmpty) {
      Logger.log('Broadcast: No peers to send message to: ${message.type}');
      return;
    }

    Logger.log(
        'Broadcasting message to ${allPeers.length} total known peers: ${message.type}');

    for (final peerId in allPeers) {
      final channel = _dataChannels[peerId];
      if (channel != null &&
          channel.state == RTCDataChannelState.RTCDataChannelOpen) {
        // Peer is online and connected, send with retry
        await _sendWithRetry(peerId, channel, messageString);
      } else {
        // Peer is offline or not connected, queue the message.
        // NOTE: This requires implementation in StateStore/DbService to
        // queue a message for a specific peer.
        // await StateStore.queueMessageForPeer(peerId, message);
        Logger.log('Peer $peerId is offline. Queuing message (placeholder).');
      }
    }
  }

  static Future<void> _sendWithRetry(
      String peerId, RTCDataChannel channel, String messageString) async {
    int retries = 0;
    const maxRetries = 3;
    while (retries < maxRetries) {
      try {
        await channel.send(RTCDataChannelMessage(messageString));
        break; // Success
      } catch (e) {
        retries++;
        Logger.error('Send to $peerId failed (attempt $retries): $e');
        if (retries < maxRetries) {
          await Future.delayed(const Duration(seconds: 1));
        } else {
          Logger.error(
              'Send failed permanently to $peerId after $maxRetries attempts. Cleaning up connection.');
          _cleanupConnection(peerId);
        }
      }
    }
  }

  /// Handles a transaction received through an offline mechanism (e.g., QR handshake).
  /// It validates the transaction and adds it to the local pool, from where it
  /// will be gossiped to the network once the device is online.
  static Future<void> receiveOfflineTransaction(Transaction tx) async {
    Logger.log('Received offline transaction ${tx.id} via handshake.');
    // The existing addTransaction method handles validation, duplicate checking,
    // and broadcasting to the online network.
    await Blockchain().addTransaction(tx);
  }

  static void dispose() {
    _signalPollingTimer?.cancel();
    _discoveryTimer?.cancel();
    _peerConnections.forEach((key, pc) => pc.close());
    _peerConnections.clear();
    _dataChannels.clear();
    _connectedPeers.clear();
    connectedPeersNotifier.value = [];
    if (localPeerId.isNotEmpty) {
      BootstrapService.unregisterPeer(localPeerId);
    }
  }
}
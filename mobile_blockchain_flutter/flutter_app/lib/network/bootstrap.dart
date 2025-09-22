import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:http/http.dart' as http;
import '../utils/constants.dart';
import '../utils/logger.dart';

/// A generic helper for HTTP requests with retry logic.
Future<http.Response> _httpWithRetry(
  Future<http.Response> Function() requestFn, {
  required String actionDescription,
}) async {
  int retries = 0;
  const maxRetries = 3;
  const timeoutDuration = Duration(seconds: 10);
  const initialDelay = Duration(seconds: 1);
  final random = Random();
  
  while (retries < maxRetries) {
    try {
      final response = await requestFn().timeout(timeoutDuration);
      // Success or a client error that shouldn't be retried.
      if (response.statusCode < 500) {
        return response;
      }
      // Server error (5xx), so we should retry.
      Logger.error(
          'Server error ${response.statusCode} on attempt ${retries + 1} for "$actionDescription". Retrying...');
    } on SocketException catch (e) {
      Logger.error(
          'SocketException on attempt ${retries + 1} for "$actionDescription": $e. Retrying...');
    } on TimeoutException catch (e) {
      Logger.error(
          'TimeoutException on attempt ${retries + 1} for "$actionDescription": $e. Retrying...');
    } catch (e) {
      // For other unexpected errors, log and rethrow immediately.
      Logger.error(
          'Unexpected error during HTTP request for "$actionDescription": $e');
      rethrow;
    }

    retries++;
    if (retries < maxRetries) {
      // Exponential backoff with jitter to prevent thundering herd problem.
      final backoffTime = initialDelay * pow(2, retries - 1);
      final jitter = Duration(milliseconds: random.nextInt(500));
      final delay = backoffTime + jitter;
      await Future.delayed(delay);
    }
  }

  // If all retries fail, throw an exception.
  throw HttpException(
      'Failed to execute request for "$actionDescription" after $maxRetries attempts.');
}

class BootstrapService {
  static const String _url = bootstrapServerUrl;

  static Future<String> registerPeer() async {
    try {
      final response = await _httpWithRetry(
        () => http.post(
          Uri.parse('$_url/register'),
          headers: {'Content-Type': 'application/json'},
          // The server generates a unique UUID for the peer.
          // Sending an empty JSON object for POST requests with this content-type is good practice.
          body: jsonEncode({}),
        ),
        actionDescription: 'registerPeer',
      );
      if (response.statusCode == 200) {
        final peerId = jsonDecode(response.body)['id'];
        Logger.log('Registered peer: $peerId');
        return peerId;
      }
      Logger.error(
          'Failed to register peer: ${response.statusCode} ${response.body}');
      return '';
    } catch (e) {
      Logger.error('Error registering peer: $e');
      // Per the request, an action could be queued here if offline.
      // e.g., if (!await StateStore.isOnline()) await StateStore.queueAction('register');
      // This requires a `queueAction` method in StateStore.
      return '';
    }
  }

  static Future<List<String>> getPeers() async {
    try {
      final response = await _httpWithRetry(
        () => http.get(Uri.parse('$_url/peers')),
        actionDescription: 'getPeers',
      );
      if (response.statusCode == 200) {
        final peersData =
            List<Map<String, dynamic>>.from(jsonDecode(response.body));
        // The server already cleans up inactive peers, but we can double-check here.
        final nowInSeconds = DateTime.now().millisecondsSinceEpoch / 1000;
        const peerTimeout = 300; // 5 minutes, same as server
        return peersData
            .where((p) => (nowInSeconds - (p['timestamp'] as num)) < peerTimeout)
            .map((p) => p['id'].toString())
            .toList();
      }
      Logger.error(
          'Failed to fetch peers: ${response.statusCode} ${response.body}');
      return [];
    } catch (e) {
      Logger.error('Error fetching peers: $e');
      return [];
    }
  }

  static Future<void> unregisterPeer(String peerId) async {
    try {
      final response = await _httpWithRetry(
        () => http.post(
          Uri.parse('$_url/unregister'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'id': peerId}),
        ),
        actionDescription: 'unregisterPeer',
      );
      if (response.statusCode == 200) {
        Logger.log('Unregistered peer: $peerId');
      } else {
        Logger.error(
            'Failed to unregister peer: ${response.statusCode} ${response.body}');
      }
    } catch (e) {
      Logger.error('Error unregistering peer: $e');
    }
  }

  static Future<void> sendSignal(String from, String to, String type, dynamic data) async {
    try {
      final response = await _httpWithRetry(
        () => http.post(
          Uri.parse('$_url/signal'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'from': from,
            'to': to,
            'type': type,
            'data': data,
          }),
        ),
        actionDescription: 'sendSignal',
      );
      if (response.statusCode >= 300) {
        Logger.error(
            'Signaling failed with status ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      Logger.error('Signaling failed: $e');
    }
  }

  static Future<List<dynamic>> getSignals(String peerId) async {
    try {
      final response = await _httpWithRetry(
        () => http.get(Uri.parse('$_url/signals?peer_id=$peerId')),
        actionDescription: 'getSignals',
      );
      if (response.statusCode == 200) {
        return jsonDecode(response.body) as List<dynamic>;
      }
      Logger.error(
          'Get signals failed with status ${response.statusCode}: ${response.body}');
    } catch (e) {
      Logger.error('Get signals failed: $e');
    }
    return [];
  }
}
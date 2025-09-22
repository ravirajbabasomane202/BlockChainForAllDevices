import 'dart:io';
import 'dart:convert';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';

import '../blockchain/blockchain.dart';
import '../blockchain/crypto.dart';
import '../services/wallet_service.dart';
import '../utils/logger.dart';

class LocalApiService {
  static final LocalApiService _instance = LocalApiService._internal();
  factory LocalApiService() => _instance;
  LocalApiService._internal();

  HttpServer? _server;
  static const int port = 8080;
  // In a real app, this should be generated once and stored securely.
  // For this example, it's a hardcoded value exposed for the UI.
  static const String authToken = 'mbt-local-api-token-super-secret-12345';

  bool get isRunning => _server != null;

  // Middleware for authentication
  Middleware _authMiddleware() {
    return (Handler innerHandler) {
      return (Request request) {
        final authHeader = request.headers['authorization'];
        if (authHeader == null || authHeader != 'Bearer $authToken') {
          return Response.forbidden(jsonEncode({'error': 'Unauthorized'}),
              headers: {'Content-Type': 'application/json'});
        }
        return innerHandler(request);
      };
    };
  }

  // Middleware for consistent JSON responses and error handling
  Middleware _jsonResponseMiddleware() {
    return (Handler innerHandler) {
      return (Request request) async {
        try {
          final result = await innerHandler(request);
          // If handler returns a Response object, pass it through
          if (result is Response) return result;
          // Otherwise, assume it's a JSON-encodable object
          return Response.ok(jsonEncode(result),
              headers: {'Content-Type': 'application/json'});
        } on FormatException catch (e) {
          return Response.badRequest(
              body: jsonEncode({'error': e.message}),
              headers: {'Content-Type': 'application/json'});
        } catch (e, s) {
          Logger.error('Local API Error: $e\n$s');
          return Response.internalServerError(
              body: jsonEncode({'error': 'An internal server error occurred.'}),
              headers: {'Content-Type': 'application/json'});
        }
      };
    };
  }

  Future<void> start() async {
    if (isRunning) {
      Logger.log('Local API server is already running.');
      return;
    }

    final router = Router();

    // Define routes for other apps to interact with
    router.get('/did', _getDid);
    router.get('/address', _getAddress);
    router.get('/balance', _getBalance);
    router.get('/chain', _getChain);
    router.get('/chain/length', _getChainLength);
    router.post('/send', _sendTransaction);

    final handler = const Pipeline()
        .addMiddleware(logRequests())
        .addMiddleware(_authMiddleware())
        .addMiddleware(_jsonResponseMiddleware())
        .addHandler(router);

    try {
      _server = await shelf_io.serve(handler, InternetAddress.loopbackIPv4, port);
      Logger.log(
          'Local API server started on http://${_server!.address.host}:${_server!.port}');
    } catch (e) {
      Logger.error('Failed to start local API server: $e');
      _server = null;
    }
  }

  Future<void> stop() async {
    if (!isRunning) {
      Logger.log('Local API server is not running.');
      return;
    }
    await _server?.close(force: true);
    _server = null;
    Logger.log('Local API server stopped.');
  }

  // --- Route Handlers ---

  Map<String, String> _getDid(Request request) {
    final did = CryptoService.getDid();
    return {'did': did};
  }

  Map<String, String> _getAddress(Request request) {
    final address = WalletService.getAddress();
    return {'address': address};
  }

  Map<String, dynamic> _getBalance(Request request) {
    final balance = WalletService.getBalance();
    return {'balance': balance, 'unit': 'MBT'};
  }

  Map<String, int> _getChainLength(Request request) {
    final length = Blockchain().chain.length;
    return {'chain_length': length};
  }

  List<Map<String, dynamic>> _getChain(Request request) {
    // Return last 10 blocks for brevity
    final chain = Blockchain().chain;
    final recentBlocks =
        chain.length > 10 ? chain.sublist(chain.length - 10) : chain;
    return recentBlocks.map((b) => b.toJson()).toList();
  }

  Future<Map<String, dynamic>> _sendTransaction(Request request) async {
    final body = await request.readAsString();
    final params = jsonDecode(body);
    final toAddress = params['to'];
    final amount = double.tryParse(params['amount'].toString());

    if (toAddress == null || amount == null || amount <= 0) {
      throw FormatException(
          'Invalid parameters. Required: "to" (string), "amount" (number).');
    }

    final resolvedAddress = await WalletService.resolveContact(toAddress);
    final tx = await WalletService.createTransaction(
        toAddress: resolvedAddress, amount: amount);
    await WalletService.sendTransaction(tx);

    return {'status': 'success', 'transaction_id': tx.id};
  }
}

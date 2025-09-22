import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'blockchain/crypto.dart';
import 'network/bootstrap.dart';
import 'network/p2p_service.dart';
import 'storage/db_service.dart';
import 'services/key_service.dart';
import 'ui/screens/home_screen.dart';
import 'utils/logger.dart';
import 'services/wallet_service.dart';
import 'blockchain/blockchain.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  await DbService.init(); 
  await KeyService.init(const FlutterSecureStorage());
  await CryptoService.loadKeyPair(); 
  await Blockchain().init();
  await WalletService.init();
  try {
  await BootstrapService.registerPeer();
} catch (e) {
   Logger.log('Peer Error stats to server');
}
  await P2PService.init();
  Logger.log('App initialized');
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Mobile Blockchain',
      theme: ThemeData(
        primarySwatch: Colors.green,
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}
import 'package:hive_flutter/hive_flutter.dart';
import '../blockchain/block.dart';
import '../blockchain/transaction.dart';
import '../utils/logger.dart';

class DbService {
  static const String chainBoxName = 'chain';
  static const String transactionsBoxName = 'transactions';
  static const String generalBoxName = 'general';
  static const String statsQueueBoxName = 'stats_queue';

  static Future<void> init() async {
    await Hive.initFlutter();
    // Register adapters for custom objects
    Hive.registerAdapter(BlockAdapter());
    Hive.registerAdapter(TransactionAdapter());
    // Open boxes
    await Hive.openBox(chainBoxName);
    await Hive.openBox<Transaction>(transactionsBoxName);
    await Hive.openBox(generalBoxName);
    await Hive.openBox<Map>(statsQueueBoxName);
    Logger.log(
        'Hive database initialized with boxes: $chainBoxName, $transactionsBoxName, $generalBoxName, $statsQueueBoxName');
  }

  static Box getChainBox() {
    if (!Hive.isBoxOpen(chainBoxName)) {
      throw Exception(
          'Chain box is not open. Ensure DbService.init() is called and awaited.');
    }
    return Hive.box(chainBoxName);
  }

  static Box<Transaction> getTransactionsBox() {
    if (!Hive.isBoxOpen(transactionsBoxName)) {
      throw Exception(
          'Transactions box is not open. Ensure DbService.init() is called and awaited.');
    }
    return Hive.box<Transaction>(transactionsBoxName);
  }

  static Box getGeneralBox() {
    if (!Hive.isBoxOpen(generalBoxName)) {
      throw Exception(
          'General box is not open. Ensure DbService.init() is called and awaited.');
    }
    return Hive.box(generalBoxName);
  }

  static Box<Map> getStatsQueueBox() {
    if (!Hive.isBoxOpen(statsQueueBoxName)) {
      throw Exception(
          'Stats queue box is not open. Ensure DbService.init() is called and awaited.');
    }
    return Hive.box<Map>(statsQueueBoxName);
  }

  // Methods required by StateStore
  static Future<void> saveChain(List<Block> chain) async {
    // The chain is stored as a single list under the key 'main'
    await getChainBox().put('main', chain);
  }

  static Future<List<Block>> getChain() async {
    final chainList = getChainBox().get('main') as List?;
    if (chainList == null) return [];
    // The list from Hive needs to be cast to the correct type.
    return chainList.cast<Block>().toList();
  }

  static Future<void> saveValue(String key, dynamic value) async {
    await getGeneralBox().put(key, value);
  }

  static Future<dynamic> getValue(String key, {dynamic defaultValue}) async {
    return getGeneralBox().get(key, defaultValue: defaultValue);
  }

  static Future<void> queueTransaction(Transaction tx) async {
    await getTransactionsBox().add(tx);
  }

  static Future<List<Transaction>> getQueuedTransactions() async {
    return getTransactionsBox().values.toList();
  }

  static Future<void> clearQueue() async {
    await getTransactionsBox().clear();
  }

  static Future<void> queueStats(Map<String, dynamic> stats) async {
    await getStatsQueueBox().add(stats);
  }
}

// Hive TypeAdapter for Block
class BlockAdapter extends TypeAdapter<Block> {
  @override
  final int typeId = 0;

  @override
  Block read(BinaryReader reader) {
    return Block.fromJson(Map<String, dynamic>.from(reader.read()));
  }

  @override
  void write(BinaryWriter writer, Block obj) {
    writer.write(obj.toJson());
  }
}

// Hive TypeAdapter for Transaction
class TransactionAdapter extends TypeAdapter<Transaction> {
  @override
  final int typeId = 1;

  @override
  Transaction read(BinaryReader reader) {
    return Transaction.fromJson(Map<String, dynamic>.from(reader.read()));
  }

  @override
  void write(BinaryWriter writer, Transaction obj) {
    writer.write(obj.toJson());
  }
}
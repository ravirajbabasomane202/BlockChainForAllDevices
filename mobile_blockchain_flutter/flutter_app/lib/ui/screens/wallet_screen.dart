import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '../../storage/db_service.dart';
import '../../services/wallet_service.dart';
import '../../blockchain/blockchain.dart';
import '../../blockchain/block.dart';
import '../../blockchain/transaction.dart';
import '../widgets/tx_tile.dart';
import '../../utils/logger.dart';

class WalletScreen extends StatefulWidget {
  const WalletScreen({super.key});

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
  final TextEditingController _toController = TextEditingController();
  final TextEditingController _amountController = TextEditingController();
  final Blockchain _blockchain = Blockchain();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Wallet')),
      // Use a ValueListenableBuilder to reactively rebuild the UI when the
      // blockchain data in Hive changes.
      body: !Hive.isBoxOpen(DbService.chainBoxName)
          ? const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('Loading wallet data...'),
                ],
              ),
            )
          : ValueListenableBuilder<Box>(
        valueListenable: DbService.getChainBox().listenable(),
        builder: (context, box, _) {
          // Directly use the data from the box to ensure it's always up-to-date.
          final List<Block> chain =
              (box.get('main') as List?)?.cast<Block>().toList() ?? [];
          final transactions = _getRecentTransactions(chain);
          String balanceText;
          try {
            // Safely get balance and format it.
            final balance = WalletService.getBalance();
            balanceText = '${balance.toStringAsFixed(4)} MBT';
          } catch (e) {
            Logger.error('Error getting wallet balance: $e');
            balanceText = 'Error loading balance';
          }

          return Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              children: [
                Card(
                  elevation: 4,
                  child: ListTile(
                    title: const Text('Your Balance'),
                    subtitle: Text(balanceText,
                        style: balanceText.startsWith('Error')
                            ? const TextStyle(color: Colors.red)
                            : null),
                    leading: const Icon(Icons.account_balance),
                  ),
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: _toController,
                  decoration: const InputDecoration(
                    labelText: "To (name, e.g., 'Alice')",
                    prefixIcon: Icon(Icons.person),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _amountController,
                  decoration: const InputDecoration(
                    labelText: 'Amount (MBT)',
                    prefixIcon: Icon(Icons.currency_exchange),
                    border: OutlineInputBorder(),
                  ),
                  keyboardType: TextInputType.number,
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: _send,
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 50),
                  ),
                  child: const Text('Send Money'),
                ),
                const SizedBox(height: 20),
                const Text('Recent Transactions',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                Expanded(
                  child: transactions.isEmpty
                      ? const Center(child: Text('No transactions yet'))
                      : ListView.builder(
                          itemCount: transactions.length,
                          itemBuilder: (context, index) =>
                              TxTile(tx: transactions[index]),
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  List<Transaction> _getRecentTransactions(List<Block> chain) {
    final myAddress = WalletService.getAddress();

    // Combine transactions from confirmed blocks and pending transactions for a complete view.
    final allTxs = [
      ...chain.expand((block) => block.transactions),
      ..._blockchain.pendingTransactions,
    ];

    final userTxs = <String, Transaction>{};
    for (final tx in allTxs) {
      if (tx.fromAddress == myAddress || tx.toAddress == myAddress) {
        // Using a map automatically handles duplicates by ID, showing the most recent instance.
        userTxs[tx.id] = tx;
      }
    }

    final sortedTxs = userTxs.values.toList();
    sortedTxs.sort((a, b) => b.timestamp.compareTo(a.timestamp));

    return sortedTxs.take(50).toList(); // Limit to last 50 for performance
  }

  Future<void> _send() async {
    final recipientName = _toController.text;
    final amount = double.tryParse(_amountController.text) ?? 0.0;
    if (recipientName.isEmpty || amount <= 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Invalid recipient or amount')),
        );
      }
      return;
    }

    // Add balance check before attempting to create the transaction.
    final currentBalance = WalletService.getBalance();
    if (amount > currentBalance) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content:
                  Text('Insufficient balance. You have $currentBalance MBT.')),
        );
      }
      return;
    }

    try {
      // Resolve contact name to address to hide crypto jargon from the user
      final toAddress = await WalletService.resolveContact(recipientName);

      final tx = await WalletService.createTransaction(
          toAddress: toAddress, amount: amount);
      await WalletService.sendTransaction(tx);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Sent $amount MBT to $recipientName! Syncing...')),
        );
        // Clear controllers and trigger a rebuild to show the new pending transaction.
        setState(() {
          _toController.clear();
          _amountController.clear();
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: ${e.toString()}')),
        );
      }
    }
  }

  @override
  void dispose() {
    _toController.dispose();
    _amountController.dispose();
    super.dispose();
  }
}
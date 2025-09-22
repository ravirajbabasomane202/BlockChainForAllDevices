import 'package:flutter/material.dart';
import '../../blockchain/transaction.dart';
import '../../services/wallet_service.dart';

class TxTile extends StatelessWidget {
  final Transaction tx;
  const TxTile({super.key, required this.tx});

  @override
  Widget build(BuildContext context) {
    final myAddress = WalletService.getAddress();
    final isIncoming = tx.toAddress == myAddress;
    return Card(
      child: ListTile(
        title: Text(isIncoming ? 'Received' : 'Sent'),
        subtitle: Text(
          '${tx.amount} MBT ${isIncoming ? 'from' : 'to'} ${isIncoming ? tx.fromAddress.substring(0, 8) : tx.toAddress.substring(0, 8)}...',
        ),
        leading: Icon(
          isIncoming ? Icons.arrow_downward : Icons.arrow_upward,
          color: isIncoming ? Colors.green : Colors.red,
        ),
        trailing: Text(tx.timestamp.toString().split(' ')[0]),
      ),
    );
  }
}
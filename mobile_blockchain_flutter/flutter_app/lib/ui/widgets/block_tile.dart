import 'package:flutter/material.dart';
import '../../blockchain/block.dart';

class BlockTile extends StatelessWidget {
  final Block block;
  const BlockTile({super.key, required this.block});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        title: Text('Block #${block.index}'),
        subtitle: Text('Leader: ${block.leaderId} | Tx: ${block.transactions.length}'),
        trailing: Text('${block.hash.substring(0, 8)}...'),
      ),
    );
  }
}
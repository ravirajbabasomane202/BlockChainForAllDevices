import 'package:flutter/material.dart';

import '../../services/reward_service.dart';
class RewardTile extends StatelessWidget {
  final double amount;
  const RewardTile({super.key, required this.amount});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        title: const Text('Unclaimed Rewards'),
        subtitle: Text('${amount.toStringAsFixed(4)} MBT ready to claim'),
        leading: const Icon(Icons.eco),
        trailing: ElevatedButton(
          onPressed: amount > 0
              ? () async {
                  await RewardService.claimRewards();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('Rewards claim initiated!')));
                  }
                }
              : null,
          child: const Text('Claim'),
        ),
      ),
    );
  }
}
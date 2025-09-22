import 'package:flutter/material.dart';

class PeerTile extends StatelessWidget {
  final String id;
  final String status;
  final String role;

  const PeerTile({
    super.key,
    required this.id,
    required this.status,
    required this.role,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(id, overflow: TextOverflow.ellipsis),
      subtitle: Text('Role: $role'),
      trailing: Text(status),
      leading: Icon(
        role == 'You'
            ? Icons.person_pin
            : (status == 'Online' ? Icons.phone : Icons.phonelink_off),
        color: () {
          switch (role) {
            case 'Leader':
              return Colors.green;
            case 'You':
              return Theme.of(context).colorScheme.primary;
            default:
              return Colors.grey;
          }
        }(),
      ),
    );
  }
}
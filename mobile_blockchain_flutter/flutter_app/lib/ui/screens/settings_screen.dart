import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import '../../network/p2p_service.dart';
import '../../network/bootstrap.dart';
import '../../blockchain/crypto.dart';
import '../../services/local_api_service.dart';
import '../../blockchain/blockchain.dart';
import '../../services/key_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final LocalApiService _apiService = LocalApiService();
  final Blockchain _blockchain = Blockchain();
  bool _isApiActive = false;
  bool _isNodeActive = true;

  @override
  void initState() {
    super.initState();
    _isApiActive = _apiService.isRunning;
    // We assume the node is active on app start. A more robust implementation
    // would involve the Blockchain service exposing its active state.
  }

  void _toggleNode(bool value) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(child: CircularProgressIndicator()),
    );

    try {
      if (value) {
        // Activating the node
        await BootstrapService.registerPeer();
        // Re-initializing the blockchain to restart its processes.
        // Note: This might have side effects like resetting uptime for rewards.
        await _blockchain.init();
      } else {
        // Deactivating the node
        _blockchain.dispose(); // Stops block proposal and reporting timers.
        await BootstrapService.unregisterPeer(P2PService.localPeerId);
      }

      if (mounted) {
        setState(() => _isNodeActive = value);
      }
    } finally {
      if (mounted) {
        Navigator.of(context).pop(); // Dismiss loading indicator
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Node is now ${value ? "active" : "inactive"}.')),
        );
      }
    }
  }

  void _toggleApi(bool value) async {
    if (value) {
      await _apiService.start();
      if (mounted && _apiService.isRunning) {
        // Show dialog with auth token
        _showAuthTokenDialog();
      }
    } else {
      await _apiService.stop();
    }
    if (mounted) {
      setState(() {
        _isApiActive = _apiService.isRunning;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text('Local API server is now ${_isApiActive ? "active" : "inactive"}.'),
        ),
      );
    }
  }

  Future<void> _showExportKeyDialog() async {
    final passwordController = TextEditingController();
    final confirmPasswordController = TextEditingController();
    final formKey = GlobalKey<FormState>();

    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Create Export Password'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                    'This password will encrypt your private key. Store it safely.'),
                const SizedBox(height: 16),
                TextFormField(
                  controller: passwordController,
                  obscureText: true,
                  decoration: const InputDecoration(
                      labelText: 'Password', border: OutlineInputBorder()),
                  validator: (val) =>
                      val!.isEmpty ? 'Password cannot be empty' : null,
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: confirmPasswordController,
                  obscureText: true,
                  decoration: const InputDecoration(
                      labelText: 'Confirm Password',
                      border: OutlineInputBorder()),
                  validator: (val) {
                    if (val != passwordController.text) {
                      return 'Passwords do not match';
                    }
                    return null;
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.of(context).pop(true);
                }
              },
              child: const Text('Export'),
            ),
          ],
        ),
      );

      if (confirmed != true || !mounted) return;

      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => const Center(child: CircularProgressIndicator()),
      );

      String? encryptedKey;
      try {
        final password = passwordController.text;
        encryptedKey = await KeyService.exportEncryptedPrivateKey(password);
      } catch (e) {
        debugPrint('Error during key export: $e');
      }

      if (mounted) {
        Navigator.of(context).pop(); // Dismiss loading indicator
      } else {
        return;
      }

      if (encryptedKey != null && mounted) {
        final String? filePath = await FilePicker.platform.saveFile(
          dialogTitle: 'Save Encrypted Key',
          fileName: 'encrypted-private-key.json',
        );

        if (filePath != null) {
          await File(filePath).writeAsString(encryptedKey);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Key exported successfully.')),
            );
          }
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Error exporting key. Is a wallet present?')),
        );
      }
    } finally {
      passwordController.dispose();
      confirmPasswordController.dispose();
    }
  }

  void _showAuthTokenDialog() {
    const token = LocalApiService.authToken;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Local API Enabled'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                  'The local API is running. Use the following token to authenticate from other applications on this device.\n\nHeader:\nAuthorization: Bearer <token>',
                  style: TextStyle(fontSize: 14)),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(8),
                color: Theme.of(context).colorScheme.secondary.withOpacity(0.1),
                child: SelectableText(token,
                    style: const TextStyle(fontFamily: 'monospace')),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            child: const Text('Copy'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: token));
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Auth token copied to clipboard')),
                );
              }
            },
          ),
          ElevatedButton(
            child: const Text('Done'),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          ListTile(
            title: const Text('Your Identity'),
            subtitle:
                Text(CryptoService.getDid(), overflow: TextOverflow.ellipsis),
            leading: const Icon(Icons.person),
            trailing: IconButton(
              icon: const Icon(Icons.copy),
              onPressed: () async {
                final did = CryptoService.getDid();
                await Clipboard.setData(ClipboardData(text: did));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('DID copied to clipboard')),
                  );
                }
              },
            ),
          ),
          ListTile(
            title: const Text('View DID Document'),
            leading: const Icon(Icons.description_outlined),
            onTap: () {
              final didDocument = CryptoService.generateDidDocument();
              final prettyJson =
                  const JsonEncoder.withIndent('  ').convert(didDocument);
              showDialog(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('DID Document'),
                  content: SingleChildScrollView(
                    child: Text(prettyJson),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              );
            },
          ),
          const Divider(),
          SwitchListTile(
            title: const Text('Node Active'),
            subtitle: Text(_isNodeActive
                ? 'Proposing blocks and reporting stats'
                : 'Inactive'),
            value: _isNodeActive,
            onChanged: _toggleNode,
          ),
          ListTile(
            title: const Text('Export Private Key'),
            leading: const Icon(Icons.security),
            onTap: _showExportKeyDialog,
          ),
          ListTile(
            title: const Text('Unregister Node'),
            leading: const Icon(Icons.logout),
            onTap: () async {
              if (P2PService.localPeerId.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Node is not registered.')),
                );
                return;
              }
              await BootstrapService.unregisterPeer(P2PService.localPeerId);
            },
          ),
          // Local API toggle (extensible)
          SwitchListTile(
            title: const Text('Local API (for other apps)'),
            subtitle:
                Text(_isApiActive ? 'Running on localhost:8080' : 'Inactive'),
            value: _isApiActive,
            onChanged: _toggleApi,
          ),
        ],
      ),
    );
  }
}
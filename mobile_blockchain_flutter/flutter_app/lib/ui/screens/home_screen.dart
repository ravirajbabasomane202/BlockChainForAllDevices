import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import '../../blockchain/blockchain.dart';
import '../../network/bootstrap.dart';
import '../../storage/db_service.dart';
import '../../network/p2p_service.dart';
import '../../utils/constants.dart';
import '../../utils/logger.dart';
import '../widgets/peer_tile.dart';
import '../widgets/reward_tile.dart';
import 'wallet_screen.dart';


class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final Blockchain _blockchain = Blockchain();
  Map<String, dynamic> networkStats = {};
  List<String> _allNetworkPeers = [];
  bool isLoading = true;

  @override
  void initState() {
    super.initState();
    _fetchDashboardData();
  }

  Future<void> _fetchDashboardData() async {
    if (!mounted) return;
    setState(() => isLoading = true);
    try {
      // Fetch network stats and all peers concurrently.
      final responses = await Future.wait([
        http.get(Uri.parse('$bootstrapServerUrl/api/network_stats')),
        BootstrapService.getPeers(),
      ]);

      final statsResponse = responses[0] as http.Response;
      final allPeers = responses[1] as List<String>;

      if (statsResponse.statusCode == 200) {
        if (mounted) {
          setState(() {
            networkStats = jsonDecode(statsResponse.body);
            _allNetworkPeers = allPeers;
          });
        }
      } else {
        Logger.error(
            'Failed to fetch network stats: ${statsResponse.statusCode}');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not fetch network stats. Pull to refresh.')),
          );
        }
      }
    } catch (e, s) {
      Logger.error('Error fetching dashboard data: $e\n$s');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not fetch network data. Pull to refresh.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard'),
        actions: [
          IconButton(
            icon: const Icon(Icons.account_balance_wallet),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const WalletScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _fetchDashboardData,
          ),
        ],
      ),
      body: !Hive.isBoxOpen(DbService.chainBoxName)
          ? const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('Initializing database...'),
                ],
              ),
            )
          : ValueListenableBuilder(
        valueListenable: Hive.box(DbService.chainBoxName).listenable(),
        builder: (context, Box box, _) {
          final chain = _blockchain.chain;
          return RefreshIndicator(
            onRefresh: _fetchDashboardData,
            child: isLoading
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding: const EdgeInsets.all(16.0),
                    children: [
                      // Unclaimed Rewards
                      ValueListenableBuilder(
                        valueListenable: Hive.box('reward_state').listenable(keys: const ['unclaimed_rewards']),
                        builder: (context, Box rewardBox, __) {
                          final amount = rewardBox.get('unclaimed_rewards', defaultValue: 0.0) as double;
                          return RewardTile(amount: amount);
                        },
                      ),
                      const SizedBox(height: 16),
                      // Blockchain Stats
                      Card(
                        elevation: 4,
                        child: Padding(
                          padding: const EdgeInsets.all(16.0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Blockchain Stats',
                                style: TextStyle(
                                    fontSize: 18, fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 8),
                              ListTile(
                                leading: const Icon(Icons.height),
                                title: Text(
                                    'Chain Height: ${networkStats['total_blocks'] ?? chain.length}'),
                              ),
                              ListTile(
                                leading: const Icon(Icons.swap_horiz),
                                title: Text(
                                    'Total Transactions: ${networkStats['total_transactions'] ?? 0}'),
                              ),
                              ListTile(
                                leading: const Icon(Icons.leaderboard),
                                title: Builder(builder: (context) {
                                  final leader = networkStats['current_leader'] as String?;
                                  final leaderDisplay = leader != null && leader.length > 8
                                      ? '${leader.substring(0, 8)}...'
                                      : (leader ?? '...');
                                  return Text('Current Leader: $leaderDisplay');
                                }),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      // Network Peers
                      Card(
                        elevation: 4,
                        child: Padding(
                          padding: const EdgeInsets.all(16.0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Network Peers',
                                style: TextStyle(
                                    fontSize: 18, fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 8),
                              ValueListenableBuilder<List<String>>(
                                valueListenable: P2PService.connectedPeersNotifier,
                                builder: (context, connectedPeers, child) {
                                  final totalPeers = _allNetworkPeers.toSet();
                                  if (P2PService.localPeerId.isNotEmpty) {
                                    totalPeers.add(P2PService.localPeerId);
                                  }
                                  final connectedPeersSet = connectedPeers.toSet();
                                  if (P2PService.localPeerId.isNotEmpty) {
                                    connectedPeersSet.add(P2PService.localPeerId);
                                  }

                                  return Column(
                                    children: [
                                      ListTile(
                                        leading: const Icon(Icons.devices),
                                        title: Text('Total Peers: ${totalPeers.length} | Connected: ${connectedPeersSet.length}'),
                                      ),
                                      const Divider(),
                                      ..._buildPeerTiles(totalPeers),
                                    ],
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
          );
        },
      ),
    );
  }

  List<Widget> _buildPeerTiles(Set<String> allPeerIds) {
    if (allPeerIds.isEmpty) {
      return [
        const ListTile(
          title: Text('No peers found.'),
          leading: Icon(Icons.device_unknown),
        ),
      ];
    }
    final currentLeader =
        networkStats['current_leader'] ?? _blockchain.consensus.currentLeader;
    final connectedPeers = P2PService.connectedPeersNotifier.value.toSet();
    if (P2PService.localPeerId.isNotEmpty) {
      connectedPeers.add(P2PService.localPeerId);
    }

    final sortedPeers = allPeerIds.toList()..sort((a, b) {
      if (a == P2PService.localPeerId) return -1;
      if (b == P2PService.localPeerId) return 1;
      return a.compareTo(b);
    });

    return sortedPeers.map((peerId) {
      String role;
      if (peerId == P2PService.localPeerId) {
        role = 'You';
      } else if (peerId == currentLeader) {
        role = 'Leader';
      } else {
        role = 'Validator';
      }
      final status = connectedPeers.contains(peerId) ? 'Online' : 'Offline';
      return PeerTile(
        id: peerId,
        status: status,
        role: role,
      );
    }).toList();
  }
}
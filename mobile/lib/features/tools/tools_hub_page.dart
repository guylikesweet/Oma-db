import 'package:flutter/material.dart';

import '../../data/api_client.dart';
import '../../data/local_database.dart';
import '../../data/sync_repository.dart';
import '../inventory/stock_tab.dart';
import '../shipping/shipping_cost_calculator_page.dart';

/// A single entry point for operational utilities that previously sat behind
/// separate navigation paths. It deliberately reuses existing feature pages.
class ToolsHubPage extends StatelessWidget {
  const ToolsHubPage({
    super.key,
    required this.api,
    required this.local,
    required this.repo,
    required this.refreshKey,
  });

  final ApiClient api;
  final LocalDatabase local;
  final SyncRepository repo;
  final int refreshKey;

  void _open(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    Widget tool({
      required IconData icon,
      required String title,
      required String description,
      required VoidCallback onTap,
      Color? accent,
    }) {
      final color = accent ?? scheme.primary;
      return Card(
        margin: const EdgeInsets.only(bottom: 11),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .11),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Icon(icon, color: color, size: 24),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(description, style: TextStyle(
                        fontSize: 11, height: 1.35,
                        color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded,
                  color: scheme.onSurfaceVariant),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Tools')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF123D2F), Color(0xFF087653)],
              ),
              borderRadius: BorderRadius.circular(21),
            ),
            child: const Row(
              children: [
                Icon(Icons.handyman_rounded, color: Color(0xFFFFA16F), size: 35),
                SizedBox(width: 13),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('OPERATIONS TOOLKIT', style: TextStyle(
                      color: Color(0xFFC7E3D5), fontSize: 9,
                      fontWeight: FontWeight.w900, letterSpacing: 1.1)),
                    SizedBox(height: 5),
                    Text('Get operational work done',
                      style: TextStyle(color: Colors.white, fontSize: 18,
                        fontWeight: FontWeight.w900)),
                  ],
                )),
              ],
            ),
          ),
          const SizedBox(height: 17),
          tool(
            icon: Icons.warehouse_rounded,
            title: 'Stock & purchasing',
            description: 'Review inventory, record progressive stock intake, and adjust stock.',
            onTap: () => _open(context, StockPage(
              api: api, local: local, repo: repo, refreshKey: refreshKey)),
          ),
          tool(
            icon: Icons.calculate_rounded,
            title: 'Shipping cost calculator',
            description: 'Calculate shipment estimates using the existing Oma rates and rules.',
            accent: const Color(0xFFE18A37),
            onTap: () => _open(context, const ShippingCostCalculatorPage()),
          ),
        ],
      ),
    );
  }
}

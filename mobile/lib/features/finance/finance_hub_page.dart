import 'package:flutter/material.dart';

import '../../data/api_client.dart';
import '../../profit_allocations_page.dart';
import '../reports/reports_home_page.dart';

/// Finance entry point for financial close and business-performance reporting.
class FinanceHubPage extends StatelessWidget {
  const FinanceHubPage({
    super.key,
    required this.api,
    required this.isAdmin,
  });

  final ApiClient api;
  final bool isAdmin;

  void _open(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    Widget financeTool({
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
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 49,
                  height: 49,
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
                        fontSize: 11, height: 1.4,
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
      appBar: AppBar(title: const Text('Finance')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
        children: [
          Container(
            padding: const EdgeInsets.all(19),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF172F28), Color(0xFF17684D)],
              ),
              borderRadius: BorderRadius.circular(22),
            ),
            child: const Row(
              children: [
                Icon(Icons.account_balance_wallet_rounded,
                  color: Color(0xFFFFA16F), size: 36),
                SizedBox(width: 13),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('FINANCIAL CONTROL', style: TextStyle(
                      color: Color(0xFFC7E3D5), fontSize: 9,
                      fontWeight: FontWeight.w900, letterSpacing: 1.1)),
                    SizedBox(height: 5),
                    Text('Know what the business earns',
                      style: TextStyle(color: Colors.white, fontSize: 18,
                        fontWeight: FontWeight.w900)),
                  ],
                )),
              ],
            ),
          ),
          const SizedBox(height: 18),
          if (isAdmin)
            financeTool(
              icon: Icons.pie_chart_rounded,
              title: 'Profit allocation',
              description: 'Review eligible fully paid sales and manage monthly 50/30/20 allocation and disbursement records.',
              onTap: () => _open(context, ProfitAllocationsPage(api: api)),
            ),,
          financeTool(
            icon: Icons.insights_rounded,
            title: 'Financial and business reports',
            description: 'Review sales performance, shipping costs, inventory health and customer insights.',
            accent: const Color(0xFFE18A37),
            onTap: () => _open(context, ReportsPage(api: api)),
          ),
        ],
      ),
    );
  }
}

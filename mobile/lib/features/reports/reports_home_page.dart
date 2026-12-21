import 'package:flutter/material.dart';

import '../../data/api_client.dart';
import '../../widgets/feature_hero.dart';
import 'report_page.dart';
import 'product_insights_page.dart';
import 'customer_insights_page.dart';

class ReportsPage extends StatelessWidget {
  const ReportsPage({super.key, required this.api});

  final ApiClient api;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    void open(Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

    Widget reportCard({
      required IconData icon,
      required String title,
      required String subtitle,
      required String detail,
      required VoidCallback onTap,
      required Color accent,
    }) {
      return Card(
        margin: const EdgeInsets.only(bottom: 12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(color: accent.withValues(alpha: .11), borderRadius: BorderRadius.circular(16)),
                child: Icon(icon, color: accent, size: 25),
              ),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(subtitle, style: TextStyle(fontSize: 11, height: 1.35, color: scheme.onSurfaceVariant)),
                const SizedBox(height: 7),
                Text(detail.toUpperCase(), style: TextStyle(fontSize: 9, letterSpacing: .7, fontWeight: FontWeight.w900, color: accent)),
              ])),
              Icon(Icons.arrow_forward_ios_rounded, size: 15, color: scheme.onSurfaceVariant),
            ]),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Reports & insights')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          const OmaFeatureHero(
            eyebrow: 'BUSINESS INTELLIGENCE',
            title: 'Business performance',
            subtitle: 'Explore sales trends, customer value, fulfilment and inventory.',
            icon: Icons.insights_rounded,
          ),
          const SizedBox(height: 18),
          reportCard(icon: Icons.point_of_sale_rounded, title: 'Sales performance', subtitle: 'Revenue, orders and sales activity', detail: 'Includes date-range filtering', accent: scheme.primary,
            onTap: () => open(ReportPage(title: 'Sales', type: 'sales', load: api.salesReport, loadRange: api.salesReport))),
          reportCard(icon: Icons.local_shipping_rounded, title: 'Shipping overview', subtitle: 'Shipment costs, batches and fulfilment', detail: 'Shipping report', accent: scheme.secondary,
            onTap: () => open(ReportPage(title: 'Shipping', type: 'shipping', load: api.shippingReport))),
          reportCard(icon: Icons.inventory_2_rounded, title: 'Inventory health', subtitle: 'Stock levels, product costs and availability', detail: 'Inventory report', accent: scheme.tertiary,
            onTap: () => open(ReportPage(title: 'Inventory', type: 'inventory', load: api.inventoryReport))),
          reportCard(icon: Icons.insights_rounded, title: 'Product performance', subtitle: 'Top-selling products and stock with no sales in the last 90 days', detail: 'Product insights · Last 90 days', accent: scheme.secondary,
            onTap: () => open(ProductInsightsPage(api: api))),
          reportCard(icon: Icons.people_alt_rounded, title: 'Customer insights', subtitle: 'Repeat purchases, lifetime payments and outstanding product balances', detail: 'Customer purchase history', accent: scheme.tertiary,
            onTap: () => open(CustomerInsightsPage(api: api))),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../widgets/feature_hero.dart';
import 'report_formatters.dart';

class ProductInsightsPage extends StatefulWidget {
  const ProductInsightsPage({super.key, required this.api});

  final ApiClient api;

  @override
  State<ProductInsightsPage> createState() => _ProductInsightsPageState();
}

class _ProductInsightsPageState extends State<ProductInsightsPage> {
  bool loading = true;
  String? error;
  List<Map<String, dynamic>> topProducts = [];
  List<Map<String, dynamic>> dormantProducts = [];

  String _iso(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  Future<void> load() async {
    if (mounted) {
      setState(() {
        loading = true;
        error = null;
      });
    }

    try {
      final end = DateTime.now();
      final start = end.subtract(const Duration(days: 89));
      final results = await Future.wait([
        widget.api.salesReport(startDate: _iso(start), endDate: _iso(end)),
        widget.api.inventoryReport(),
      ]);

      final report = Map<String, dynamic>.from(results[0] as Map);
      final sales = (report['sales'] as List?) ?? const [];
      final products = results[1] as List;

      final performance = <String, Map<String, dynamic>>{};
      for (final rawSale in sales) {
        if (rawSale is! Map) continue;
        final sale = Map<String, dynamic>.from(rawSale);
        if (sale['order_status'] == 'Cancelled' ||
            sale['payment_status'] == 'Refunded') {
          continue;
        }
        final saleId = sale['id'];
        final saleDate = sale['sale_date']?.toString();
        final items = (sale['items'] as List?) ?? const [];
        for (final rawItem in items) {
          if (rawItem is! Map) continue;
          final item = Map<String, dynamic>.from(rawItem);
          final productId = item['product_id'];
          final key = productId?.toString() ??
              (item['product_name']?.toString() ?? 'unknown');
          final quantity = (item['qty'] as num?)?.toInt() ?? 0;
          final unitPrice = (item['unit_price'] as num?)?.toDouble() ??
              double.tryParse('${item['unit_price'] ?? ''}') ??
              0;
          final row = performance.putIfAbsent(
            key,
            () => {
              'product_id': productId,
              'name': item['product_name']?.toString() ?? 'Product',
              'units': 0,
              'ordered_value': 0.0,
              'orders': <String>{},
              'last_sale_date': saleDate,
            },
          );
          row['units'] = (row['units'] as int) + quantity;
          row['ordered_value'] =
              (row['ordered_value'] as double) + (quantity * unitPrice);
          if (saleId != null) {
            (row['orders'] as Set<String>).add(saleId.toString());
          }
          final previousDate = row['last_sale_date']?.toString() ?? '';
          if (saleDate != null && saleDate.compareTo(previousDate) > 0) {
            row['last_sale_date'] = saleDate;
          }
        }
      }

      final productById = <String, Map<String, dynamic>>{
        for (final raw in products.whereType<Map>())
          if (raw['id'] != null)
            raw['id'].toString(): Map<String, dynamic>.from(raw),
      };
      final ranked = performance.values.map<Map<String, dynamic>>((row) {
        final product = productById[row['product_id']?.toString()];
        final stock = num.tryParse('${product?['stock'] ?? ''}')?.toDouble();
        final units = (row['units'] as int).toDouble();
        final dailyUnits = units / 90;
        final daysRemaining = stock != null && dailyUnits > 0
            ? (stock / dailyUnits).ceil()
            : null;
        return <String, dynamic>{
          ...row,
          'orders': (row['orders'] as Set<String>).length,
          'current_stock': stock,
          'estimated_days_remaining': daysRemaining,
        };
      }).toList()
        ..sort((a, b) =>
            (b['ordered_value'] as double).compareTo(
              a['ordered_value'] as double,
            ));

      final soldIds = performance.keys.toSet();
      final dormant = products
          .whereType<Map>()
          .map((raw) => Map<String, dynamic>.from(raw))
          .where((product) {
            final stock = (product['stock'] as num?)?.toInt() ?? 0;
            return stock > 0 &&
                !soldIds.contains(product['id']?.toString());
          })
          .toList()
        ..sort((a, b) =>
            ((b['stock'] as num?)?.toInt() ?? 0).compareTo(
              (a['stock'] as num?)?.toInt() ?? 0,
            ));

      if (!mounted) return;
      setState(() {
        topProducts = ranked;
        dormantProducts = dormant;
        loading = false;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        error = userFacingError(exception);
        loading = false;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  Widget _sectionTitle(BuildContext context, String title, String subtitle) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 20, 2, 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w900,
          )),
          const SizedBox(height: 3),
          Text(subtitle, style: TextStyle(
            fontSize: 11,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          )),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Product performance'),
        actions: [
          IconButton(
            tooltip: 'Refresh product insights',
            onPressed: loading ? null : load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: loading
          ? const Center(child: BrandLoader())
          : error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cloud_off_rounded,
                          size: 38, color: scheme.error),
                        const SizedBox(height: 10),
                        const Text('Product insights could not be loaded',
                          style: TextStyle(fontWeight: FontWeight.w900)),
                        const SizedBox(height: 6),
                        Text(error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: load,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                    children: [
                      const OmaFeatureHero(
                        eyebrow: 'LAST 90 DAYS',
                        title: 'What is moving in your catalogue?',
                        subtitle: 'Ordered value excludes cancelled/refunded orders. Stock-cover estimates use the last 90 days of unit sales and current stock.',
                        icon: Icons.insights_rounded,
                      ),
                      _sectionTitle(context, 'Top products',
                        'Ranked by ordered value, not by profit.'),
                      if (topProducts.isEmpty)
                        const Card(child: Padding(
                          padding: EdgeInsets.all(18),
                          child: Text('No product sales were recorded in this period.'),
                        ))
                      else
                        ...topProducts.take(12).map((product) {
                          final value = product['ordered_value'] as double;
                          final maximum = (topProducts.first['ordered_value'] as double);
                          final ratio = maximum <= 0
                              ? 0.0
                              : (value / maximum).clamp(0.0, 1.0).toDouble();
                          return Card(
                            margin: const EdgeInsets.only(bottom: 9),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(children: [
                                    Expanded(child: Text(
                                      '${product['name']}',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.w800),
                                    )),
                                    const SizedBox(width: 8),
                                    Text(reportMoney(value),
                                      style: TextStyle(color: scheme.primary,
                                        fontWeight: FontWeight.w900)),
                                  ]),
                                  const SizedBox(height: 9),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(20),
                                    child: LinearProgressIndicator(
                                      value: ratio,
                                      minHeight: 7,
                                      backgroundColor: scheme.surfaceContainerHighest,
                                    ),
                                  ),
                                  const SizedBox(height: 7),
                                  Text(
                                    '${product['units']} units • ${product['orders']} orders • Last sold ${product['last_sale_date'] ?? '—'}',
                                    style: TextStyle(fontSize: 11,
                                      color: scheme.onSurfaceVariant),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    product['current_stock'] == null
                                        ? 'Current stock unavailable'
                                        : product['estimated_days_remaining'] == null
                                            ? '${product['current_stock']} in stock • No recent sales velocity to estimate stock cover'
                                            : '${product['current_stock']} in stock • Approx. ${product['estimated_days_remaining']} days of stock at the 90-day sales rate',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      _sectionTitle(context, 'Stock with no recent sales',
                        'Products currently in stock with no recorded sales in this 90-day window.'),
                      if (dormantProducts.isEmpty)
                        const Card(child: Padding(
                          padding: EdgeInsets.all(18),
                          child: Text('Every in-stock product has recorded sales in this period.'),
                        ))
                      else
                        ...dormantProducts.take(30).map((product) => Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            leading: Icon(Icons.inventory_2_outlined,
                              color: scheme.tertiary),
                            title: Text('${product['name'] ?? 'Product'}',
                              style: const TextStyle(fontWeight: FontWeight.w800)),
                            subtitle: Text(product['sku']?.toString() ?? 'No SKU'),
                            trailing: Text('${product['stock']} in stock',
                              style: TextStyle(color: scheme.error,
                                fontWeight: FontWeight.w800, fontSize: 12)),
                          ),
                        )),
                    ],
                  ),
                ),
    );
  }
}


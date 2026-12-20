import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../brand_loader.dart';

import '../../data/api_client.dart';
import '../../core/network_errors.dart';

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
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(color: scheme.primaryContainer.withValues(alpha: .72), borderRadius: BorderRadius.circular(22)),
            child: Row(children: [
              Icon(Icons.insights_rounded, color: scheme.onPrimaryContainer, size: 28),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Business performance', style: TextStyle(color: scheme.onPrimaryContainer, fontWeight: FontWeight.w900, fontSize: 17)),
                const SizedBox(height: 4),
                Text('Explore your sales, fulfilment and inventory records.', style: TextStyle(color: scheme.onPrimaryContainer.withValues(alpha: .82), fontSize: 11, height: 1.35)),
              ])),
            ]),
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

      final ranked = performance.values.map<Map<String, dynamic>>((row) {
        return <String, dynamic>{
          ...row,
          'orders': (row['orders'] as Set<String>).length,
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
                      Container(
                        padding: const EdgeInsets.all(17),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Color(0xFF062F24), Color(0xFF087653)],
                          ),
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('LAST 90 DAYS',
                              style: TextStyle(color: Color(0xFFBCE8D5),
                                fontSize: 9, fontWeight: FontWeight.w900,
                                letterSpacing: 1.1)),
                            SizedBox(height: 7),
                            Text('What is moving in your catalogue?',
                              style: TextStyle(color: Colors.white,
                                fontSize: 19, fontWeight: FontWeight.w900)),
                            SizedBox(height: 4),
                            Text('Ordered value is based on item quantity × recorded unit price. Cancelled and refunded orders are excluded.',
                              style: TextStyle(color: Colors.white70,
                                fontSize: 11, height: 1.4)),
                          ],
                        ),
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
                                    Text(_money(value),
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

class CustomerInsightsPage extends StatefulWidget {
  const CustomerInsightsPage({super.key, required this.api});

  final ApiClient api;

  @override
  State<CustomerInsightsPage> createState() => _CustomerInsightsPageState();
}

class _CustomerInsightsPageState extends State<CustomerInsightsPage> {
  bool loading = true;
  String? error;
  List<Map<String, dynamic>> customers = [];

  double _number(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse('${value ?? ''}') ?? 0;
  }

  String _phoneKey(dynamic value) =>
      '${value ?? ''}'.replaceAll(RegExp(r'[^0-9]'), '');

  Future<void> load() async {
    if (mounted) {
      setState(() {
        loading = true;
        error = null;
      });
    }

    try {
      final sales = await widget.api.sales();
      final grouped = <String, Map<String, dynamic>>{};

      for (final raw in sales) {
        if (raw is! Map) continue;
        final sale = Map<String, dynamic>.from(raw);
        if (sale['order_status'] == 'Cancelled' ||
            sale['payment_status'] == 'Refunded') {
          continue;
        }

        final phone = _phoneKey(sale['customer_phone']);
        final key = phone.isNotEmpty
            ? phone
            : 'sale-${sale['id'] ?? grouped.length}';
        final name = sale['customer_name']?.toString().trim();
        final paid = _number(sale['amount_paid']);
        final outstanding = _number(sale['product_balance']);
        final order = <String, dynamic>{
          'order_id': sale['order_id'] ?? sale['id'],
          'sale_date': sale['sale_date'],
          'order_status': sale['order_status'],
          'payment_status': sale['payment_status'],
          'amount_paid': paid,
          'product_balance': outstanding,
        };

        final customer = grouped.putIfAbsent(
          key,
          () => {
            'name': (name == null || name.isEmpty) ? 'Customer' : name,
            'phone': sale['customer_phone']?.toString() ?? '',
            'orders': <Map<String, dynamic>>[],
            'lifetime_paid': 0.0,
            'outstanding': 0.0,
            'last_order_date': sale['sale_date']?.toString() ?? '',
          },
        );
        (customer['orders'] as List<Map<String, dynamic>>).add(order);
        customer['lifetime_paid'] =
            (customer['lifetime_paid'] as double) + paid;
        customer['outstanding'] =
            (customer['outstanding'] as double) + outstanding;
        final currentLast = customer['last_order_date'] as String;
        final saleDate = sale['sale_date']?.toString() ?? '';
        if (saleDate.compareTo(currentLast) > 0) {
          customer['last_order_date'] = saleDate;
        }
      }

      final ranked = grouped.values.map<Map<String, dynamic>>((customer) {
        final orders = List<Map<String, dynamic>>.from(
          customer['orders'] as List,
        )..sort((a, b) => '${b['sale_date'] ?? ''}'.compareTo(
            '${a['sale_date'] ?? ''}',
          ));
        return <String, dynamic>{
          ...customer,
          'orders': orders,
          'order_count': orders.length,
        };
      }).toList()
        ..sort((a, b) =>
            (b['lifetime_paid'] as double).compareTo(
              a['lifetime_paid'] as double,
            ));

      if (!mounted) return;
      setState(() {
        customers = ranked;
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

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final repeatCustomers =
        customers.where((customer) => (customer['order_count'] as int) > 1).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Customer insights'),
        actions: [
          IconButton(
            tooltip: 'Refresh customer insights',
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
                        const Text('Customer insights could not be loaded',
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
                      Card(
                        color: scheme.secondaryContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(15),
                          child: Wrap(
                            spacing: 28,
                            runSpacing: 12,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Customers',
                                    style: TextStyle(fontSize: 11)),
                                  Text('${customers.length}',
                                    style: const TextStyle(
                                      fontSize: 21,
                                      fontWeight: FontWeight.w900,
                                    )),
                                ],
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Repeat customers',
                                    style: TextStyle(fontSize: 11)),
                                  Text('$repeatCustomers',
                                    style: const TextStyle(
                                      fontSize: 21,
                                      fontWeight: FontWeight.w900,
                                    )),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        'Lifetime payments are the verified sale payments returned by the server, excluding cancelled and refunded orders.',
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 11,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (customers.isEmpty)
                        const Card(child: Padding(
                          padding: EdgeInsets.all(18),
                          child: Text('No customer purchase history is available yet.'),
                        ))
                      else
                        ...customers.take(100).map((customer) {
                          final orders = customer['orders'] as List<Map<String, dynamic>>;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 9),
                            child: ExpansionTile(
                              leading: CircleAvatar(
                                backgroundColor: scheme.primaryContainer,
                                child: Icon(Icons.person_rounded,
                                  color: scheme.onPrimaryContainer),
                              ),
                              title: Text('${customer['name']}',
                                style: const TextStyle(fontWeight: FontWeight.w800)),
                              subtitle: Text(
                                '${customer['order_count']} orders • Last order ${customer['last_order_date']}',
                              ),
                              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text('Lifetime paid'),
                                    Text(_money(customer['lifetime_paid']),
                                      style: TextStyle(color: scheme.primary,
                                        fontWeight: FontWeight.w900)),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text('Outstanding product balance'),
                                    Text(_money(customer['outstanding']),
                                      style: TextStyle(color: scheme.error,
                                        fontWeight: FontWeight.w800)),
                                  ],
                                ),
                                if ('${customer['phone']}'.trim().isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text('Phone: ${customer['phone']}',
                                      style: TextStyle(color: scheme.onSurfaceVariant,
                                        fontSize: 11)),
                                  ),
                                ],
                                const Divider(height: 18),
                                ...orders.take(10).map((order) => ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text('Order ${order['order_id']}'),
                                  subtitle: Text(
                                    '${order['sale_date'] ?? 'Date unavailable'} • ${order['order_status'] ?? 'Status unavailable'} • ${order['payment_status'] ?? 'Payment status unavailable'}',
                                  ),
                                  trailing: Text(_money(order['amount_paid']),
                                    style: const TextStyle(fontWeight: FontWeight.w800)),
                                )),
                                if (orders.length > 10)
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      'Showing 10 of ${orders.length} orders.',
                                      style: TextStyle(fontSize: 11,
                                        color: scheme.onSurfaceVariant),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        }),
                    ],
                  ),
                ),
    );
  }
}

String _money(dynamic v) {
  if (v == null) return '₦0.00';
  final n = v is num ? v : num.tryParse('$v') ?? 0;
  return '₦${n.toStringAsFixed(2)}';
}

class ReportPage extends StatefulWidget {
  const ReportPage({
    super.key,
    required this.title,
    required this.type,
    required this.load,
    this.loadRange,
  });

  final String title;
  final String type;
  final Future<dynamic> Function() load;

  /// Only the sales report supports a date range (the API's other reports
  /// are not date-based). When provided, a range picker is shown.
  final Future<dynamic> Function({
    String? startDate,
    String? endDate,
  })? loadRange;

  @override
  State<ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends State<ReportPage> {
  DateTimeRange? range;
  late Future<dynamic> future;

  @override
  void initState() {
    super.initState();
    future = _fetch();
  }

  String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  int _periodDays(dynamic data) {
    if (data is Map) {
      final start = DateTime.tryParse('${data['start_date'] ?? ''}');
      final end = DateTime.tryParse('${data['end_date'] ?? ''}');
      if (start != null && end != null) {
        return end.difference(start).inDays.abs() + 1;
      }
    }
    return 30;
  }

  Future<dynamic> _fetch() {
    final lr = widget.loadRange;
    if (lr != null) {
      return lr(
        startDate: range == null ? null : _iso(range!.start),
        endDate: range == null ? null : _iso(range!.end),
      );
    }
    return widget.load();
  }

  void _reload() {
    setState(() => future = _fetch());
  }

  String _csvCell(dynamic value) {
    final text = value == null ? '' : '$value';
    return '"${text.replaceAll('"', '""')}"';
  }

  Future<void> _exportCsv(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return;
    final columns = switch (widget.type) {
      'shipping' => const [
          'sale_id',
          'customer_name',
          'batch_name',
          'batch_status',
          'estimated_shipping_cost',
          'actual_shipping_cost',
          'shipping_payment_settled',
        ],
      'inventory' => const [
          'id',
          'name',
          'sku',
          'stock',
          'cost',
          'selling_price',
        ],
      _ => const [
          'order_id',
          'sale_date',
          'customer_name',
          'payment_status',
          'order_status',
          'total_amount',
          'amount_paid',
          'product_balance',
          'profit',
        ],
    };
    final lines = <String>[
      columns.map(_csvCell).join(','),
      for (final row in rows)
        columns.map((column) => _csvCell(row[column])).join(','),
    ];
    final bytes = Uint8List.fromList(utf8.encode(lines.join('\r\n')));
    try {
      await Share.shareXFiles(
        [
          XFile.fromData(
            bytes,
            mimeType: 'text/csv',
            name: 'oma-${widget.type}-report.csv',
          ),
        ],
        text: 'OmaSales ${widget.title} report',
      );
    } catch (exception) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(exception))),
        );
      }
    }
  }

  Future<void> pick() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1),
      initialDateRange: range,
    );
    if (picked != null) {
      setState(() {
        range = picked;
        future = _fetch();
      });
    }
  }

  void clear() {
    setState(() {
      range = null;
      future = _fetch();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            tooltip: 'Refresh report',
            onPressed: _reload,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
            decoration: const BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                colors: [Color(0xFF062F24), Color(0xFF087653)]),
              borderRadius: BorderRadius.all(Radius.circular(22)),
            ),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('BUSINESS INTELLIGENCE',
                  style: TextStyle(color: Color(0xFFBCE8D5), fontSize: 9,
                    fontWeight: FontWeight.w900, letterSpacing: 1.15)),
                const SizedBox(height: 6),
                Text(widget.title,
                  style: const TextStyle(color: Colors.white, fontSize: 20,
                    fontWeight: FontWeight.w900, letterSpacing: -.5)),
                const SizedBox(height: 3),
                Text('A focused view of your business performance.',
                  style: TextStyle(color: Colors.white.withValues(alpha: .78), fontSize: 11)),
              ])),
              const Icon(Icons.insights_rounded, color: Color(0xFFFFA17B), size: 31),
            ]),
          ),
          if (widget.loadRange != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: pick,
                      icon: const Icon(Icons.date_range),
                      label: Text(
                        range == null
                            ? 'Date range (default: last 30 days)'
                            : '${_iso(range!.start)}  →  ${_iso(range!.end)}',
                      ),
                    ),
                  ),
                  if (range != null)
                    IconButton(
                      onPressed: clear,
                      icon: const Icon(Icons.close),
                      tooltip: 'Back to last 30 days',
                    ),
                ],
              ),
            ),
          Expanded(
            child: FutureBuilder<dynamic>(
              future: future,
              builder: (_, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 440),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.cloud_off_rounded,
                              size: 38,
                              color: Theme.of(context).colorScheme.error,
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Report could not be loaded',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 16,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              userFacingError(snapshot.error!),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 14),
                            OutlinedButton.icon(
                              onPressed: _reload,
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('Try again'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                if (snapshot.connectionState !=
                        ConnectionState.done &&
                    !snapshot.hasData) {
                  return const Center(
                    child: BrandLoader(),
                  );
                }

                final data = snapshot.data;

                Map<String, dynamic>? totals;
                final List<dynamic> list;

                if (data is Map && data['sales'] is List) {
                  list = List<dynamic>.from(data['sales'] as List);
                  if (data['totals'] is Map) {
                    totals = Map<String, dynamic>.from(
                      data['totals'] as Map,
                    );
                  }
                } else if (data is List) {
                  list = data;
                } else {
                  list = [data];
                }

                final period = (data is Map &&
                        data['start_date'] != null)
                    ? 'Showing ${data['start_date']} to ${data['end_date']}'
                    : null;

                final rows = list
                    .whereType<Map>()
                    .map((m) => Map<String, dynamic>.from(m))
                    .toList();

                return ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    if (period != null)
                      Padding(
                        padding:
                            const EdgeInsets.only(bottom: 8),
                        child: Text(
                          period,
                          style: const TextStyle(
                            color: Colors.grey,
                          ),
                        ),
                      ),
                    if (rows.isNotEmpty)
                      Align(
                        alignment: Alignment.centerRight,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: OutlinedButton.icon(
                            onPressed: () => _exportCsv(rows),
                            icon: const Icon(Icons.file_download_outlined),
                            label: const Text('Export CSV'),
                          ),
                        ),
                      ),
                    if (totals != null)
                      _TotalsCard(totals: totals),
                    if (widget.type == 'sales' && rows.isNotEmpty)
                      _SalesTrendChart(
                        rows: rows,
                        periodDays: _periodDays(data),
                      ),
                    if (rows.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(
                          child: Text('No report data.'),
                        ),
                      ),
                    ...rows.map((row) {
                      switch (widget.type) {
                        case 'shipping':
                          return _ShippingRow(row: row);
                        case 'inventory':
                          return _InventoryRow(row: row);
                        default:
                          return _SalesRow(row: row);
                      }
                    }),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SalesTrendChart extends StatelessWidget {
  const _SalesTrendChart({
    required this.rows,
    required this.periodDays,
  });

  final List<Map<String, dynamic>> rows;
  final int periodDays;

  @override
  Widget build(BuildContext context) {
    final daily = <String, Map<String, double>>{};
    for (final sale in rows) {
      if (sale['order_status'] == 'Cancelled' ||
          sale['payment_status'] == 'Refunded') {
        continue;
      }
      final date = '${sale['sale_date'] ?? ''}'.split('T').first;
      if (date.isEmpty) continue;
      final bucket = daily.putIfAbsent(
        date,
        () => {'sales': 0, 'profit': 0},
      );
      final total = sale['total_amount'];
      bucket['sales'] = bucket['sales']! +
          (total is num ? total.toDouble() : double.tryParse('$total') ?? 0);
      final profit = sale['profit'];
      if (profit is num) {
        bucket['profit'] = bucket['profit']! + profit.toDouble();
      }
    }

    final days = daily.keys.toList()..sort();
    if (days.isEmpty) return const SizedBox.shrink();
    final maximum = daily.values
        .map((value) => value['sales'] ?? 0)
        .fold<double>(0, (a, b) => a > b ? a : b);
    final totalOrderedValue = daily.values.fold<double>(
      0,
      (sum, value) => sum + (value['sales'] ?? 0),
    );
    final runRateProjection = totalOrderedValue /
        (periodDays < 1 ? 1 : periodDays) * 30;
    final totalProfit = daily.values.fold<double>(
      0,
      (sum, value) => sum + (value['profit'] ?? 0),
    );
    final hasProfit = rows.any((sale) => sale['profit'] != null);
    final scheme = Theme.of(context).colorScheme;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Sales trend',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
            const SizedBox(height: 3),
            Text(
              hasProfit
                  ? 'Daily ordered value • Profit total ${_money(totalProfit)}'
                  : 'Daily ordered value across the selected period',
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            Text(
              '30-day run-rate estimate: ${_money(runRateProjection)} · assumes the same average daily ordered value; not seasonally adjusted.',
              style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 142,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: days.map((day) {
                    final value = daily[day]!['sales'] ?? 0;
                    final height = maximum <= 0
                        ? 4.0
                        : (value / maximum * 92).clamp(4.0, 92.0).toDouble();
                    final label = day.length >= 10 ? day.substring(5) : day;
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: SizedBox(
                        width: 42,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Tooltip(
                              message: '$day • ${_money(value)}',
                              child: Container(
                                height: height,
                                decoration: BoxDecoration(
                                  color: scheme.primary,
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(7),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(label,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 9,
                                color: scheme.onSurfaceVariant,
                              )),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TotalsCard extends StatelessWidget {
  const _TotalsCard({required this.totals});

  final Map<String, dynamic> totals;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Wrap(
          spacing: 20,
          runSpacing: 8,
          children: [
            _totalItem('Subtotal', totals['subtotal']),
            _totalItem(
              'Est. shipping',
              totals['estimated_shipping'],
            ),
            _totalItem(
              'Actual shipping',
              totals['actual_shipping'],
            ),
            _totalItem('Total', totals['total']),
            if (totals.containsKey('cogs'))
              _totalItem('Cost of goods', totals['cogs']),
            if (totals.containsKey('gross_profit'))
              _totalItem('Gross profit', totals['gross_profit']),
            if (totals.containsKey('gross_margin_percent'))
              _totalItem('Gross margin', '${(totals['gross_margin_percent'] as num).toStringAsFixed(1)}%'),
            if (totals.containsKey('net_profit'))
              _totalItem('Net profit', totals['net_profit']),
          ],
        ),
      ),
    );
  }

  Widget _totalItem(String label, dynamic value) {
    final displayValue = value is String && value.endsWith('%')
        ? value
        : _money(value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12),
        ),
        Text(
          displayValue,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 16,
          ),
        ),
      ],
    );
  }
}

class _SalesRow extends StatelessWidget {
  const _SalesRow({required this.row});

  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(
          '${row['order_id'] ?? row['id'] ?? ''}'
          ' • ${row['customer_name'] ?? ''}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          '${row['payment_status'] ?? ''} • '
          '${row['order_status'] ?? ''}'
          '${row['sale_date'] != null ? ' • ${'${row['sale_date']}'.split('T').first}' : ''}',
        ),
        trailing: Text(
          _money(row['total_amount']),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
    );
  }
}

class _ShippingRow extends StatelessWidget {
  const _ShippingRow({required this.row});

  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) {
    final settled = row['shipping_payment_settled'] == true;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(
          settled ? Icons.check_circle : Icons.schedule,
          color: settled ? Colors.green : Colors.orange,
        ),
        title: Text(
          '${row['customer_name'] ?? 'Sale #${row['sale_id']}'}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          '${row['batch_name'] ?? 'No batch'} • '
          '${row['batch_status'] ?? ''}\n'
          'Est: ${_money(row['estimated_shipping_cost'])} • '
          'Actual: ${_money(row['actual_shipping_cost'])}',
        ),
        isThreeLine: true,
        trailing: Text(
          settled ? 'Settled' : 'Pending',
          style: TextStyle(
            color: settled ? Colors.green : Colors.orange,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

class _InventoryRow extends StatelessWidget {
  const _InventoryRow({required this.row});

  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) {
    final stock = row['stock'] is int
        ? row['stock'] as int
        : int.tryParse('${row['stock']}') ?? 0;
    final low = stock <= 5;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(
          '${row['name'] ?? ''}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          'SKU: ${row['sku'] ?? '—'} • '
          'Cost: ${_money(row['cost'])} • '
          'CBM: ${row['cbm'] ?? '—'}',
        ),
        trailing: Chip(
          label: Text('Stock: $stock'),
          backgroundColor:
              low ? Colors.red.shade100 : Colors.green.shade100,
          labelStyle: TextStyle(
            color: low
                ? Colors.red.shade900
                : Colors.green.shade900,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}


import 'package:flutter/material.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import 'report_formatters.dart';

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
                                    Text(reportMoney(customer['lifetime_paid']),
                                      style: TextStyle(color: scheme.primary,
                                        fontWeight: FontWeight.w900)),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text('Outstanding product balance'),
                                    Text(reportMoney(customer['outstanding']),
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
                                  trailing: Text(reportMoney(order['amount_paid']),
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


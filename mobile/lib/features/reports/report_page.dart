import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../widgets/feature_hero.dart';
import 'report_formatters.dart';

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
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: OmaFeatureHero(
              eyebrow: 'BUSINESS INTELLIGENCE',
              title: widget.title,
              subtitle: 'A focused view of your business performance.',
              icon: Icons.insights_rounded,
            ),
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
                  ? 'Daily ordered value • Profit total ${reportMoney(totalProfit)}'
                  : 'Daily ordered value across the selected period',
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            Text(
              '30-day run-rate estimate: ${reportMoney(runRateProjection)} · assumes the same average daily ordered value; not seasonally adjusted.',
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
                              message: '$day • ${reportMoney(value)}',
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
        : reportMoney(value);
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
          reportMoney(row['total_amount']),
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
          'Est: ${reportMoney(row['estimated_shipping_cost'])} • '
          'Actual: ${reportMoney(row['actual_shipping_cost'])}',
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
          'Cost: ${reportMoney(row['cost'])} • '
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


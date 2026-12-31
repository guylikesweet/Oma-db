import 'dart:convert';

import 'package:flutter/material.dart';

import 'stock_intake_page.dart' show StockIntakePage;

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/local_database.dart';
import 'barcode_scanner_page.dart';
import '../../data/sync_repository.dart';

class StockPage extends StatefulWidget {
  const StockPage({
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

  @override
  State<StockPage> createState() => _StockPageState();
}

class _StockPageState extends State<StockPage> {
  int? selected;
  late Future<List<Map<String, dynamic>>> _stockFuture;

  @override
  void initState() {
    super.initState();
    _stockFuture = _loadStock();
  }

  @override
  void didUpdateWidget(covariant StockPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshKey != widget.refreshKey) {
      _stockFuture = _loadStock();
    }
  }

  Future<List<Map<String, dynamic>>> _loadStock() async {
    final db = await widget.local.db;
    final rows = await db.query('products', orderBy: 'stock ASC, name ASC');
    return rows.map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<void> _scanAndAdjust(List<Map<String, dynamic>> products) async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const BarcodeScannerPage()),
    );
    if (!mounted || code == null || code.trim().isEmpty) return;
    final normalized = code.trim().toLowerCase();
    Map<String, dynamic>? match;
    for (final product in products) {
      final barcode = (product['barcode'] ?? '').toString().trim().toLowerCase();
      final sku = (product['sku'] ?? '').toString().trim().toLowerCase();
      List<String> retired = [];
      try {
        final decoded = jsonDecode((product['retired_skus_json'] ?? '[]').toString());
        if (decoded is List) retired = decoded.map((value) => value.toString().trim().toLowerCase()).toList();
      } catch (_) {}
      if (normalized == barcode || normalized == sku || retired.contains(normalized)) {
        match = product;
        break;
      }
    }
    if (match == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No product matches scanned code "$code".')),
      );
      return;
    }
    await _adjust(context, match);
  }

  void _refreshStock() {
    if (!mounted) return;
    setState(() => _stockFuture = _loadStock());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Stock'),
        actions: [
          IconButton(
            tooltip: 'Stock intake',
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => StockIntakePage(api: widget.api),
            )),
            icon: const Icon(Icons.add_shopping_cart_rounded),
          ),
          IconButton(
            tooltip: 'Stock history',
            onPressed: () => _history(context),
            icon: const Icon(Icons.history_rounded),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _stockFuture,
        builder: (_, s) {
          if (s.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.cloud_off_rounded,
                      size: 38,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Stock levels could not be loaded',
                      style: TextStyle(fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      userFacingError(s.error!),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _refreshStock,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            );
          }
          if (!s.hasData) return const Center(child: BrandLoader());
          final rows = s.data!;
          final totalUnits = rows.fold<int>(0, (sum, p) =>
            sum + (int.tryParse('${p['stock'] ?? 0}') ?? 0));
          final lowCount = rows.where((p) =>
            (int.tryParse('${p['stock'] ?? 0}') ?? 0) <= 5).length;
          return RefreshIndicator(
            onRefresh: () async {
              await widget.repo.syncOnce().catchError((_) => SyncResult(
                completed: 0, downloaded: 0, cursor: 0));
              if (mounted) setState(() {});
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(18, 17, 18, 18),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF202D28), Color(0xFF354A40)],
                    ),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('LIVE INVENTORY',
                              style: TextStyle(color: Color(0xFFB9D8C9), fontSize: 9,
                                fontWeight: FontWeight.w900, letterSpacing: 1.25)),
                            const SizedBox(height: 7),
                            const Text('Inventory health',
                              style: TextStyle(color: Colors.white, fontSize: 22,
                                fontWeight: FontWeight.w900, letterSpacing: -.65)),
                            const SizedBox(height: 4),
                            Text('Know what is ready, moving or running low.',
                              style: TextStyle(color: Colors.white.withValues(alpha: .75),
                                fontSize: 11)),
                          ],
                        ),
                      ),
                      const Icon(Icons.stacked_bar_chart_rounded,
                        color: Color(0xFFFF9A70), size: 42),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Row(children: [
                  Expanded(child: _StockSummaryCard(
                    label: 'Products', value: '${rows.length}',
                    icon: Icons.inventory_2_rounded, color: scheme.primary)),
                  const SizedBox(width: 10),
                  Expanded(child: _StockSummaryCard(
                    label: 'Total units', value: '$totalUnits',
                    icon: Icons.warehouse_rounded, color: const Color(0xFF16865D))),
                  const SizedBox(width: 10),
                  Expanded(child: _StockSummaryCard(
                    label: 'Low stock', value: '$lowCount',
                    icon: Icons.warning_amber_rounded, color: scheme.error)),
                ]),
                const SizedBox(height: 22),
                Row(children: [
                  Expanded(child: Text('Stock levels',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w900))),
                  Text('${rows.length} items',
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11)),
                  IconButton(
                    tooltip: 'Scan product to adjust stock',
                    onPressed: () => _scanAndAdjust(rows),
                    icon: const Icon(Icons.document_scanner_outlined),
                  ),
                ]),
                const SizedBox(height: 10),
                if (rows.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(child: Text('No inventory items yet.')),
                  )
                else
                  ...rows.map((p) {
                    final quantity = int.tryParse('${p['stock'] ?? 0}') ?? 0;
                    final low = quantity <= 5;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 9),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                        child: Row(children: [
                          Container(
                            width: 42, height: 42,
                            decoration: BoxDecoration(
                              color: (low ? scheme.error : scheme.primary).withValues(alpha: .10),
                              borderRadius: BorderRadius.circular(13)),
                            child: Icon(Icons.inventory_2_outlined,
                              color: low ? scheme.error : scheme.primary),
                          ),
                          const SizedBox(width: 11),
                          Expanded(child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${p['name']}',
                                maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w800)),
                              const SizedBox(height: 3),
                              Text('SKU: ${p['sku'] ?? '—'}  •  Barcode: ${p['barcode'] ?? '—'}',
                                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                            ],
                          )),
                          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                            Text('$quantity',
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900,
                                color: low ? scheme.error : scheme.onSurface)),
                            Text(low ? 'LOW STOCK' : 'IN STOCK',
                              style: TextStyle(fontSize: 9, letterSpacing: .5,
                                fontWeight: FontWeight.w900,
                                color: low ? scheme.error : const Color(0xFF16865D))),
                          ]),
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: 'Adjust stock',
                            onPressed: () => _adjust(context, p),
                            icon: const Icon(Icons.tune_rounded),
                          ),
                        ]),
                      ),
                    );
                  }),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _adjust(
    BuildContext context,
    Map<String, dynamic> p,
  ) async {
    final q = TextEditingController();
    final reason = TextEditingController(
      text: 'Mobile stock adjustment',
    );

    final result = await showDialog<List<String>>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Adjust ${p['name']}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Current stock: ${p['stock']}',
            ),
            const SizedBox(height: 14),
            TextField(
              controller: q,
              keyboardType:
                  const TextInputType.numberWithOptions(
                signed: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Change quantity',
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: reason,
              decoration: const InputDecoration(
                labelText: 'Reason',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(c, [q.text, reason.text]),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (result == null) return;

    final change = int.tryParse(result[0]);

    if (change == null || change == 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Enter a non-zero whole number.',
            ),
          ),
        );
      }

      return;
    }

    try {
      await widget.repo.saveStockAdjustment(
        productId: p['id'] as int,
        changeQty: change,
        reason: result[1],
      );

      if (mounted) {
        setState(() {});

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Stock updated locally and queued.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(userFacingError(e)),
          ),
        );
      }
    }
  }

  Future<void> _history(BuildContext context) async {
    final logs =
        await widget.api.stockLog().catchError((_) => []);

    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => SizedBox(
        height: MediaQuery.sizeOf(context).height * .8,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Stock history',
              style: Theme.of(context)
                  .textTheme
                  .headlineSmall,
            ),
            ...logs.map(
              (x) => ListTile(
                title: Text(
                  '${x['change_qty'] > 0 ? '+' : ''}'
                  '${x['change_qty']}',
                ),
                subtitle: Text(
                  '${x['reason'] ?? ''} • '
                  '${x['created_at'] ?? ''}',
                ),
                trailing: Text(
                  'Product #${x['product_id']}',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}



class _StockSummaryCard extends StatelessWidget {
  const _StockSummaryCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 19),
          const SizedBox(height: 8),
          Text(value, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: color)),
          const SizedBox(height: 2),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      ),
    ),
  );
}

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/app_session.dart';
import '../../data/local_database.dart';
import '../../data/sync_repository.dart';
import '../../invoice_actions.dart';
import '../../journey_widgets.dart';
import '../../new_sale_page.dart';
import 'sale_detail_page.dart';
import 'sales_components.dart';

String _money(dynamic x) {
  final n = double.tryParse('$x') ?? 0;

  return n
      .toStringAsFixed(2)
      .replaceAllMapped(
        RegExp(r'(?<=\d)(?=(\d{3})+(?!\d))'),
        (_) => ',',
      );
}

class SalesPage extends StatefulWidget {
  const SalesPage({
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
  State<SalesPage> createState() => _SalesPageState();
}

class _SalesPageState extends State<SalesPage> {
  final search = TextEditingController();
  String q = '';
  String status = 'All';
  String payment = 'All';
  String saleKind = 'All'; // All, Preorder, Stocked
  DateTimeRange? range;

  // Cache the server snapshot so search/filter edits never trigger repeated
  // requests. On mobile the snapshot is also written into SQLite, repairing
  // a stale or empty local sales table without discarding offline-only sales.
  List<Map<String, dynamic>>? _serverRowsCache;
  late Future<List<Map<String, dynamic>>> _salesFuture;

  @override
  void initState() {
    super.initState();
    _salesFuture = _load();
    if (!kIsWeb) {
      // Opening this tab is also a good moment to pull anything that
      // happened server-side since the last sync (a deletion via "clear
      // test data", a status change from another device, etc.) — rather
      // than waiting for a connectivity-change event or a manual pull-to-
      // refresh that the person may not think to do.
      widget.repo.syncOnce().then((_) {
        if (!mounted) return;
        _serverRowsCache = null;
        setState(() => _salesFuture = _load());
      }).catchError((_) {});
    }
  }

  bool get _filtered =>
      saleKind != 'All' ||
      status != 'All' ||
      payment != 'All' ||
      range != null ||
      q.isNotEmpty;

  String _d(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1),
      initialDateRange: range,
    );
    if (picked != null) setState(() => range = picked);
  }

  @override
  void didUpdateWidget(covariant SalesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshKey != widget.refreshKey) {
      _serverRowsCache = null;
      _salesFuture = _load();
    }
  }

  Future<void> _refreshSales() async {
    _serverRowsCache = null;
    if (!mounted) return;
    setState(() => _salesFuture = _load());
    try {
      await _salesFuture;
    } catch (_) {
      // The FutureBuilder renders the actionable error state.
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Sales'),
          actions: [
            IconButton(
              tooltip: 'New stock sale (OMBSTK-)',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => NewSalePage(
                    stocked: true,
                  ),
                ),
              ).then((_) => _refreshSales()),
              icon: const Icon(Icons.inventory_2_outlined),
            ),
            IconButton(
              tooltip: 'New preorder sale',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => NewSalePage(
                  ),
                ),
              ).then((_) => _refreshSales()),
              icon: const Icon(Icons.add_shopping_cart),
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 7),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(18, 17, 18, 18),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF163E2C).withValues(alpha: .055),
                        blurRadius: 20,
                        offset: const Offset(0, 7),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('TRADE PERFORMANCE',
                              style: TextStyle(color: Theme.of(context).colorScheme.primary,
                                fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
                            const SizedBox(height: 7),
                            Text('Orders & sales',
                              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w900, letterSpacing: -.7)),
                            const SizedBox(height: 4),
                            Text('Find orders, review payments and track fulfilment.',
                              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant,
                                fontSize: 11)),
                          ],
                        ),
                      ),
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          color: brandOrange.withValues(alpha: .10),
                          borderRadius: BorderRadius.circular(17),
                        ),
                        child: const Icon(Icons.query_stats_rounded, color: brandOrange, size: 26),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 13),
                Row(children: [
                  Expanded(child: TextField(
                    controller: search,
                    onChanged: (v) => setState(() => q = v.trim()),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: 'Order, customer, phone or state',
                      filled: true,
                      fillColor: Theme.of(context).colorScheme.surfaceContainerLowest,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(15),
                        borderSide: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15),
                        borderSide: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
                    ),
                  )),
                  const SizedBox(width: 9),
                  Container(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerLowest,
                      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                      borderRadius: BorderRadius.circular(14)),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        borderRadius: BorderRadius.circular(14),
                        value: status,
                        items: const ['All','New','Packed','Shipped','Delivered','Cancelled']
                          .map((x) => DropdownMenuItem(value: x, child: Text(x))).toList(),
                        onChanged: (v) => setState(() => status = v ?? 'All'),
                      ),
                    ),
                  ),
                ]),
                const SizedBox(height: 9),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    SalesFilterDropdown<String>(
                      label: 'Type', value: saleKind,
                      values: const ['All','Preorder','Stocked'],
                      onChanged: (v) => setState(() => saleKind = v)),
                    const SizedBox(width: 8),
                    SalesFilterDropdown<String>(
                      label: 'Payment', value: payment,
                      values: const ['All','Paid','Pending','Refunded'],
                      onChanged: (v) => setState(() => payment = v)),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                      onPressed: _pickRange,
                      icon: const Icon(Icons.calendar_month_rounded, size: 17),
                      label: Text(range == null ? 'Any date' :
                        '${_d(range!.start)} – ${_d(range!.end)}'),
                    ),
                    if (_filtered) ...[
                      const SizedBox(width: 5),
                      TextButton.icon(
                        onPressed: () => setState(() {
                          search.clear(); q = ''; status = 'All';
                          payment = 'All'; saleKind = 'All'; range = null;
                        }),
                        icon: const Icon(Icons.close_rounded, size: 16),
                        label: const Text('Clear'),
                      ),
                    ],
                  ]),
                ),
              ]),
            ),
            Expanded(
              child:
                  FutureBuilder<List<Map<String, dynamic>>>(
                future: _salesFuture,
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
                              'Sales could not be loaded',
                              style: TextStyle(fontWeight: FontWeight.w900),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              userFacingError(s.error!),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: _refreshSales,
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('Try again'),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  if (!s.hasData) {
                    return const Center(child: BrandLoader());
                  }

                  final rows = s.data!;

                  if (rows.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(22),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.receipt_long_outlined,
                              size: 38,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'No sales found',
                              style: TextStyle(fontWeight: FontWeight.w900),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              'Create a preorder or stock sale to start building your sales history.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  return RefreshIndicator(
                    onRefresh: () async {
                      // Force the next _load() to hit the network again on
                      // web (see _webRowsCache) instead of reusing the
                      // cached fetch — that's the whole point of a manual
                      // refresh.
                      await widget.repo
                          .syncOnce()
                          .catchError(
                            (_) => SyncResult(
                              completed: 0,
                              downloaded: 0,
                              cursor: 0,
                            ),
                          );

                      await _refreshSales();
                    },
                    child: ListView.separated(
                      itemCount: rows.length,
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final x = rows[i];

                        final localOnly = x['local_only'] == 1;
                        final paymentLabel = '${x['payment_status'] ?? 'Pending'}';
                        final statusLabel = '${x['order_status'] ?? 'New'}';
                        final paid = paymentLabel.toLowerCase() == 'paid';
                        return Card(
                          margin: const EdgeInsets.fromLTRB(14, 5, 14, 7),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => SaleDetailPage(
                                  api: widget.api,
                                  local: widget.local,
                                  repo: widget.repo,
                                  saleId: x['id'] as int,
                                ),
                              ),
                            ).then((_) => _refreshSales()),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Row(
                                children: [
                                  Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      color: Theme.of(context).colorScheme.primaryContainer,
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Icon(
                                      localOnly ? Icons.cloud_upload_outlined : Icons.receipt_long_rounded,
                                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${x['order_id'] ?? 'Offline sale'}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          '${x['customer_name'] ?? 'Customer'}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                                            fontSize: 12,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Wrap(spacing: 6, runSpacing: 5, children: [
                                          SaleStatusPill(label: statusLabel),
                                          SaleStatusPill(label: paymentLabel, positive: paid),
                                          if (localOnly) const SaleStatusPill(label: 'Waiting to sync'),
                                        ]),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text('₦${_money(x['total_amount'])}',
                                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
                                      const SizedBox(height: 5),
                                      Icon(Icons.chevron_right_rounded,
                                        color: Theme.of(context).colorScheme.onSurfaceVariant, size: 19),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      );

  Future<List<Map<String, dynamic>>> _load() async {
    List<Map<String, dynamic>> rows;

    {
      // Fetch the live server history on every platform. Cache the response
      // for this page lifetime so filtering does not trigger another request.
      if (_serverRowsCache == null) {
        try {
          final remote = await widget.api.sales();
          final fetched = remote
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList();
          fetched.sort(
            (a, b) => (b['id'] as int? ?? 0).compareTo(a['id'] as int? ?? 0),
          );
          _serverRowsCache = fetched;

          // The server is authoritative for completed sales. Hydrate every
          // returned sale into SQLite so the detail screen and offline
          // history work even if the previous sync cursor/local cache was
          // stale or the app's local database had been recreated.
          if (!kIsWeb) {
            for (final sale in fetched) {
              await widget.local.upsertSaleFromResponse(sale);
            }
          }
        } catch (_) {
          // If the network is unavailable, the local history remains usable.
        }
      }

      if (_serverRowsCache != null) {
        rows = List<Map<String, dynamic>>.from(_serverRowsCache!);
        if (!kIsWeb) {
          // Keep unsynced offline sales visible, but prefer the complete
          // server history for every sale that has reached the backend.
          final db = await widget.local.db;
          final offline = await db.query(
            'sales',
            where: 'local_only = 1',
            orderBy: 'id DESC',
          );
          rows.addAll(offline);
        }
        rows.sort((a, b) {
          final ai = int.tryParse('${a['id']}') ?? 0;
          final bi = int.tryParse('${b['id']}') ?? 0;
          return bi.compareTo(ai);
        });
      } else {
        final db = await widget.local.db;
        rows = await db.query('sales', orderBy: 'id DESC');
      }
    }

    if (status != 'All') {
      rows = rows
          .where(
            (x) => x['order_status'] == status,
          )
          .toList();
    }

    if (payment != 'All') {
      rows = rows
          .where((x) => x['payment_status'] == payment)
          .toList();
    }

    if (saleKind != 'All') {
      final wantStocked = saleKind == 'Stocked';
      rows = rows
          .where((x) => isStockSale(x) == wantStocked)
          .toList();
    }

    if (range != null) {
      final start = DateTime(
        range!.start.year,
        range!.start.month,
        range!.start.day,
      );
      final end = DateTime(
        range!.end.year,
        range!.end.month,
        range!.end.day,
        23,
        59,
        59,
      );
      rows = rows.where((x) {
        final d = DateTime.tryParse('${x['sale_date'] ?? ''}');
        // A sale saved offline has no sale_date until it syncs — keep it
        // visible rather than silently hiding a sale you just made.
        if (d == null) return true;
        return !d.isBefore(start) && !d.isAfter(end);
      }).toList();
    }

    if (q.isNotEmpty) {
      final l = q.toLowerCase();

      rows = rows
          .where(
            (x) =>
                '${x['order_id'] ?? ''}'
                    .toLowerCase()
                    .contains(l) ||
                '${x['customer_name'] ?? ''}'
                    .toLowerCase()
                    .contains(l) ||
                '${x['customer_phone'] ?? ''}'
                    .toLowerCase()
                    .contains(l) ||
                '${x['customer_state'] ?? ''}'
                    .toLowerCase()
                    .contains(l),
          )
          .toList();
    }

    return rows;
  }
}


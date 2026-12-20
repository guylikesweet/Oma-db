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
                    _SalesFilterDropdown<String>(
                      label: 'Type', value: saleKind,
                      values: const ['All','Preorder','Stocked'],
                      onChanged: (v) => setState(() => saleKind = v)),
                    const SizedBox(width: 8),
                    _SalesFilterDropdown<String>(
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
                                          _SaleStatusPill(label: statusLabel),
                                          _SaleStatusPill(label: paymentLabel, positive: paid),
                                          if (localOnly) const _SaleStatusPill(label: 'Waiting to sync'),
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

class SaleDetailPage extends StatefulWidget {
  const SaleDetailPage({
    super.key,
    required this.api,
    required this.local,
    required this.repo,
    required this.saleId,
  });

  final ApiClient api;
  final LocalDatabase local;
  final SyncRepository repo;
  final int saleId;

  @override
  State<SaleDetailPage> createState() => _SaleDetailPageState();
}

class _SaleDetailPageState extends State<SaleDetailPage> {
  Map<String, dynamic>? sale;
  List<Map<String, dynamic>> items = [];
  List<Map<String, dynamic>> paymentRows = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final db = await widget.local.db;
      var rows = await db.query(
        'sales',
        where: 'id=?',
        whereArgs: [widget.saleId],
        limit: 1,
      );
      if (rows.isEmpty) {
        // A sale may be present in the live server history before the local
        // cache has been hydrated (for example after an app reinstall).
        try {
          final remote = await widget.api.saleDetail(widget.saleId);
          if (remote['id'] != null) {
            await widget.local.upsertSaleFromResponse(
              Map<String, dynamic>.from(remote),
            );
            rows = await db.query(
              'sales',
              where: 'id=?',
              whereArgs: [widget.saleId],
              limit: 1,
            );
          }
        } catch (_) {
          // Continue to the normal unavailable state when offline.
        }
      }
      if (rows.isEmpty) {
        if (mounted) setState(() => loading = false);
        return;
      }

      var its = await db.query(
        'sale_items',
        where: 'sale_id=?',
        whereArgs: [widget.saleId],
      );

      // Older web/local databases can contain the sale header without its
      // line items. If that happens, hydrate this sale from the server once
      // and cache the complete response locally. This keeps the detail page
      // useful without forcing a full database reset.
      if (its.isEmpty) {
        try {
          final remote = await widget.api.saleDetail(widget.saleId);
          if (remote['id'] != null) {
            await widget.local.upsertSaleFromResponse(
              Map<String, dynamic>.from(remote),
            );
            its = await db.query(
              'sale_items',
              where: 'sale_id=?',
              whereArgs: [widget.saleId],
            );
          }
        } catch (_) {
          // Stay local-first when offline. The empty state below is only
          // shown if the cached sale genuinely has no recoverable items.
        }
      }

      var remotePayments = <Map<String, dynamic>>[];
      try {
        final paymentData = await widget.api.salePayments(widget.saleId);
        remotePayments = (paymentData['payments'] as List? ?? const [])
            .whereType<Map>()
            .map((p) => Map<String, dynamic>.from(p))
            .toList();
      } catch (_) {
        // Payment references remain available when the device reconnects.
      }

      if (mounted) {
        setState(() {
          sale = rows.first;
          items = its;
          paymentRows = remotePayments;
          loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> shareInvoice() => showInvoiceDialog(
        context,
        widget.api,
        widget.saleId,
        label: '${sale?['order_id'] ?? widget.saleId}',
      );

  Future<void> printInvoice() => showInvoiceDialog(
        context,
        widget.api,
        widget.saleId,
        label: '${sale?['order_id'] ?? widget.saleId}',
      );

  Future<void> status(String value) async {
    try {
      await widget.repo.queueSaleStatus(widget.saleId, value);
      await widget.repo.syncOnce();
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Status updated: $value')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> _voidPayment(Map<String, dynamic> payment) async {
    if (!AppSession.isAdmin) return;
    final paymentId = int.tryParse('${payment['id'] ?? ''}');
    if (paymentId == null) return;
    final reasonController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Correct a payment record?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This preserves the original record for audit but excludes it from the amount paid. Only use this when the payment was recorded in error and the bank transaction was not actually received.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Reason for correction',
                hintText: 'Explain why this payment is a duplicate or incorrect record',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              dialogContext,
              reasonController.text.trim().length >= 10,
            ),
            child: const Text('Void record'),
          ),
        ],
      ),
    );
    final reason = reasonController.text.trim();
    reasonController.dispose();
    if (confirmed != true || reason.length < 10) {
      if (confirmed == true && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter a reason of at least 10 characters.')),
        );
      }
      return;
    }
    try {
      await widget.api.voidSalePayment(widget.saleId, paymentId, reason: reason);
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Payment record corrected. The original remains in the audit history.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> payment(String value) async {
    try {
      if (kIsWeb) {
        await widget.api.updateSaleStatus(
          widget.saleId,
          {'payment_status': value},
        );
      } else {
        await widget.repo.queuePaymentStatus(widget.saleId, value);
        await widget.repo.syncOnce();
      }
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Payment marked: $value')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Color _statusColor(BuildContext context, String value) {
    final lower = value.toLowerCase();
    if (lower == 'paid' || lower == 'delivered') return Colors.green;
    if (lower == 'cancelled' || lower == 'refunded') return Colors.red;
    if (lower == 'shipped' || lower == 'packed') return Colors.orange;
    return Theme.of(context).colorScheme.primary;
  }

  Future<void> _copySaleValue(String label, String value) async {
    final text = value.trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$label copied'),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  String _allSaleDetails(Map<String, dynamic> s) {
    final values = <String, String>{
      'Order ID': '${s['order_id'] ?? widget.saleId}',
      'Date': '${s['sale_date'] ?? ''}',
      'Customer': '${s['customer_name'] ?? ''}',
      'Phone': '${s['customer_phone'] ?? ''}',
      'Address': [
        '${s['customer_address'] ?? ''}',
        '${s['customer_city'] ?? ''}',
        '${s['customer_state'] ?? ''}',
      ].where((v) => v.trim().isNotEmpty).join(', '),
      'Order status': '${s['order_status'] ?? ''}',
      'Payment status': '${s['payment_status'] ?? ''}',
      'Order total': '₦${_money(s['total_amount'] ?? s['subtotal_amount'])}',
      'Estimated shipping': s['estimated_shipping_cost'] == null
          ? ''
          : '₦${_money(s['estimated_shipping_cost'])}',
      'Tracking number': '${s['tracking_number'] ?? ''}',
      'Notes': '${s['notes'] ?? ''}',
    };
    for (var index = 0; index < paymentRows.length; index++) {
      final payment = paymentRows[index];
      final prefix = 'Payment ${index + 1}';
      values['$prefix amount'] = '₦${_money(payment['amount'])}';
      values['$prefix transaction reference'] = '${payment['transaction_reference'] ?? ''}';
      values['$prefix session ID'] = '${payment['session_id'] ?? ''}';
      values['$prefix verified at'] = '${payment['verified_at'] ?? ''}';
      if (payment['voided_at'] != null) {
        values['$prefix correction'] = 'VOIDED: ${payment['void_reason'] ?? ''}';
      }
    }
    return values.entries
        .where((e) => e.value.trim().isNotEmpty)
        .map((e) => '${e.key}: ${e.value}')
        .join('\n');
  }

  Widget _copyButton(String label, String value) {
    if (value.trim().isEmpty) return const SizedBox.shrink();
    return IconButton(
      tooltip: 'Copy $label',
      visualDensity: VisualDensity.compact,
      iconSize: 18,
      onPressed: () => _copySaleValue(label, value),
      icon: const Icon(Icons.copy_rounded),
    );
  }

  Widget _pill(BuildContext context, String value, {IconData? icon}) {
    final color = _statusColor(context, value);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: color.withValues(alpha: .22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 5),
          ],
          Text(
            value,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title, {String? action}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
            ),
          ),
          if (action != null)
            Text(
              action,
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }

  Widget _customerCard(BuildContext context, Map<String, dynamic> s) {
    final name = '${s['customer_name'] ?? 'Customer'}';
    final phone = '${s['customer_phone'] ?? ''}'.trim();
    final address = '${s['customer_address'] ?? ''}'.trim();
    final state = '${s['customer_state'] ?? ''}'.trim();
    final city = '${s['customer_city'] ?? ''}'.trim();

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 24,
                  child: Text(
                    name.isEmpty ? '?' : name.substring(0, 1).toUpperCase(),
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                      ),
                      if (phone.isNotEmpty)
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                phone,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                            _copyButton('phone number', phone),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (address.isNotEmpty || city.isNotEmpty || state.isNotEmpty) ...[
              const Divider(height: 24),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.location_on_outlined, size: 19),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      [address, city, state]
                          .where((x) => x.isNotEmpty)
                          .join(', '),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                  _copyButton(
                    'delivery address',
                    [address, city, state].where((x) => x.isNotEmpty).join(', '),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                _pill(
                  context,
                  '${s['order_status'] ?? 'New'}',
                  icon: Icons.local_shipping_outlined,
                ),
                _pill(
                  context,
                  '${s['payment_status'] ?? 'Pending'}',
                  icon: Icons.payments_outlined,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _itemCard(BuildContext context, Map<String, dynamic> item) {
    final qty = int.tryParse('${item['qty'] ?? 0}') ?? 0;
    final price = double.tryParse('${item['unit_price'] ?? 0}') ?? 0;
    final total = qty * price;
    final variant = '${item['variant_note'] ?? ''}'.trim();

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: .45),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
              color: Theme.of(context).colorScheme.primary.withValues(alpha: .09),
            ),
            child: Icon(
              Icons.inventory_2_outlined,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${item['product_name'] ?? 'Product #${item['product_id']}'}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Text(
                  'Qty $qty × ₦${_money(price)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (variant.isNotEmpty)
                  Text(
                    variant,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontStyle: FontStyle.italic,
                        ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '₦${_money(total)}',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }

  Widget _paymentHistoryCard(BuildContext context) {
    if (paymentRows.isEmpty) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionTitle(context, 'Payment history', action: '${paymentRows.length} record${paymentRows.length == 1 ? '' : 's'}'),
            for (var index = 0; index < paymentRows.length; index++) ...[
              if (index > 0) const Divider(height: 18),
              Builder(builder: (context) {
                final payment = paymentRows[index];
                final reference = '${payment['transaction_reference'] ?? ''}';
                final session = '${payment['session_id'] ?? ''}';
                final voided = payment['voided_at'] != null;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '₦${_money(payment['amount'])}',
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              color: voided ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ),
                        if (voided)
                          const Chip(
                            label: Text('VOIDED'),
                            visualDensity: VisualDensity.compact,
                          )
                        else
                          const Chip(
                            label: Text('VERIFIED'),
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                    if (reference.isNotEmpty)
                      Row(
                        children: [
                          Expanded(child: Text('Reference: $reference', softWrap: true)),
                          _copyButton('transaction reference', reference),
                        ],
                      ),
                    if (session.isNotEmpty)
                      Row(
                        children: [
                          Expanded(child: Text('Session ID: $session', softWrap: true)),
                          _copyButton('session ID', session),
                        ],
                      ),
                    if (payment['verified_at'] != null)
                      Text('Verified: ${payment['verified_at']}', style: Theme.of(context).textTheme.bodySmall),
                    if (voided && '${payment['void_reason'] ?? ''}'.isNotEmpty)
                      Text('Correction: ${payment['void_reason']}', style: Theme.of(context).textTheme.bodySmall),
                    if (AppSession.isAdmin && !voided)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () => _voidPayment(payment),
                          icon: const Icon(Icons.undo_rounded, size: 16),
                          label: const Text('Correct record'),
                          style: TextButton.styleFrom(
                            foregroundColor: Theme.of(context).colorScheme.error,
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                      ),
                  ],
                );
              }),
            ],
          ],
        ),
      ),
    );
  }

  Widget _totalCard(BuildContext context, Map<String, dynamic> s) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Order total',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Text(
                  '₦${_money(s['total_amount'])}',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                ),
              ],
            ),
            if (s['estimated_shipping_cost'] != null) ...[
              const SizedBox(height: 7),
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  'Est. shipping: ₦${_money(s['estimated_shipping_cost'])}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _actionSection(BuildContext context, Map<String, dynamic> s) {
    final currentOrder = '${s['order_status'] ?? 'New'}';
    final currentPayment = '${s['payment_status'] ?? 'Pending'}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, 'Order actions'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final x in const ['Packed', 'Shipped', 'Delivered', 'Cancelled'])
              OutlinedButton(
                onPressed: currentOrder == 'Cancelled' || currentOrder == x
                    ? null
                    : () => status(x),
                child: Text(x),
              ),
          ],
        ),
        const SizedBox(height: 14),
        _sectionTitle(context, 'Payment'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final x in const ['Paid', 'Pending', 'Refunded'])
              OutlinedButton.icon(
                onPressed: currentPayment == x ? null : () => payment(x),
                icon: Icon(
                  x == 'Paid'
                      ? Icons.check_circle_outline
                      : x == 'Refunded'
                          ? Icons.undo_outlined
                          : Icons.schedule_outlined,
                  size: 17,
                ),
                label: Text(x),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Scaffold(
        body: Center(child: BrandLoader()),
      );
    }

    if (sale == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Sale')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.receipt_long_outlined, size: 48),
              const SizedBox(height: 12),
              const Text('Sale not found on this device.'),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: load,
                child: const Text('Try Again'),
              ),
            ],
          ),
        ),
      );
    }

    final s = sale!;
    final orderId = '${s['order_id'] ?? 'Sale #${widget.saleId}'}';
    final saleDate = '${s['sale_date'] ?? ''}'.split('T').first;

    return Scaffold(
      appBar: AppBar(
        title: Text(orderId),
        actions: [
          IconButton(
            tooltip: 'Print receipt',
            onPressed: printInvoice,
            icon: const Icon(Icons.print_rounded),
          ),
          IconButton(
            tooltip: 'Share receipt',
            onPressed: shareInvoice,
            icon: const Icon(Icons.share_rounded),
          ),
          PopupMenuButton<String>(
            tooltip: 'More sale actions',
            onSelected: (action) {
              if (action == 'copy_details') {
                _copySaleValue('sale details', _allSaleDetails(s));
              } else if (action == 'copy_order') {
                _copySaleValue('order ID', orderId);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'copy_details',
                child: ListTile(
                  dense: true,
                  leading: Icon(Icons.copy_all_rounded),
                  title: Text('Copy all sale details'),
                ),
              ),
              PopupMenuItem(
                value: 'copy_order',
                child: ListTile(
                  dense: true,
                  leading: Icon(Icons.copy_rounded),
                  title: Text('Copy order ID'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
          children: [
            Card(
              clipBehavior: Clip.antiAlias,
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF062F24), Color(0xFF087653), Color(0xFF0B5941)],
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(19, 19, 17, 19),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'ORDER SUMMARY  /  OMA',
                            style: TextStyle(
                              color: Color(0xFFBCE8D5),
                              fontSize: 9,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.25,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            orderId,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 23,
                              height: 1.1,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -.65,
                            ),
                          ),
                          if (saleDate.isNotEmpty) ...[
                            const SizedBox(height: 5),
                            Text(
                              saleDate,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFC4300).withValues(alpha: .18),
                        borderRadius: BorderRadius.circular(17),
                        border: Border.all(color: const Color(0xFFFC4300).withValues(alpha: .3)),
                      ),
                      child: const Icon(
                        Icons.receipt_long_rounded,
                        size: 27,
                        color: Color(0xFFFFA17B),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            _customerCard(context, s),
            const SizedBox(height: 12),
            JourneyCard(
              api: widget.api,
              saleId: widget.saleId,
            ),
            const SizedBox(height: 16),
            _sectionTitle(context, 'Items', action: '${items.length} line${items.length == 1 ? '' : 's'}'),
            if (items.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(
                    'No items found for this sale.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              )
            else
              ...items.map((item) => _itemCard(context, item)),
            const SizedBox(height: 8),
            _totalCard(context, s),
            if (paymentRows.isNotEmpty) ...[
              const SizedBox(height: 12),
              _paymentHistoryCard(context),
            ],
            if ('${s['notes'] ?? ''}'.trim().isNotEmpty) ...[
              const SizedBox(height: 16),
              _sectionTitle(context, 'Order note'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(15),
                  child: Text('${s['notes']}'),
                ),
              ),
            ],
            const SizedBox(height: 18),
            _actionSection(context, s),
          ],
        ),
      ),
    );
  }
}

class _SaleStatusPill extends StatelessWidget {
  const _SaleStatusPill({required this.label, this.positive = false});
  final String label;
  final bool positive;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = positive ? const Color(0xFF16865D) : scheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(label, style: TextStyle(
        color: color, fontSize: 10, fontWeight: FontWeight.w800)),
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
  Widget build(BuildContext context) => Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: color, size: 19),
        const SizedBox(height: 10),
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
        const SizedBox(height: 2),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 10,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w600)),
      ]),
    );
}


class _SalesFilterDropdown<T> extends StatelessWidget {
  const _SalesFilterDropdown({
    required this.label,
    required this.value,
    required this.values,
    required this.onChanged,
  });
  final String label;
  final T value;
  final List<T> values;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(12)),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          borderRadius: BorderRadius.circular(12),
          items: values.map((v) => DropdownMenuItem<T>(
            value: v, child: Text('${v.toString()}'))).toList(),
          onChanged: (v) { if (v != null) onChanged(v); },
        ),
      ),
    );
  }
}


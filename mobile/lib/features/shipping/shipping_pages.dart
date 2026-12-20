import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../brand_loader.dart';
import '../../core/biometric_guard.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/sale_kind.dart';
import '../../data/sync_repository.dart';
import '../../features/sales/arrival_notice.dart';
import '../../journey_widgets.dart';

String _money(dynamic value) {
  if (value == null) return '₦0.00';
  final number = value is num ? value : num.tryParse('$value') ?? 0;
  return '₦${number.toStringAsFixed(2)}';
}

class FulfilmentCentrePage extends StatefulWidget {
  const FulfilmentCentrePage({
    super.key, required this.api, required this.repo, this.isAdmin = false,
  });
  final ApiClient api;
  final SyncRepository repo;
  final bool isAdmin;
  @override
  State<FulfilmentCentrePage> createState() => _FulfilmentCentrePageState();
}

class _FulfilmentCentrePageState extends State<FulfilmentCentrePage> {
  List<dynamic> batches = [];
  List<dynamic> sales = [];
  List<dynamic> deliveries = [];
  List<dynamic> readySales = [];
  bool busy = true;
  String? error;
  String query = '';
  String filter = 'All';
  String statusFilter = 'Any status';

  @override
  void initState() { super.initState(); load(); }

  Future<void> load() async {
    if (mounted) setState(() { busy = true; error = null; });
    try {
      final results = await Future.wait([
        widget.api.batches(), widget.api.sales(),
        widget.api.deliveries(), widget.api.readyDeliveries(),
      ]);
      batches = List<dynamic>.from(results[0]);
      sales = List<dynamic>.from(results[1]);
      deliveries = List<dynamic>.from(results[2]);
      readySales = List<dynamic>.from(results[3]);
      await widget.repo.local.cacheFulfilmentSnapshots(batches: batches, deliveries: deliveries);
      await widget.repo.local.cacheSalesSnapshot(sales);
    } catch (e) {
      batches = await widget.repo.local.cachedBatches();
      deliveries = await widget.repo.local.cachedDeliveries();
      sales = await widget.repo.local.cachedSales();
      readySales = sales.where((sale) =>
        (sale['shipping_payment_settled'] == true || sale['sale_type'] == 'stock') &&
        sale['delivery_id'] == null && sale['order_status'] != 'Cancelled'
      ).toList();
      error = batches.isNotEmpty || sales.isNotEmpty || deliveries.isNotEmpty
          ? 'Offline view — showing the last saved fulfilment snapshot.'
          : userFacingError(e);
    }
    if (mounted) setState(() => busy = false);
  }

  void open(Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  bool matches(dynamic row, List<String> fields) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return fields.any((field) => (row[field]?.toString() ?? '').toLowerCase().contains(q));
  }

  bool matchesStatus(dynamic row, String kind) {
    switch (statusFilter) {
      case 'In transit':
        return kind == 'batch' && row['status'] == 'In Transit';
      case 'Awaiting payment':
        return kind == 'batch' && row['status'] == 'Arrived - Awaiting Shipping Payment';
      case 'Ready to dispatch':
        return kind == 'order' &&
            (row['shipping_payment_settled'] == true || row['sale_type'] == 'stock') &&
            row['delivery_id'] == null && row['order_status'] != 'Cancelled';
      case 'Out for delivery':
        return kind == 'delivery' && row['status'] == 'Out for Delivery';
      case 'Delivered':
        return kind == 'delivery' && row['status'] == 'Delivered';
      case 'Returned':
        return kind == 'delivery' && row['status'] == 'Returned';
      default:
        return true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final inTransit = batches.where((b) => b['status'] == 'In Transit').length;
    final awaitingPayment = batches.where((b) => b['status'] == 'Arrived - Awaiting Shipping Payment').length;
    final outForDelivery = deliveries.where((d) => d['status'] == 'Out for Delivery').length;
    final delivered = deliveries.where((d) => d['status'] == 'Delivered').length;
    final filteredBatches = batches.where((b) =>
      (filter == 'All' || filter == 'Batches') && matchesStatus(b, 'batch') && matches(b, ['name', 'status', 'transport_mode'])).toList();
    final filteredSales = sales.where((s) =>
      (filter == 'All' || filter == 'Orders') && matchesStatus(s, 'order') && matches(s, ['order_id', 'customer_name', 'customer_phone', 'journey_label', 'order_status'])).toList();
    final filteredDeliveries = deliveries.where((d) =>
      (filter == 'All' || filter == 'Deliveries') && matchesStatus(d, 'delivery') && matches(d, ['method', 'status', 'courier_name', 'courier_phone', 'delivery_address'])).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Fulfilment Centre'),
        actions: [IconButton(onPressed: load, icon: const Icon(Icons.refresh_rounded))]),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
          children: [
            Container(
              padding: const EdgeInsets.all(19),
              decoration: BoxDecoration(
                gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                  colors: [Color(0xFF102B23), Color(0xFF17654B), Color(0xFF214B3A)]),
                borderRadius: BorderRadius.circular(23)),
              child: const Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('FULFILMENT OPERATIONS', style: TextStyle(color: Color(0xFFBCE8D5),
                    fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
                  SizedBox(height: 7),
                  Text('Every order, one view', style: TextStyle(color: Colors.white,
                    fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: -.5)),
                  SizedBox(height: 5),
                  Text('Track inbound shipments, order progress and customer deliveries.',
                    style: TextStyle(color: Colors.white70, fontSize: 11, height: 1.4)),
                ])),
                Icon(Icons.hub_rounded, color: Color(0xFFFFA17B), size: 38),
              ]),
            ),
            if (error != null) Padding(padding: const EdgeInsets.only(top: 10),
              child: Text(error!, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11))),
            if (busy && batches.isEmpty && sales.isEmpty && deliveries.isEmpty)
              const Padding(padding: EdgeInsets.all(42), child: Center(child: BrandLoader()))
            else ...[
              const SizedBox(height: 13),
              GridView.count(
                crossAxisCount: 2, shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 9, crossAxisSpacing: 9, childAspectRatio: 2.1,
                children: [
                  _fulfilmentMetric(context, 'In transit', inTransit, Icons.flight_takeoff_rounded),
                  _fulfilmentMetric(context, 'Awaiting payment', awaitingPayment, Icons.payments_outlined),
                  _fulfilmentMetric(context, 'Ready to dispatch', readySales.length, Icons.inventory_2_outlined),
                  _fulfilmentMetric(context, 'Out for delivery', outForDelivery, Icons.delivery_dining_rounded),
                ]),
              const SizedBox(height: 14),
              TextField(
                onChanged: (value) => setState(() => query = value),
                decoration: InputDecoration(
                  hintText: 'Search order, customer, batch or courier',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: query.isEmpty ? null : IconButton(
                    onPressed: () => setState(() => query = ''),
                    icon: const Icon(Icons.close_rounded)),
                  filled: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none)),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: ['All', 'Batches', 'Orders', 'Deliveries'].map((tab) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 7),
                      child: ChoiceChip(
                        label: Text(tab),
                        selected: filter == tab,
                        onSelected: (_) => setState(() => filter = tab),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    'Any status', 'In transit', 'Awaiting payment',
                    'Ready to dispatch', 'Out for delivery', 'Delivered', 'Returned',
                  ].map((status) => Padding(
                    padding: const EdgeInsets.only(right: 7),
                    child: ChoiceChip(
                      label: Text(status),
                      selected: statusFilter == status,
                      onSelected: (_) => setState(() => statusFilter = status),
                    ),
                  )).toList(),
                ),
              ),
              const SizedBox(height: 10),
              if (filteredBatches.isNotEmpty) ...[
                _fulfilmentSectionTitle('Shipment batches', filteredBatches.length),
                ...filteredBatches.take(8).map((b) => ListTile(
                  leading: const Icon(Icons.local_shipping_outlined),
                  title: Text(b['name']?.toString() ?? 'Shipment batch',
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text((b['status']?.toString() ?? 'Unknown') + ' • ' +
                    (b['transport_mode']?.toString() ?? 'Transport')),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => open(BatchesPage(api: widget.api, repo: widget.repo, isAdmin: widget.isAdmin)))),
              ],
              if (filteredSales.isNotEmpty) ...[
                _fulfilmentSectionTitle('Order journey', filteredSales.length),
                ...filteredSales.take(8).map((s) => ListTile(
                  leading: const Icon(Icons.timeline_rounded),
                  title: Text((s['order_id']?.toString() ?? 'Order') + ' • ' +
                    (s['customer_name']?.toString() ?? ''),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text(s['journey_label']?.toString() ?? s['order_status']?.toString() ?? 'Confirmed'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => open(JourneyPage(api: widget.api, local: widget.repo.local)))),
              ],
              if (filteredDeliveries.isNotEmpty) ...[
                _fulfilmentSectionTitle('Deliveries', filteredDeliveries.length),
                ...filteredDeliveries.take(8).map((d) => ListTile(
                  leading: const Icon(Icons.delivery_dining_rounded),
                  title: Text('Delivery #' + d['id'].toString() + ' • ' + (d['method']?.toString() ?? ''),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text((d['status']?.toString() ?? 'Pending') + ' • ' +
                    (d['courier_name']?.toString() ?? 'Courier not assigned')),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => open(DeliveriesPage(api: widget.api, repo: widget.repo)))),
              ],
              if (filteredBatches.isEmpty && filteredSales.isEmpty && filteredDeliveries.isEmpty)
                const Padding(padding: EdgeInsets.all(28),
                  child: Center(child: Text('No fulfilment records match this search.'))),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(child: OutlinedButton.icon(
                  onPressed: () => open(BatchesPage(api: widget.api, repo: widget.repo, isAdmin: widget.isAdmin)),
                  icon: const Icon(Icons.inventory_2_outlined), label: const Text('Batches'))),
                const SizedBox(width: 8),
                Expanded(child: OutlinedButton.icon(
                  onPressed: () => open(JourneyPage(api: widget.api, local: widget.repo.local)),
                  icon: const Icon(Icons.timeline_rounded), label: const Text('Journey'))),
                const SizedBox(width: 8),
                Expanded(child: OutlinedButton.icon(
                  onPressed: () => open(DeliveriesPage(api: widget.api, repo: widget.repo)),
                  icon: const Icon(Icons.delivery_dining_rounded), label: const Text('Deliveries'))),
              ]),
              const SizedBox(height: 4),
              Text(delivered.toString() + ' deliveries completed • ' +
                readySales.length.toString() + ' orders waiting for delivery',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11)),
            ],
          ],
        ),
      ),
    );
  }
}

Widget _fulfilmentMetric(BuildContext context, String label, int value, IconData icon) {
  final scheme = Theme.of(context).colorScheme;
  return Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(color: scheme.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(17), border: Border.all(color: scheme.outlineVariant)),
    child: Row(children: [
      Icon(icon, color: scheme.primary, size: 20),
      const SizedBox(width: 9),
      Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value.toString(), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
        ])),
    ]),
  );
}

Widget _fulfilmentSectionTitle(String title, int count) => Padding(
  padding: const EdgeInsets.fromLTRB(3, 14, 3, 4),
  child: Row(children: [
    Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15))),
    Text(count.toString(), style: const TextStyle(fontWeight: FontWeight.w800)),
  ]),
);


class BatchesPage extends StatefulWidget {
  const BatchesPage({
    super.key,
    required this.api,
    required this.repo,
    this.isAdmin = false,
  });

  final ApiClient api;
  final SyncRepository repo;
  final bool isAdmin;

  @override
  State<BatchesPage> createState() => _BatchesPageState();
}

class _BatchesPageState extends State<BatchesPage> {
  List<dynamic> rows = [];
  bool busy = true;
  String? loadError;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (mounted) {
      setState(() {
        busy = true;
        loadError = null;
      });
    }
    try {
      final result = await widget.api.batches();
      await widget.repo.local.cacheFulfilmentSnapshots(batches: result);
      if (!mounted) return;
      setState(() {
        rows = result;
        busy = false;
        loadError = null;
      });
    } catch (error) {
      final cached = await widget.repo.local.cachedBatches();
      if (!mounted) return;
      setState(() {
        rows = cached;
        busy = false;
        loadError = cached.isNotEmpty
            ? 'Connection unavailable. Showing the last saved shipment-batch snapshot.'
            : userFacingError(error);
      });
    }
  }

  Future<void> create() async {
    List<dynamic> allSales;
    try {
      allSales = await widget.api.sales();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
      return;
    }
    if (!mounted) return;
    final available = allSales.where((sale) =>
      sale['id'] is int && sale['batch_id'] == null &&
      sale['order_status'] != 'Cancelled' && !isStockSale(sale) &&
      sale['shipping_payment_settled'] != true && sale['delivery_id'] == null
    ).toList();
    final name = TextEditingController();
    final notes = TextEditingController();
    final selected = <int>{};
    final discountControllers = <int, TextEditingController>{};
    List<Map<String, dynamic>> selectedEligibleLines() {
      final result = <Map<String, dynamic>>[];
      for (final rawSale in available) {
        final sale = Map<String, dynamic>.from(rawSale as Map);
        if (!selected.contains(sale['id'])) continue;
        for (final rawItem in (sale['items'] as List? ?? const [])) {
          final item = Map<String, dynamic>.from(rawItem as Map);
          if (item['shared_space_eligible'] == true) {
            result.add({
              'id': item['id'] as int,
              'product_name': item['product_name'] ?? 'Product',
              'order_id': sale['order_id'] ?? sale['id'],
            });
          }
        }
      }
      return result;
    }
    bool discountsValid() => selectedEligibleLines().every((item) {
      final controller = discountControllers.putIfAbsent(
        item['id'] as int,
        () => TextEditingController(),
      );
      final value = double.tryParse(controller.text.trim());
      return value != null && value >= 10 && value <= 40;
    });
    String mode = 'sea';

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('New shipment batch'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Creating this batch means it has departed. Select its complete sales manifest now; sales cannot be added or removed afterwards.', style: TextStyle(color: Colors.grey)),
                  const SizedBox(height: 14),
                  TextField(
                    controller: name,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: const InputDecoration(labelText: 'Batch name'),
                  ),
                  const SizedBox(height: 14),
                  const Text('Travels by'),
                  const SizedBox(height: 6),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'sea', label: Text('Sea'), icon: Icon(Icons.directions_boat)),
                      ButtonSegment(value: 'air', label: Text('Normal Air'), icon: Icon(Icons.flight)),
                      ButtonSegment(value: 'air_express', label: Text('Express Air'), icon: Icon(Icons.bolt)),
                    ],
                    selected: {mode},
                    onSelectionChanged: (value) => setDialogState(() => mode = value.first),
                  ),
                  const SizedBox(height: 12),
                  TextField(controller: notes, decoration: const InputDecoration(labelText: 'Notes (optional)')),
                  const SizedBox(height: 18),
                  Text('Select sales (${selected.length} selected)', style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  if (available.isEmpty)
                    const Text('No eligible unassigned preorder sales.', style: TextStyle(color: Colors.grey))
                  else
                    Container(
                      constraints: const BoxConstraints(maxHeight: 280),
                      decoration: BoxDecoration(border: Border.all(color: Theme.of(context).dividerColor), borderRadius: BorderRadius.circular(10)),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: available.length,
                        itemBuilder: (_, index) {
                          final sale = Map<String, dynamic>.from(available[index] as Map);
                          final id = sale['id'] as int;
                          return CheckboxListTile(
                            dense: true,
                            value: selected.contains(id),
                            onChanged: (checked) => setDialogState(() {
                              if (checked == true) { selected.add(id); } else { selected.remove(id); }
                            }),
                            title: Text('${sale['order_id'] ?? id} • ${sale['customer_name'] ?? 'Customer'}'),
                            subtitle: Text('${sale['customer_phone'] ?? 'No phone'} • ${sale['customer_state'] ?? 'No state'}'),
                            controlAffinity: ListTileControlAffinity.leading,
                            contentPadding: EdgeInsets.zero,
                          );
                        },
                      ),
                    ),
                  if (selectedEligibleLines().isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const Text('Shared-space discount per eligible product line',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                    const Text('Enter the approved percentage for each eligible line (10%–40%). Other lines remain undiscounted.',
                      style: TextStyle(color: Colors.grey, fontSize: 12)),
                    const SizedBox(height: 8),
                    ...selectedEligibleLines().map((item) {
                      final itemId = item['id'] as int;
                      final controller = discountControllers.putIfAbsent(
                        itemId, () => TextEditingController(),
                      );
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: TextField(
                          controller: controller,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          onChanged: (_) => setDialogState(() {}),
                          decoration: InputDecoration(
                            labelText: '${item['order_id']} • ${item['product_name']} discount',
                            suffixText: '%',
                            helperText: 'Allowed range: 10% to 40%',
                          ),
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: name.text.trim().isNotEmpty && selected.isNotEmpty && discountsValid()
                  ? () => Navigator.pop(dialogContext, true)
                  : null,
              child: Text('Create & lock manifest (${selected.length})'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) {
      for (final controller in discountControllers.values) {
        controller.dispose();
      }
      return;
    }

    final sharedSpaceDiscounts = <String, String>{
      for (final item in selectedEligibleLines())
        '${item['id']}': discountControllers[item['id']]!.text.trim(),
    };
    for (final controller in discountControllers.values) {
      controller.dispose();
    }

    try {
      // A shipment is a server-side departure event: validate and lock the
      // complete manifest online in one transaction rather than queueing
      // separate, race-prone add-sale operations while offline.
      await widget.api.createBatch({
        'operation_id': 'batch-create-${DateTime.now().microsecondsSinceEpoch}',
        'name': name.text.trim(),
        'transport_mode': mode,
        'notes': notes.text.trim(),
        'sale_ids': selected.toList(),
        'shared_space_discounts': sharedSpaceDiscounts,
      });
      await load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Shipment batch created. Its sales manifest is now locked.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    }
  }

  Future<void> manageBatch(Map<String, dynamic> batch) async {
    final allSales = await widget.api.sales();
    if (!mounted) return;
    final saleIds = List<int>.from((batch['sale_ids'] as List? ?? const []).map((x) => x is int ? x : int.parse('${x}')));
    final assigned = allSales.where((sale) => sale['id'] is int && saleIds.contains(sale['id'] as int)).toList();
    final inTransit = batch['status'] == 'In Transit';
    final arrived = batch['status'] == 'Arrived - Awaiting Shipping Payment';
    final createdAt = DateTime.tryParse('${batch['created_at'] ?? ''}')?.toLocal();
    final remindAt = createdAt?.add(const Duration(days: 35));
    final reminderDue = inTransit && remindAt != null && !DateTime.now().isBefore(remindAt);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(sheetContext).size.height * .88,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text('${batch['name'] ?? 'Batch'} • ${batch['status'] ?? ''}', style: Theme.of(sheetContext).textTheme.titleLarge),
              const SizedBox(height: 8),
              Text('This shipment departed when it was created. Its sales manifest is locked; no sales can be added or removed.', style: TextStyle(color: Theme.of(sheetContext).colorScheme.onSurfaceVariant)),
              const SizedBox(height: 14),
              if (inTransit) ...[
                FilledButton.icon(
                  onPressed: reminderDue ? () => notifyBatchPaymentReminders(sheetContext, batch['id'] as int) : null,
                  icon: const Icon(Icons.notifications_active_outlined),
                  label: Text(reminderDue ? 'Remind customers of shipping cost' : remindAt == null ? 'Shipping reminder unavailable' : 'Reminder available ${MaterialLocalizations.of(sheetContext).formatMediumDate(remindAt)}'),
                ),
                const SizedBox(height: 6),
                const Text('The 35-day reminder uses estimated shipping cost and groups matching phone numbers within this batch only.', style: TextStyle(color: Colors.grey, fontSize: 12)),
              ],
              if (arrived) ...[
                FilledButton.icon(
                  onPressed: () => notifyBatchCustomers(sheetContext, batch['id'] as int),
                  icon: const Icon(Icons.chat_outlined),
                  label: const Text('Notify customers of arrival'),
                ),
                const SizedBox(height: 6),
                const Text('Arrival messages use the actual shipping cost calculated for this batch.', style: TextStyle(color: Colors.grey, fontSize: 12)),
              ],
              const Divider(height: 28),
              Text('Sales in this batch (${assigned.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              if (assigned.isEmpty) const Text('No sales are assigned to this batch.')
              else ...assigned.map((raw) {
                final sale = Map<String, dynamic>.from(raw as Map);
                final settled = sale['shipping_payment_settled'] == true;
                final cost = sale['actual_shipping_cost'];
                return Card(child: ListTile(
                  title: Text('${sale['order_id'] ?? sale['id']} • ${sale['customer_name'] ?? 'Customer'}'),
                  subtitle: Text(arrived && cost != null
                    ? 'Volume freight ₦${_money(sale['actual_shipping_volume_cost'])} + weight ₦${_money(sale['actual_shipping_weight_cost'])}'
                      '${(sale['shipping_discount_amount'] as num? ?? 0) > 0 ? ' − shared-space discount ₦${_money(sale['shipping_discount_amount'])}' : ''}'
                      ' = final ₦${_money(cost)} • ${settled ? 'Settled' : 'Pending'}'
                    : '${sale['customer_phone'] ?? 'No phone'} • ${sale['customer_state'] ?? 'No state'}'),
                  trailing: arrived && !settled
                    ? TextButton(onPressed: () => settleFromBatch(sheetContext, sale['id'] as int), child: const Text('Settle'))
                    : settled ? const Icon(Icons.check_circle, color: Colors.green) : null,
                ));
              }),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> arriveBatch(int id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Mark batch as arrived?'),
        content: const Text(
          'This calculates the actual shipping cost for every sale in '
          'this batch using this month\'s rate for the way it travelled '
          '(Sea: CBM × the Sea rate. Air: volumetric kg × the Air rate), '
          'plus each sale\'s weight × the packing rate. '
          'An admin can undo an accidental arrival before any sale is settled.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Confirm arrival'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before marking this shipment batch as arrived.',
    )) return;

    try {
      if (kIsWeb) {
        await widget.api.arriveBatch(id, {});
      } else {
        await widget.repo.queueBatchArrive(id);
        await widget.repo.syncOnce();
      }
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Batch marked arrived — shipping costs calculated.',
            ),
          ),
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

  Future<void> undoArrival(int id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Undo batch arrival?'),
        content: const Text(
          'This returns every sale in the batch to its travel milestone '
          '(On sea or On air), clears the arrival shipping calculation and '
          'puts the batch back In Transit. It is only allowed before any '
          'sale in the batch has settled shipping or entered a delivery.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Undo arrival'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before undoing a shipment arrival.',
    )) return;

    try {
      await widget.api.undoBatchArrival(id);
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Batch returned to In Transit.')),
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

  Future<void> notifyBatchPaymentReminders(BuildContext context, int batchId) async {
    try {
      final notices = await widget.api.batchPaymentReminders(batchId);
      if (!context.mounted) return;
      if (notices.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No customers with a valid phone number are ready for a reminder.')),
        );
        return;
      }
      await showModalBottomSheet<void>(
        context: context, isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheetContext).size.height * .72,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('Shipping cost reminders', style: Theme.of(sheetContext).textTheme.titleLarge),
                const Text('One WhatsApp reminder per normalized customer phone number in this batch. Each message includes estimated shipping, outstanding product balance and the post-arrival payment deadline.'),
                ...notices.map((raw) {
                  final n = Map<String, dynamic>.from(raw as Map);
                  return Card(child: ListTile(
                    title: Text('${n['customer_name'] ?? 'Customer'}'),
                    subtitle: Text(
                      '${n['piece_count']} pieces • Product balance NGN ${n['product_outstanding']}'
                      '${n['estimated_shipping_volume'] != null && n['estimated_shipping_weight'] != null ? ' • Volume freight NGN ${_money(n['estimated_shipping_volume'])} + weight NGN ${_money(n['estimated_shipping_weight'])}' : ''}'
                      ' • Estimated shipping NGN ${_money(n['estimated_shipping'])}'
                      '${(n['estimated_shipping_discount'] as num? ?? 0) > 0 ? ' • Possible shared-space reduction NGN ${_money(n['estimated_shipping_discount'])}' : ''}'
                      ' • Demurrage NGN ${n['daily_demurrage']}/day from day 6',
                    ),
                    trailing: FilledButton(
                      onPressed: () async {
                        final url = '${n['whatsapp_url'] ?? ''}';
                        if (url.isNotEmpty) await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                      },
                      child: const Text('Remind'),
                    ),
                  ));
                }),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    }
  }

  Future<void> notifyCustomer(
    BuildContext sheetContext,
    int saleId,
  ) =>
      openArrivalNotice(sheetContext, widget.api, saleId);

  Future<void> notifyBatchCustomers(BuildContext context, int batchId) async {
    try {
      final notices = await widget.api.batchArrivalNotices(batchId);
      if (!context.mounted) return;
      if (notices.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No unsettled customer shipping notices are ready for this batch.')),
        );
        return;
      }
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheetContext).size.height * .7,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                Text('Notify customers', style: Theme.of(sheetContext).textTheme.titleLarge),
                const SizedBox(height: 6),
                const Text(
                  'Sales sharing the same phone number are merged into one WhatsApp message. Each message uses the shipping cost already calculated when this batch arrived.',
                  style: TextStyle(color: Colors.grey),
                ),
                const SizedBox(height: 12),
                ...notices.map((raw) {
                  final notice = Map<String, dynamic>.from(raw as Map);
                  final count = notice['sale_count'] ?? 0;
                  final total = notice['total_shipping'];
                  return Card(
                    child: ListTile(
                      title: Text('${notice['customer_name'] ?? 'Customer'}'),
                      subtitle: Text(
                        '$count sale${count == 1 ? '' : 's'} • Shipping NGN ${total is num ? total.toStringAsFixed(2) : total}',
                      ),
                      trailing: FilledButton(
                        onPressed: () async {
                          final url = '${notice['whatsapp_url'] ?? ''}';
                          if (url.isEmpty) return;
                          final opened = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                          if (!opened && sheetContext.mounted) {
                            ScaffoldMessenger.of(sheetContext).showSnackBar(
                              const SnackBar(content: Text('Could not open WhatsApp on this device.')),
                            );
                          }
                        },
                        child: const Text('Notify'),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
      }
    }
  }

  Future<void> settleFromBatch(
    BuildContext sheetContext,
    int saleId,
  ) async {
    if (!await BiometricGuard.require(
      sheetContext,
      reason: 'Verify your identity before settling this shipping payment.',
    )) return;

    try {
      if (kIsWeb) {
        await widget.api.settleShipping(saleId, {});
      } else {
        await widget.repo.queueSettleShipping(saleId);
        await widget.repo.syncOnce();
      }
      if (sheetContext.mounted) {
        Navigator.pop(sheetContext);
      }
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Shipping settled — sale is now ready for delivery.',
            ),
          ),
        );
      }
    } catch (e) {
      if (sheetContext.mounted) {
        ScaffoldMessenger.of(sheetContext).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Shipment batches'),
        actions: [
          IconButton(
            onPressed: create,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: busy
            ? ListView(
                children: const [
                  SizedBox(height: 160),
                  Center(child: BrandLoader()),
                ],
              )
            : loadError != null
                ? ListView(
                    padding: const EdgeInsets.all(24),
                    children: [
                      const SizedBox(height: 100),
                      const Icon(Icons.cloud_off_rounded, size: 42),
                      const SizedBox(height: 12),
                      const Center(child: Text('Shipment batches could not be loaded',
                        style: TextStyle(fontWeight: FontWeight.w800))),
                      const SizedBox(height: 8),
                      Center(child: Text(loadError!, textAlign: TextAlign.center)),
                      const SizedBox(height: 14),
                      Center(child: FilledButton.icon(
                        onPressed: load,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Try again'),
                      )),
                    ],
                  )
                : rows.isEmpty
            ? ListView(
                children: const [
                  SizedBox(height: 160),
                  Center(
                    child: Text('No shipment batches.'),
                  ),
                ],
              )
            : ListView.builder(
                padding: const EdgeInsets.only(top: 8, bottom: 24),
                itemCount: rows.length + 1,
                itemBuilder: (_, index) {
                  if (index == 0) {
                    return Container(
                      margin: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                      padding: const EdgeInsets.fromLTRB(18, 17, 18, 18),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF073B2C), Color(0xFF087653)],
                        ),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('GLOBAL FULFILMENT',
                                  style: TextStyle(color: Color(0xFFBCE8D5),
                                    fontSize: 9, fontWeight: FontWeight.w900,
                                    letterSpacing: 1.2)),
                                SizedBox(height: 7),
                                Text('Shipment control',
                                  style: TextStyle(color: Colors.white,
                                    fontSize: 22, fontWeight: FontWeight.w900,
                                    letterSpacing: -.6)),
                                SizedBox(height: 4),
                                Text('Track departures, manifests and arrivals.',
                                  style: TextStyle(color: Colors.white70, fontSize: 11)),
                              ],
                            ),
                          ),
                          const Icon(Icons.public_rounded,
                            color: Color(0xFFFFA17B), size: 39),
                        ],
                      ),
                    );
                  }
                  final batch =
                      Map<String, dynamic>.from(
                    rows[index - 1] as Map,
                  );

                  final saleCount =
                      (batch['sale_ids'] as List?)
                              ?.length ??
                          0;

                  final scheme = Theme.of(context).colorScheme;
                  final isAir = batch['transport_mode'] == 'air' || batch['transport_mode'] == 'air_express';
                  final status = '${batch['status'] ?? 'Unknown status'}';
                  return Card(
                    margin: const EdgeInsets.fromLTRB(12, 5, 12, 5),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => manageBatch(batch),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 13, 6, 13),
                        child: Row(children: [
                          Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              color: (isAir ? scheme.primary : scheme.secondary).withValues(alpha: .12),
                              borderRadius: BorderRadius.circular(15),
                            ),
                            child: Icon(isAir ? Icons.flight_rounded : Icons.directions_boat_rounded,
                              color: isAir ? scheme.primary : scheme.secondary, size: 23),
                          ),
                          const SizedBox(width: 13),
                          Expanded(child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${batch['name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                              const SizedBox(height: 5),
                              Wrap(spacing: 6, runSpacing: 5, crossAxisAlignment: WrapCrossAlignment.center, children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(20)),
                                  child: Text(batch['transport_mode'] == 'air_express' ? 'EXPRESS AIR' : (isAir ? 'NORMAL AIR' : 'SEA'), style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: scheme.onSurfaceVariant)),
                                ),
                                Text(status, style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600)),
                                Text('• $saleCount sales', style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
                              ]),
                            ],
                          )),
                          PopupMenuButton<String>(
                        onSelected: (value) async {
                          if (value == 'remind') {
                            await notifyBatchPaymentReminders(context, batch['id'] as int);
                          } else if (value == 'arrive' && widget.isAdmin) {
                            await arriveBatch(batch['id'] as int);
                          } else if (value == 'notify' && widget.isAdmin) {
                            await notifyBatchCustomers(context, batch['id'] as int);
                          } else if (value == 'undo' && widget.isAdmin) {
                            await undoArrival(batch['id'] as int);
                          }
                        },
                        itemBuilder: (_) => [
                          if (batch['status'] == 'In Transit' && batch['created_at'] != null &&
                              DateTime.now().difference(DateTime.tryParse('${batch['created_at']}') ?? DateTime.now()).inDays >= 35)
                            const PopupMenuItem(value: 'remind', child: Text('Remind customers of shipping cost')),
                          if (widget.isAdmin && batch['status'] == 'In Transit')
                            const PopupMenuItem(value: 'arrive', child: Text('Mark arrived')),
                          if (widget.isAdmin && batch['status'] == 'Arrived - Awaiting Shipping Payment')
                            const PopupMenuItem(value: 'notify', child: Text('Notify customers on WhatsApp')),
                          if (widget.isAdmin && batch['status'] == 'Arrived - Awaiting Shipping Payment')
                            const PopupMenuItem(value: 'undo', child: Text('Undo arrival')),
                        ],
                      ),
                    ]),
                  ),
                ),
              );
                },
              ),
      ),
    );
  }
}

class DeliveriesPage extends StatefulWidget {
  const DeliveriesPage({
    super.key,
    required this.api,
    required this.repo,
  });

  final ApiClient api;
  final SyncRepository repo;

  @override
  State<DeliveriesPage> createState() =>
      _DeliveriesPageState();
}

class _DeliveriesPageState
    extends State<DeliveriesPage> {
  List<dynamic> rows = [];
  List<dynamic> readySales = [];
  // Groups of ready sales that could share one courier bag (same phone,
  // name, city or state). Suggestions only.
  List<dynamic> groups = [];
  String? loadError;
  bool busy = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final results = await Future.wait([
        widget.api.deliveries(),
        widget.api.readyDeliveries(),
      ]);

      rows = List<dynamic>.from(results[0]);
      readySales = List<dynamic>.from(results[1]);
      await widget.repo.local.cacheFulfilmentSnapshots(deliveries: rows);
      await widget.repo.local.cacheSalesSnapshot(readySales);
      loadError = null;
    } catch (e) {
      rows = await widget.repo.local.cachedDeliveries();
      final cachedSales = await widget.repo.local.cachedSales();
      readySales = cachedSales.where((sale) =>
        (sale['shipping_payment_settled'] == true || sale['sale_type'] == 'stock') &&
        sale['delivery_id'] == null && sale['order_status'] != 'Cancelled'
      ).toList();
      loadError = rows.isNotEmpty || cachedSales.isNotEmpty
          ? 'Connection unavailable. Showing saved fulfilment records; status changes need an internet connection.'
          : userFacingError(e);
    }

    // Suggestions are a bonus: if this fails (e.g. an older server), the
    // page still works exactly as before.
    try {
      groups = await widget.api.deliverySuggestions();
    } catch (_) {
      groups = [];
    }

    if (mounted) {
      setState(() => busy = false);
    }
  }

  Future<void> create() async {
    if (readySales.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No sales are ready for delivery.',
            ),
          ),
        );
      }
      return;
    }

    final selected = <int>{};

    final method = TextEditingController(
      text: 'Dispatch Rider',
    );
    final address = TextEditingController();
    final notes = TextEditingController();

    String describe(dynamic sale) {
      final parts = <String>[
        '${sale['customer_name'] ?? ''}',
        if ('${sale['customer_phone'] ?? ''}'.isNotEmpty)
          '${sale['customer_phone']}',
        if ('${sale['customer_city'] ?? ''}'.isNotEmpty)
          '${sale['customer_city']}',
        if ('${sale['customer_state'] ?? ''}'.isNotEmpty)
          '${sale['customer_state']}',
      ];
      return parts.where((x) => x.isNotEmpty).join(' • ');
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Create delivery'),
              content: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: method,
                        decoration: const InputDecoration(
                          labelText: 'Method',
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: address,
                        decoration: const InputDecoration(
                          labelText: 'Delivery address',
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: notes,
                        decoration: const InputDecoration(
                          labelText: 'Notes',
                        ),
                      ),
                      if (groups.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        const Text(
                          'Could share one courier bag (optional)',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          children: groups.map((g) {
                            final ids = List<int>.from(
                              (g['sale_ids'] as List).map(
                                (x) => x is int ? x : int.parse('$x'),
                              ),
                            );
                            final value = '${g['value'] ?? ''}';
                            return ActionChip(
                              avatar: const Icon(
                                Icons.shopping_bag_outlined,
                                size: 18,
                              ),
                              label: Text(
                                '${g['label']}'
                                '${value.isEmpty ? '' : ': $value'}'
                                ' (${ids.length})',
                              ),
                              onPressed: () {
                                setDialogState(() {
                                  selected
                                    ..clear()
                                    ..addAll(ids);
                                });
                              },
                            );
                          }).toList(),
                        ),
                      ],
                      const SizedBox(height: 8),
                      ...readySales.map(
                        (sale) => CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          value: selected.contains(
                            sale['id'],
                          ),
                          title: Text(
                            '${sale['order_id'] ?? sale['id']}'
                            ' • ${sale['customer_name'] ?? ''}',
                          ),
                          subtitle: Text(describe(sale)),
                          onChanged: (value) {
                            setDialogState(() {
                              final id = sale['id'] as int;

                              if (value == true) {
                                selected.add(id);
                              } else {
                                selected.remove(id);
                              }
                            });
                          },
                        ),
                      ),
                      if (selected.length > 1)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            '${selected.length} orders will go in one '
                            'courier bag with one label.',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () =>
                      Navigator.pop(dialogContext, false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: selected.isEmpty
                      ? null
                      : () => Navigator.pop(
                            dialogContext,
                            true,
                          ),
                  child: Text(
                    selected.length > 1 ? 'Create bag' : 'Create',
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    if (ok != true) return;

    try {
      Map<String, dynamic> created = {};
      if (kIsWeb) {
        created = await widget.api.createDelivery({
          'sale_ids': selected.toList(),
          'method': method.text.trim(),
          'delivery_address': address.text.trim(),
          'notes': notes.text.trim(),
        });
      } else {
        await widget.repo.queueCreateDelivery(
          saleIds: selected.toList(),
          method: method.text.trim(),
          address: address.text.trim(),
          notes: notes.text.trim(),
        );
        await widget.repo.syncOnce();
      }

      await load();

      // A consolidated bag needs its own label — go straight to it.
      final newId = created['id'];
      if (selected.length > 1 && newId is int && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Courier bag created for ${selected.length} orders. '
              'Add its label details next.',
            ),
          ),
        );
        await labelData(newId);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> labelData(int id) async {
    final weight = TextEditingController();
    final dimensions = TextEditingController();
    final remarks = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Label package data'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: weight,
                keyboardType:
                    const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Weight kg',
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: dimensions,
                decoration: const InputDecoration(
                  labelText: 'Dimensions',
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: remarks,
                decoration: const InputDecoration(
                  labelText: 'Remarks',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, true),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    if (ok != true) return;

    final parsedWeight =
        double.tryParse(weight.text.trim());

    if (parsedWeight == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Enter a valid package weight.',
            ),
          ),
        );
      }
      return;
    }

    try {
      await widget.api.saveLabelData(
        id,
        {
          'package_weight_kg': parsedWeight,
          'package_dimensions':
              dimensions.text.trim(),
          'remarks': remarks.text.trim(),
        },
      );

      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> sharePdf(int id) async {
    try {
      final Uint8List bytes =
          await widget.api.labelPdf(id);

      await Share.shareXFiles(
        [
          XFile.fromData(
            bytes,
            mimeType: 'application/pdf',
            name: 'label-$id.pdf',
          ),
        ],
        text: 'Delivery label #$id',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> printPdf(int id) async {
    try {
      final Uint8List bytes =
          await widget.api.labelPdf(id);

      // Printing.layoutPdf opens the platform's native print dialog (and a
      // PDF preview first, on most platforms) — works the same way on
      // Android, iOS, desktop and web, with no per-platform code needed here.
      await Printing.layoutPdf(
        name: 'label-$id.pdf',
        onLayout: (_) async => bytes,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Deliveries'),
        actions: [
          IconButton(
            onPressed: create,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: busy
            ? ListView(
                children: const [
                  SizedBox(height: 160),
                  Center(child: BrandLoader()),
                ],
              )
            : ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Container(
              margin: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              padding: const EdgeInsets.fromLTRB(18, 17, 18, 18),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('LAST-MILE OPERATIONS',
                          style: TextStyle(color: Theme.of(context).colorScheme.primary,
                            fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
                        const SizedBox(height: 7),
                        Text('Delivery command',
                          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w900, letterSpacing: -.65)),
                        const SizedBox(height: 4),
                        Text('Prepare, dispatch and follow every parcel.',
                          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant,
                            fontSize: 11)),
                      ],
                    ),
                  ),
                  const Icon(Icons.local_shipping_rounded, color: Color(0xFFFC4300), size: 37),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
              child: Row(children: [
                Expanded(child: _deliveryMetric(context, 'Ready orders', readySales.length.toString(), Icons.inventory_2_outlined)),
                const SizedBox(width: 9),
                Expanded(child: _deliveryMetric(context, 'Active parcels', rows.length.toString(), Icons.local_shipping_outlined)),
              ]),
            ),
            if (loadError != null)
              Card(
                margin: const EdgeInsets.all(12),
                color: Theme.of(context).colorScheme.errorContainer,
                child: ListTile(
                  leading: const Icon(Icons.error_outline),
                  title: const Text('Could not load deliveries'),
                  subtitle: Text(loadError!),
                  trailing: TextButton(
                    onPressed: load,
                    child: const Text('Try Again'),
                  ),
                ),
              ),
            if (readySales.isNotEmpty)
              Card(
                margin: const EdgeInsets.all(12),
                color: Theme.of(context)
                    .colorScheme
                    .secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment
                            .spaceBetween,
                        children: [
                          Text(
                            'Ready for delivery (${readySales.length})',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          FilledButton.icon(
                            onPressed: create,
                            icon: const Icon(
                              Icons.local_shipping,
                            ),
                            label: const Text(
                              'Create delivery',
                            ),
                          ),
                        ],
                      ),
                      if (groups.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '${groups.length} group(s) of orders could share '
                            'a courier bag — tap Create delivery to see them.',
                          ),
                        ),
                      const SizedBox(height: 8),
                      ...readySales.map(
                        (sale) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '${sale['order_id'] ?? sale['id']}'
                            ' • ${sale['customer_name'] ?? ''}',
                          ),
                          subtitle: sale[
                                      'actual_shipping_cost'] !=
                                  null
                              ? Text(
                                  'Shipping settled: ₦${(sale['actual_shipping_cost'] as num).toStringAsFixed(2)}',
                                )
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              child: Text(
                'Deliveries',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ),
            if (rows.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(
                  child: Text('No deliveries found.'),
                ),
              )
            else
              ...rows.map((row) {
                final delivery =
                    Map<String, dynamic>.from(row as Map);

                  final count =
                      (delivery['sale_ids'] as List?)
                              ?.length ??
                          0;

                  return Card(
                    child: ListTile(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => DeliveryDetailPage(
                            api: widget.api,
                            repo: widget.repo,
                            delivery: delivery,
                          ),
                        ),
                      ).then((_) => load()),
                      title: Text(
                        'Delivery #${delivery['id']}'
                        ' • ${delivery['method'] ?? ''}',
                      ),
                      subtitle: Text(
                        '${delivery['status'] ?? ''}'
                        ' • $count sale(s)'
                        '${delivery['is_consolidated'] == true ? ' • Courier bag' : ''}'
                        '${delivery['is_consolidated'] == true && delivery['consolidation_type'] != null ? ' (same ${delivery['consolidation_type']})' : ''}',
                      ),
                      leading: delivery['is_consolidated'] == true
                          ? const Icon(Icons.shopping_bag)
                          : const Icon(Icons.local_shipping_outlined),
                      trailing:
                          PopupMenuButton<String>(
                        onSelected: (value) async {
                          final id =
                              delivery['id'] as int;

                          if (value == 'label') {
                            await labelData(id);
                            return;
                          }

                          if (value == 'pdf') {
                            await sharePdf(id);
                            return;
                          }

                          if (value == 'print') {
                            await printPdf(id);
                            return;
                          }

                          // Status changes are handled on the detail page so
                          // courier/recipient/proof details are captured together.
                          return;
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'label',
                            child: Text(
                              'Enter label data',
                            ),
                          ),
                          PopupMenuItem(
                            value: 'print',
                            child: Text(
                              'Print label',
                            ),
                          ),
                          PopupMenuItem(
                            value: 'pdf',
                            child: Text(
                              'Download / share label PDF',
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
            ],
          ),
      ),
    );
  }
}

Widget _deliveryMetric(BuildContext context, String label, String value, IconData icon) {
  final scheme = Theme.of(context).colorScheme;
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
    decoration: BoxDecoration(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: scheme.outlineVariant),
    ),
    child: Row(children: [
      Icon(icon, size: 19, color: scheme.primary),
      const SizedBox(width: 9),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: scheme.onSurface)),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600)),
      ])),
    ]),
  );
}

class DeliveryDetailPage extends StatefulWidget {
  const DeliveryDetailPage({
    super.key,
    required this.api,
    required this.repo,
    required this.delivery,
  });

  final ApiClient api;
  final SyncRepository repo;
  final Map<String, dynamic> delivery;

  @override
  State<DeliveryDetailPage> createState() =>
      _DeliveryDetailPageState();
}

class _DeliveryDetailPageState
    extends State<DeliveryDetailPage> {
  late Map<String, dynamic> delivery;
  List<Map<String, dynamic>> sales = [];
  bool loading = true;
  String? error;

  int get id => delivery['id'] as int;

  @override
  void initState() {
    super.initState();
    delivery = Map<String, dynamic>.from(widget.delivery);
    load();
  }

  Future<void> load() async {
    try {
      final results = await Future.wait([
        widget.api.deliveries(),
        widget.api.sales(),
      ]);

      final fresh = results[0]
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .where((d) => d['id'] == id);
      if (fresh.isNotEmpty) delivery = fresh.first;

      final ids = ((delivery['sale_ids'] as List?) ?? []).toSet();
      sales = results[1]
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .where((s) => ids.contains(s['id']))
          .toList();
      error = null;
    } catch (e) {
      final cachedDeliveries = await widget.repo.local.cachedDeliveries();
      final saved = cachedDeliveries.where((row) => row['id'] == id);
      if (saved.isNotEmpty) delivery = saved.first;
      final cachedSales = await widget.repo.local.cachedSales();
      final ids = ((delivery['sale_ids'] as List?) ?? []).toSet();
      sales = cachedSales.where((sale) => ids.contains(sale['id']))
          .map((sale) => Map<String, dynamic>.from(sale)).toList();
      error = sales.isNotEmpty || saved.isNotEmpty
          ? 'Offline view — showing saved parcel and order information. Updates require internet.'
          : userFacingError(e);
    }

    if (mounted) setState(() => loading = false);
  }

  void _snack(Object e) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(userFacingError(e))),
    );
  }

  Future<void> setStatus(String status) async {
    final courierName = TextEditingController(text: delivery['courier_name']?.toString() ?? '');
    final courierPhone = TextEditingController(text: delivery['courier_phone']?.toString() ?? '');
    final recipientName = TextEditingController(text: delivery['recipient_name']?.toString() ?? '');
    final proofReference = TextEditingController(text: delivery['proof_reference']?.toString() ?? '');
    final failureReason = TextEditingController(text: delivery['failure_reason']?.toString() ?? '');
    final needsDetails = status == 'Out for Delivery' || status == 'Delivered' || status == 'Returned';
    Map<String, dynamic> fields = {};
    if (needsDetails) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(status == 'Out for Delivery'
              ? 'Dispatch hand-off'
              : status == 'Delivered' ? 'Delivery confirmation' : 'Return details'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (status == 'Out for Delivery') ...[
              TextField(controller: courierName, decoration: const InputDecoration(labelText: 'Courier / rider name')),
              const SizedBox(height: 10),
              TextField(controller: courierPhone, keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Courier phone')),
            ],
            if (status == 'Delivered') ...[
              TextField(controller: recipientName, decoration: const InputDecoration(labelText: 'Received by')),
              const SizedBox(height: 10),
              TextField(controller: proofReference, decoration: const InputDecoration(labelText: 'Proof reference / OTP / photo reference')),
            ],
            if (status == 'Returned')
              TextField(controller: failureReason, maxLines: 3,
                decoration: const InputDecoration(labelText: 'Reason for failed delivery / return')),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Continue')),
          ],
        ),
      );
      if (ok != true) return;
      fields = {
        if (status == 'Out for Delivery') 'courier_name': courierName.text.trim(),
        if (status == 'Out for Delivery') 'courier_phone': courierPhone.text.trim(),
        if (status == 'Delivered') 'recipient_name': recipientName.text.trim(),
        if (status == 'Delivered') 'proof_reference': proofReference.text.trim(),
        if (status == 'Returned') 'failure_reason': failureReason.text.trim(),
      };
    }
    try {
      if (kIsWeb) {
        await widget.api.updateDeliveryStatus(id, {'status': status, ...fields});
      } else {
        await widget.repo.queueDeliveryStatus(id, status, fields: fields);
        await widget.repo.syncOnce();
      }
      await load();
    } catch (e) {
      _snack(e);
    }
  }

  bool get _hasPackageDetails =>
      delivery['package_weight_kg'] != null &&
      '${delivery['package_dimensions'] ?? ''}'.trim().isNotEmpty;

  /// Weight + dimensions are required before a label can be generated
  /// (same rule as the website). Returns true once they are saved.
  Future<bool> enterPackageDetails() async {
    final weight = TextEditingController(
      text: delivery['package_weight_kg'] == null
          ? ''
          : '${delivery['package_weight_kg']}',
    );
    final dimensions = TextEditingController(
      text: '${delivery['package_dimensions'] ?? ''}',
    );
    final remarks = TextEditingController(
      text: '${delivery['remarks'] ?? ''}',
    );

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Package weight & dimensions'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: weight,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Weight (kg)',
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: dimensions,
                decoration: const InputDecoration(
                  labelText: 'Dimensions',
                  hintText: 'e.g. 30 x 20 x 15 cm',
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: remarks,
                decoration: const InputDecoration(
                  labelText: 'Remarks (optional)',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (ok != true) return false;

    final parsedWeight = double.tryParse(weight.text.trim());
    if (parsedWeight == null || parsedWeight <= 0) {
      _snack('Enter a valid package weight (greater than 0).');
      return false;
    }
    if (dimensions.text.trim().isEmpty) {
      _snack('Enter the package dimensions.');
      return false;
    }

    try {
      await widget.api.saveLabelData(id, {
        'package_weight_kg': parsedWeight,
        'package_dimensions': dimensions.text.trim(),
        'remarks': remarks.text.trim(),
      });
      await load();
      return true;
    } catch (e) {
      _snack(e);
      return false;
    }
  }

  Future<void> printLabel() async {
    if (!_hasPackageDetails && !await enterPackageDetails()) return;
    try {
      final Uint8List bytes = await widget.api.labelPdf(id);
      await Printing.layoutPdf(
        name: 'label-$id.pdf',
        onLayout: (_) async => bytes,
      );
    } catch (e) {
      _snack(e);
    }
  }

  Future<void> shareLabel() async {
    if (!_hasPackageDetails && !await enterPackageDetails()) return;
    try {
      final Uint8List bytes = await widget.api.labelPdf(id);
      await Share.shareXFiles(
        [
          XFile.fromData(
            bytes,
            mimeType: 'application/pdf',
            name: 'label-$id.pdf',
          ),
        ],
        text: 'Delivery label #$id',
      );
    } catch (e) {
      _snack(e);
    }
  }

  String _dt(dynamic v) => v == null
      ? '—'
      : '$v'.replaceFirst('T', ' ').split('.').first;

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 130,
              child: Text(
                k,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Expanded(child: Text(v.isEmpty ? '—' : v)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final status = '${delivery['status'] ?? ''}';

    return Scaffold(
      appBar: AppBar(title: Text('Delivery #$id')),
      body: loading
          ? const Center(child: BrandLoader())
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Material(
                        color: Theme.of(context).colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(14),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(children: [
                            Icon(Icons.warning_amber_rounded,
                              color: Theme.of(context).colorScheme.onErrorContainer),
                            const SizedBox(width: 9),
                            Expanded(child: Text(error!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.onErrorContainer))),
                          ]),
                        ),
                      ),
                    ),
                  Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.fromLTRB(18, 18, 18, 17),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF062F24), Color(0xFF087653), Color(0xFF0B5941)],
                      ),
                      borderRadius: BorderRadius.all(Radius.circular(23)),
                    ),
                    child: Row(children: [
                      Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('LAST-MILE / DELIVERY RECORD',
                            style: TextStyle(color: Color(0xFFBCE8D5),
                              fontSize: 9, fontWeight: FontWeight.w900,
                              letterSpacing: 1.15)),
                          const SizedBox(height: 8),
                          Text('Delivery #$id',
                            style: const TextStyle(color: Colors.white,
                              fontSize: 23, fontWeight: FontWeight.w900,
                              letterSpacing: -.6)),
                          const SizedBox(height: 5),
                          Text('A clear view of this parcel’s dispatch and handover.',
                            style: TextStyle(color: Colors.white.withValues(alpha: .78),
                              fontSize: 11, height: 1.4)),
                        ],
                      )),
                      const SizedBox(width: 10),
                      Container(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFF8A62).withValues(alpha: .18),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: const Icon(Icons.local_shipping_rounded,
                          color: Color(0xFFFFA17B), size: 26),
                      ),
                    ]),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      Chip(label: Text(status)),
                      if (delivery['is_consolidated'] == true)
                        Chip(
                          label: Text(
                            'Consolidated'
                            ' (${delivery['consolidation_type'] ?? ''})',
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _kv('Method', '${delivery['method'] ?? ''}'),
                  _kv(
                    'Delivery address',
                    '${delivery['delivery_address'] ?? ''}',
                  ),
                  _kv('Created', _dt(delivery['created_at'])),
                  _kv('Shipped', _dt(delivery['shipped_at'])),
                  _kv(
                    'Delivered at',
                    _dt(delivery['delivered_at']),
                  ),
                  _kv('Notes', '${delivery['notes'] ?? ''}'),
                  _kv('Courier', '${delivery['courier_name'] ?? ''}'),
                  _kv('Courier phone', '${delivery['courier_phone'] ?? ''}'),
                  _kv('Received by', '${delivery['recipient_name'] ?? ''}'),
                  _kv('Proof reference', '${delivery['proof_reference'] ?? ''}'),
                  _kv('Return / failure reason', '${delivery['failure_reason'] ?? ''}'),
                  _kv('Returned at', _dt(delivery['returned_at'])),
                  const SizedBox(height: 10),
                  const Text('Delivery history', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                  const SizedBox(height: 6),
                  ...((delivery['status_history'] as List?) ?? const []).map((event) {
                    final item = Map<String, dynamic>.from(event as Map);
                    final from = item['from_status']?.toString() ?? 'Created';
                    final to = item['to_status']?.toString() ?? '';
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.history_rounded),
                      title: Text(from + ' → ' + to, style: const TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: Text([
                        _dt(item['changed_at']),
                        if ((item['changed_by']?.toString() ?? '').isNotEmpty) item['changed_by'].toString(),
                        if ((item['note']?.toString() ?? '').isNotEmpty) item['note'].toString(),
                      ].join(' • ')),
                    );
                  }),
                  if (delivery['package_weight_kg'] != null)
                    _kv(
                      'Package weight',
                      '${delivery['package_weight_kg']} kg',
                    ),
                  if (delivery['package_dimensions'] != null)
                    _kv(
                      'Dimensions',
                      '${delivery['package_dimensions']}',
                    ),
                  if (delivery['remarks'] != null)
                    _kv('Remarks', '${delivery['remarks']}'),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: status == 'Pending'
                            ? () => setStatus('Out for Delivery')
                            : null,
                        child:
                            const Text('Mark out for delivery'),
                      ),
                      FilledButton(
                        onPressed: status == 'Delivered'
                            ? null
                            : () => setStatus('Delivered'),
                        child: const Text('Mark delivered'),
                      ),
                      OutlinedButton(
                        onPressed: status == 'Returned'
                            ? null
                            : () => setStatus('Returned'),
                        child: const Text('Mark returned'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: enterPackageDetails,
                        icon: const Icon(Icons.scale),
                        label: Text(
                          _hasPackageDetails
                              ? 'Edit weight & dimensions'
                              : 'Enter weight & dimensions',
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: printLabel,
                        icon: const Icon(Icons.print),
                        label: const Text('Print label'),
                      ),
                      OutlinedButton.icon(
                        onPressed: shareLabel,
                        icon: const Icon(Icons.download),
                        label: const Text('Download / share'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Sales in this parcel (${sales.length})',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (sales.isEmpty)
                    const Text('No sales found for this delivery.'),
                  ...sales.map((sale) {
                    final items =
                        (sale['items'] as List?) ?? const [];
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment:
                              CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${sale['order_id'] ?? sale['id']}'
                              ' • ${sale['customer_name'] ?? ''}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              '${sale['customer_phone'] ?? ''}'
                              ' • ${sale['customer_state'] ?? ''}',
                            ),
                            const Divider(),
                            ...items.whereType<Map>().map(
                                  (item) => Padding(
                                    padding:
                                        const EdgeInsets.symmetric(
                                      vertical: 2,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '${item['product_name'] ?? item['product_id']}'
                                            '${(item['variant_note'] ?? '').toString().isEmpty ? '' : ' (${item['variant_note']})'}',
                                          ),
                                        ),
                                        Text('× ${item['qty']}'),
                                      ],
                                    ),
                                  ),
                                ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
    );
  }
}


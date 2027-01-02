import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../brand_loader.dart';
import '../../core/biometric_guard.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/sale_kind.dart';
import '../../data/sync_repository.dart';
import '../sales/arrival_notice.dart';

String _money(dynamic value) {
  if (value == null) return '₦0.00';
  final number = value is num ? value : num.tryParse('$value') ?? 0;
  return '₦${number.toStringAsFixed(2)}';
}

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
    List<Map<String, dynamic>> allPurchases;
    List<Map<String, dynamic>> allPackingOrders;
    try {
      final values = await Future.wait<dynamic>([
        widget.api.sales(),
        widget.api.stockPurchases(),
        widget.api.packingOrders(),
      ]);
      allSales = values[0] as List<dynamic>;
      final orderRows = (values[2]['packing_orders'] as List? ?? [])
          .map((row) => Map<String, dynamic>.from(row as Map)).toList();
      allPackingOrders = orderRows.where((order) =>
        order['status'] == 'packed' &&
        (order['purchases'] as List? ?? []).isNotEmpty &&
        (order['purchases'] as List? ?? []).every((raw) => (raw as Map)['shipment_batch_id'] == null) &&
        (order['sales'] as List? ?? []).every((raw) => (raw as Map)['batch_id'] == null)
      ).toList();
      final groupedPurchaseIds = orderRows
          .expand((order) => (order['purchases'] as List? ?? []).map((raw) => (raw as Map)['id'] as int))
          .toSet();
      allPurchases = (values[1]['purchases'] as List? ?? [])
          .map((row) => Map<String, dynamic>.from(row as Map))
          .where((purchase) => purchase['shipment_batch_id'] == null &&
              purchase['status'] != 'cancelled' &&
              !groupedPurchaseIds.contains(purchase['id']))
          .toList();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
      return;
    }
    if (!mounted) return;
    final groupedSaleIds = allPackingOrders
        .expand((order) => (order['sales'] as List? ?? []).map((raw) => (raw as Map)['id'] as int))
        .toSet();
    final available = allSales.where((sale) =>
      sale['id'] is int && sale['batch_id'] == null &&
      sale['order_status'] != 'Cancelled' && !isStockSale(sale) &&
      sale['shipping_payment_settled'] != true && sale['delivery_id'] == null &&
      !groupedSaleIds.contains(sale['id'])
    ).toList();
    final name = TextEditingController();
    final notes = TextEditingController();
    final selected = <int>{};
    final selectedPurchases = <int>{};
    final selectedPackingOrders = <int>{};
    final discountControllers = <int, TextEditingController>{};
    final usableSpaceControllers = <int, TextEditingController>{};
    final discountReasonControllers = <int, TextEditingController>{};
    List<Map<String, dynamic>> selectedEligibleLines() {
      final result = <Map<String, dynamic>>[];
      for (final rawSale in allSales) {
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
      final id = item['id'] as int;
      final controller = discountControllers.putIfAbsent(
        id, () => TextEditingController(text: '0'),
      );
      final value = double.tryParse(controller.text.trim());
      if (value == null || value < 0 || (value > 0 && (value < 10 || value > 40))) return false;
      if (value == 0) return true;
      final usable = double.tryParse(usableSpaceControllers[id]?.text.trim() ?? '');
      final reason = discountReasonControllers[id]?.text.trim() ?? '';
      return usable != null && usable >= 20 && usable <= 100 && reason.length >= 10 && reason.length <= 500;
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
                  const Text('Creating this batch means it has departed. Select every stock intake and preorder sale in the physical shipment. Contents are locked after creation.', style: TextStyle(color: Colors.grey)),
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
                    onSelectionChanged: (value) => setDialogState(() {
                      mode = value.first;
                      final expected = mode == 'sea'
                          ? 'sea'
                          : mode == 'air_express' ? 'express' : 'normal';
                      selectedPurchases.removeWhere((purchaseId) {
                        final purchase = allPurchases.firstWhere(
                          (row) => row['id'] == purchaseId,
                          orElse: () => <String, dynamic>{},
                        );
                        final items = purchase['items'] as List? ?? const [];
                        return items.any((raw) {
                          final item = raw as Map;
                          return item['batch_freight_pending'] == true &&
                              (item['shipping_method'] ?? 'sea') != expected;
                        });
                      });
                    }),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    mode == 'sea'
                        ? 'Sea: stock freight is allocated by CBM. Preorders are charged CBM plus packing weight. Stock packing was paid at intake and will not be charged twice.'
                        : 'Air: stock and preorder freight are allocated by true weight (kg). Air has no packing-weight charge.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(controller: notes, decoration: const InputDecoration(labelText: 'Notes (optional)')),
                  const SizedBox(height: 18),
                  Text('Select packed orders (${selectedPackingOrders.length} selected)', style: const TextStyle(fontWeight: FontWeight.bold)),
                  const Text('Selecting a packing order automatically includes every stock intake and preorder sale inside it. The complete manifest travels together.', style: TextStyle(color: Colors.grey, fontSize: 12)),
                  const SizedBox(height: 6),
                  if (allPackingOrders.isEmpty)
                    const Text('No packed orders are available.', style: TextStyle(color: Colors.grey))
                  else
                    Container(
                      constraints: const BoxConstraints(maxHeight: 190),
                      decoration: BoxDecoration(border: Border.all(color: Theme.of(context).dividerColor), borderRadius: BorderRadius.circular(10)),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: allPackingOrders.length,
                        itemBuilder: (_, index) {
                          final order = allPackingOrders[index];
                          final orderId = order['id'] as int;
                          final orderPurchases = (order['purchases'] as List? ?? []).map((raw) => Map<String, dynamic>.from(raw as Map)).toList();
                          final orderSales = (order['sales'] as List? ?? []).map((raw) => Map<String, dynamic>.from(raw as Map)).toList();
                          final orderMode = order['transport_mode']?.toString();
                          final expected = mode == 'sea' ? 'sea' : mode == 'air_express' ? 'express' : 'normal';
                          final compatible = orderMode == expected;
                          return CheckboxListTile(
                            dense: true,
                            value: selectedPackingOrders.contains(orderId),
                            onChanged: compatible ? (checked) => setDialogState(() {
                              if (checked == true) {
                                selectedPackingOrders.add(orderId);
                                selectedPurchases.addAll(orderPurchases.map((row) => row['id'] as int));
                                selected.addAll(orderSales.map((row) => row['id'] as int));
                              } else {
                                selectedPackingOrders.remove(orderId);
                                for (final row in orderPurchases) { selectedPurchases.remove(row['id']); }
                                for (final row in orderSales) { selected.remove(row['id']); }
                              }
                            }) : null,
                            title: Text('${order['reference']} • ${order['name']}'),
                            subtitle: Text('${orderMode == 'sea' ? 'Sea' : orderMode == 'normal' ? 'Normal Air' : orderMode == 'express' ? 'Express Air' : 'Mixed'} • ${orderPurchases.length} stock intakes • ${orderSales.length} preorder sales'),
                            controlAffinity: ListTileControlAffinity.leading,
                            contentPadding: EdgeInsets.zero,
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 18),
                  Text('Select individual stock intakes (${selectedPurchases.length} selected)', style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  if (allPurchases.isEmpty)
                    const Text('No eligible unassigned stock intakes.', style: TextStyle(color: Colors.grey))
                  else
                    Container(
                      constraints: const BoxConstraints(maxHeight: 220),
                      decoration: BoxDecoration(border: Border.all(color: Theme.of(context).dividerColor), borderRadius: BorderRadius.circular(10)),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: allPurchases.length,
                        itemBuilder: (_, index) {
                          final purchase = allPurchases[index];
                          final id = purchase['id'] as int;
                          final checked = selectedPurchases.contains(id);
                          final items = purchase['items'] as List? ?? const [];
                          final isAir = mode == 'air' || mode == 'air_express';
                          final expectedIntakeMode = mode == 'sea'
                              ? 'sea'
                              : mode == 'air_express' ? 'express' : 'normal';
                          final pendingItems = items.where((raw) =>
                              (raw as Map)['batch_freight_pending'] == true);
                          final compatible = pendingItems.every((raw) =>
                              ((raw as Map)['shipping_method'] ?? 'sea') == expectedIntakeMode);
                          final measure = items.fold<double>(0, (sum, raw) {
                            final item = raw as Map;
                            final value = isAir
                                ? (item['shipping_weight_kg'] as num? ?? 0)
                                : (item['shipping_cbm'] as num? ?? 0);
                            return sum + value.toDouble();
                          });
                          final measureLabel = isAir
                              ? '${measure.toStringAsFixed(3)} kg true weight'
                              : '${measure.toStringAsFixed(4)} CBM';
                          final modeHelp = compatible
                              ? '${purchase['status']} • ${items.length} product lines • $measureLabel'
                              : 'Intake mode mismatch • use ${expectedIntakeMode == 'sea' ? 'Sea' : expectedIntakeMode == 'express' ? 'Express Air' : 'Normal Air'} batch';
                          return CheckboxListTile(
                            dense: true,
                            value: checked,
                            onChanged: compatible ? (value) => setDialogState(() {
                              if (value == true) { selectedPurchases.add(id); } else { selectedPurchases.remove(id); }
                            }) : null,
                            title: Text('${purchase['reference']} • ${purchase['supplier_name']}'),
                            subtitle: Text(modeHelp),
                            controlAffinity: ListTileControlAffinity.leading,
                            contentPadding: EdgeInsets.zero,
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 18),
                  Text('Select preorder sales (${selected.length} selected)', style: const TextStyle(fontWeight: FontWeight.bold)),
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
                        itemId, () => TextEditingController(text: '0'),
                      );
                      final usableController = usableSpaceControllers.putIfAbsent(itemId, () => TextEditingController());
                      final reasonController = discountReasonControllers.putIfAbsent(itemId, () => TextEditingController());
                      final discount = double.tryParse(controller.text.trim()) ?? 0;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Column(
                          children: [
                            TextField(
                              controller: controller,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              onChanged: (_) => setDialogState(() {}),
                              decoration: InputDecoration(
                                labelText: '${item['order_id']} • ${item['product_name']} discount',
                                suffixText: '%',
                                helperText: '0% (no discount) or 10% to 40%',
                              ),
                            ),
                            if (discount > 0) ...[
                              const SizedBox(height: 8),
                              TextField(
                                controller: usableController,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                onChanged: (_) => setDialogState(() {}),
                                decoration: const InputDecoration(
                                  labelText: 'Verified usable interior/packed space',
                                  suffixText: '%',
                                  helperText: 'Must be at least 20%.',
                                ),
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                controller: reasonController,
                                minLines: 2,
                                maxLines: 3,
                                maxLength: 500,
                                onChanged: (_) => setDialogState(() {}),
                                decoration: const InputDecoration(
                                  labelText: 'Approval reason',
                                  helperText: 'Explain why this item qualifies (10–500 characters).',
                                ),
                              ),
                            ],
                          ],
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
              onPressed: name.text.trim().isNotEmpty &&
                  (selected.isNotEmpty || selectedPurchases.isNotEmpty) && discountsValid()
                  ? () => Navigator.pop(dialogContext, true)
                  : null,
              child: Text('Create & lock manifest (${selected.length + selectedPurchases.length})'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) {
      for (final controller in [...discountControllers.values, ...usableSpaceControllers.values, ...discountReasonControllers.values]) {
        controller.dispose();
      }
      return;
    }

    final sharedSpaceDiscounts = <String, String>{
      for (final item in selectedEligibleLines())
        '${item['id']}': discountControllers[item['id']]!.text.trim(),
    };
    final sharedSpaceUsableSpace = <String, String>{
      for (final item in selectedEligibleLines())
        '${item['id']}': usableSpaceControllers[item['id']]?.text.trim() ?? '0',
    };
    final sharedSpaceDiscountReasons = <String, String>{
      for (final item in selectedEligibleLines())
        '${item['id']}': discountReasonControllers[item['id']]?.text.trim() ?? '',
    };
    for (final controller in [...discountControllers.values, ...usableSpaceControllers.values, ...discountReasonControllers.values]) {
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
        'purchase_ids': selectedPurchases.toList(),
        'packing_order_ids': selectedPackingOrders.toList(),
        'shared_space_discounts': sharedSpaceDiscounts,
        'shared_space_usable_space': sharedSpaceUsableSpace,
        'shared_space_discount_reasons': sharedSpaceDiscountReasons,
      });
      await load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Shipment batch created. Its stock and preorder manifest is now locked.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    }
  }

  Future<void> manageBatch(Map<String, dynamic> batch) async {
    final allSales = await widget.api.sales();
    if (!mounted) return;
    final saleIds = List<int>.from((batch['sale_ids'] as List? ?? const []).map((x) => x is int ? x : int.parse('${x}')));
    final assigned = allSales.where((sale) => sale['id'] is int && saleIds.contains(sale['id'] as int)).toList();
    final stockPurchases = (batch['stock_purchases'] as List? ?? [])
        .map((row) => Map<String, dynamic>.from(row as Map)).toList();
    final inTransit = batch['status'] == 'In Transit';
    final arrived = batch['status'] == 'Arrived - Awaiting Shipping Payment';
    final createdAt = DateTime.tryParse('${batch['created_at'] ?? ''}')?.toLocal();
    final mode = batch['transport_mode']?.toString() ?? 'sea';
    final reminderDays = mode == 'air_express' ? 5 : mode == 'air' ? 10 : 45;
    final hasCustomerPreorders = batch.containsKey('has_customer_preorders')
        ? batch['has_customer_preorders'] == true
        : (batch['sale_ids'] as List? ?? const []).isNotEmpty;
    final serverRemindAt = DateTime.tryParse(
      '${batch['reminder_available_at'] ?? ''}',
    )?.toLocal();
    final remindAt = hasCustomerPreorders
        ? serverRemindAt ?? createdAt?.add(Duration(days: reminderDays))
        : null;
    final reminderDue = hasCustomerPreorders && inTransit && remindAt != null &&
        !DateTime.now().isBefore(remindAt);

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
              if (inTransit && hasCustomerPreorders) ...[
                FilledButton.icon(
                  onPressed: reminderDue ? () => notifyBatchPaymentReminders(sheetContext, batch['id'] as int) : null,
                  icon: const Icon(Icons.notifications_active_outlined),
                  label: Text(reminderDue ? 'Remind customers of shipping cost' : remindAt == null ? 'Shipping reminder unavailable' : 'Reminder available ${MaterialLocalizations.of(sheetContext).formatMediumDate(remindAt)}'),
                ),
                const SizedBox(height: 6),
                Text('The $reminderDays-day ${mode == 'sea' ? 'Sea' : mode == 'air_express' ? 'Express Air' : 'Normal Air'} reminder uses estimated shipping cost and groups matching phone numbers within this batch only.', style: const TextStyle(color: Colors.grey, fontSize: 12)),
              ],
              if (arrived && hasCustomerPreorders) ...[
                FilledButton.icon(
                  onPressed: () => notifyBatchCustomers(sheetContext, batch['id'] as int),
                  icon: const Icon(Icons.chat_outlined),
                  label: const Text('Notify customers of arrival'),
                ),
                const SizedBox(height: 6),
                const Text('Arrival messages use the actual shipping cost calculated for this batch.', style: TextStyle(color: Colors.grey, fontSize: 12)),
              ],
              const Divider(height: 28),
              Text('Stock intakes in this batch (${stockPurchases.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              if (stockPurchases.isEmpty) const Text('No stock intakes are assigned.')
              else ...stockPurchases.map((purchase) => Card(child: ListTile(
                leading: const Icon(Icons.inventory_2_outlined),
                title: Text('${purchase['reference']} • ${purchase['supplier_name']}'),
                subtitle: Text(
                  '${purchase['item_count']} product lines • ' +
                  (batch['transport_mode'] == 'air' || batch['transport_mode'] == 'air_express'
                      ? '${(purchase['total_true_weight_kg'] as num? ?? 0).toStringAsFixed(3)} kg true weight • '
                      : '${(purchase['total_cbm'] as num? ?? 0).toStringAsFixed(4)} CBM • ') +
                  ((purchase['pending_freight'] ?? purchase['pending_cbm_freight']) == true
                      ? (batch['transport_mode'] == 'air' || batch['transport_mode'] == 'air_express'
                          ? 'True-weight Air freight pending'
                          : 'CBM Sea freight pending')
                      : (batch['transport_mode'] == 'air' || batch['transport_mode'] == 'air_express'
                          ? 'True-weight Air freight ₦${_money(purchase['freight_cost'] ?? purchase['cbm_freight_cost'])}'
                          : 'CBM Sea freight ₦${_money(purchase['freight_cost'] ?? purchase['cbm_freight_cost'])}')),
                ),
              ))),
              const Divider(height: 28),
              Text('Preorder sales in this batch (${assigned.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              if (assigned.isEmpty) const Text('No sales are assigned to this batch.')
              else ...assigned.map((raw) {
                final sale = Map<String, dynamic>.from(raw as Map);
                final settled = sale['shipping_payment_settled'] == true;
                final cost = sale['actual_shipping_cost'];
                final isAirBatch = sale['batch_transport_mode'] == 'air' || sale['batch_transport_mode'] == 'air_express';
                final discount = sale['shipping_discount_amount'] as num? ?? 0;
                final shippingSummary = arrived && cost != null
                    ? (isAirBatch
                        ? 'True-weight Air freight ₦${_money(sale['actual_shipping_volume_cost'])}'
                        : 'CBM freight ₦${_money(sale['actual_shipping_volume_cost'])} + Sea packing ₦${_money(sale['actual_shipping_weight_cost'])}')
                      + (discount > 0 ? ' − shared-space discount ₦${_money(discount)}' : '')
                      + ' = final ₦${_money(cost)} • ${settled ? 'Settled' : 'Pending'}'
                    : '${sale['customer_phone'] ?? 'No phone'} • ${sale['customer_state'] ?? 'No state'}';
                return Card(child: ListTile(
                  title: Text('${sale['order_id'] ?? sale['id']} • ${sale['customer_name'] ?? 'Customer'}'),
                  subtitle: Text(shippingSummary),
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
          '(Sea: CBM × the Sea rate, plus true-weight packing. Normal Air: '
          'true kg × Normal Air rate. Express Air: true kg × Express Air rate. '
          'Air has no packing charge. '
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
          'This clears preorder arrival freight and reverses the mode-specific stock freight, returning it to pending. It is only allowed before shipping is settled, stock is consumed or a delivery is assigned.',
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
                      '${n['estimated_shipping_volume'] != null && n['estimated_shipping_weight'] != null ? ((n['transport_mode'] == 'air' || n['transport_mode'] == 'air_express') ? ' • True-weight Air freight NGN ${_money(n['estimated_shipping_volume'])}' : ' • CBM freight NGN ${_money(n['estimated_shipping_volume'])} + Sea packing NGN ${_money(n['estimated_shipping_weight'])}') : ''}'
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
                  final stockCount =
                      (batch['stock_purchase_ids'] as List?)?.length ??
                      (batch['stock_purchases'] as List?)?.length ?? 0;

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
                                Text('• $saleCount preorder • $stockCount stock intakes', style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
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


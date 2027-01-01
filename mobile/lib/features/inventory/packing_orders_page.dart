import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../core/network_errors.dart';
import '../../data/api_client.dart';

class PackingOrdersPage extends StatefulWidget {
  const PackingOrdersPage({super.key, required this.api});
  final ApiClient api;

  @override
  State<PackingOrdersPage> createState() => _PackingOrdersPageState();
}

class _PackingOrdersPageState extends State<PackingOrdersPage> {
  final _uuid = const Uuid();
  late Future<Map<String, dynamic>> _future;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<Map<String, dynamic>> _load() async {
    final values = await Future.wait<dynamic>([widget.api.packingOrders(), widget.api.stockPurchases(), widget.api.preorderSales()]);
    return {'packing_orders': values[0]['packing_orders'] ?? [], 'purchases': values[1]['purchases'] ?? [], 'sales': values[2]};
  }

  Future<void> _reload() async {
    final next = _load();
    setState(() => _future = next);
    await next;
  }

  Future<void> _create(List<Map<String, dynamic>> purchases, List<Map<String, dynamic>> sales) async {
    final name = TextEditingController(text: 'Stock packing order');
    final selected = <int>{};
    final selectedSales = <int>{};
    final result = await showDialog<Map<String, List<int>>>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Create packing order'),
        content: SizedBox(
          width: 460, height: 420,
          child: Column(children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Packing order name')),
            const SizedBox(height: 10),
            const Align(alignment: Alignment.centerLeft, child: Text('Stock intakes — select at least two')),
            Expanded(child: ListView(children: [
              ...purchases.map((purchase) {
                final id = (purchase['id'] as num).toInt();
                final checked = selected.contains(id);
                final items = (purchase['items'] as List? ?? []);
                final count = items.fold<int>(0, (sum, row) => sum + ((row['quantity_ordered'] as num?)?.toInt() ?? 0));
                return CheckboxListTile(
                  value: checked, controlAffinity: ListTileControlAffinity.leading,
                  title: Text('${purchase['reference']} • ${purchase['supplier_name']}'),
                  subtitle: Text('$count units • ${purchase['status']}'),
                  onChanged: (value) => setDialog(() {
                    if (value == true) { selected.add(id); } else { selected.remove(id); }
                  }),
                );
              }),
              if (sales.isNotEmpty) ...[
                const Divider(),
                const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Preorder sales — optional', style: TextStyle(fontWeight: FontWeight.w800))),
                ...sales.map((sale) {
                  final id = (sale['id'] as num).toInt();
                  final checked = selectedSales.contains(id);
                  return CheckboxListTile(
                    value: checked, controlAffinity: ListTileControlAffinity.leading,
                    title: Text('${sale['order_id']} • ${sale['customer_name']}'),
                    subtitle: Text('${sale['items'] is List ? (sale['items'] as List).length : 0} products • ${sale['order_status'] ?? sale['status'] ?? 'Preorder'}'),
                    onChanged: (value) => setDialog(() {
                      if (value == true) { selectedSales.add(id); } else { selectedSales.remove(id); }
                    }),
                  );
                }),
              ],
            ])),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(
            onPressed: selected.length < 2 || name.text.trim().isEmpty ? null : () => Navigator.pop(dialog, {'purchase_ids': selected.toList(), 'sale_ids': selectedSales.toList()}),
            child: const Text('Create'),
          ),
        ],
      )),
    );
    if (result == null) return;

    // A packing order is one physical shipment mode. Detect outlier intakes
    // before creation and require the handler to approve any correction.
    final selectedIds = result['purchase_ids'] ?? <int>[];
    var finalPurchaseIds = List<int>.from(selectedIds);
    final selectedPurchases = purchases.where((row) => selectedIds.contains((row['id'] as num).toInt())).toList();
    String? modeOf(Map<String, dynamic> purchase) {
      final items = (purchase['items'] as List? ?? []);
      final modes = <String>{};
      for (final raw in items) {
        final rawMode = (raw as Map)['shipping_method']?.toString().toLowerCase() ?? 'sea';
        modes.add(switch (rawMode) {
          'normal_air' || 'air' => 'normal',
          'express_air' => 'express',
          _ => rawMode,
        });
      }
      return modes.length == 1 ? modes.first : null;
    }

    final modeCounts = <String, int>{};
    for (final purchase in selectedPurchases) {
      final mode = modeOf(purchase);
      if (mode != null) modeCounts[mode] = (modeCounts[mode] ?? 0) + 1;
    }
    if (modeCounts.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Shipment modes need review'),
          content: const Text('The selected intakes do not establish a majority shipment mode. Check the off-platform records and correct the intake modes or place different-mode intakes in separate packing orders.'),
          actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Okay'))],
        ),
      );
      return;
    }
    if (modeCounts.isNotEmpty) {
      final rankedModes = modeCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      final hasMajority = rankedModes[0].value * 2 > selectedPurchases.length &&
          (rankedModes.length == 1 || rankedModes[0].value > rankedModes[1].value);
      if (!hasMajority) {
        await showDialog<void>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: const Text('No shipment-mode majority'),
            content: const Text('The selected stock intakes are split across transport modes, so there is no safe majority to apply. Check your off-platform records and move the intake(s) intended for another mode into a separate packing order.'),
            actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Okay'))],
          ),
        );
        return;
      }
      final majority = rankedModes.first.key;
      final outliers = selectedPurchases.where((purchase) => modeOf(purchase) != majority).toList();
      if (outliers.isNotEmpty) {
        final modeAction = await showDialog<String>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: const Text('Mixed shipment modes detected'),
            content: Text(
              'Majority mode: ${majority == 'sea' ? 'Sea' : majority == 'normal' ? 'Normal Air' : 'Express Air'}.\n\n'
              'Outlier intakes:\n${outliers.map((p) => '• ${p['reference']}').join('\n')}\n\n'
              'Only force these intakes to the majority mode if your off-platform records confirm the difference was a data-entry error. Otherwise, keep them out and create a separate packing order.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialog, 'cancel'), child: const Text('Cancel')),
              OutlinedButton(onPressed: () => Navigator.pop(dialog, 'separate'), child: const Text('Keep outlier separate')),
              FilledButton(onPressed: () => Navigator.pop(dialog, 'force'), child: const Text('Force to majority mode')),
            ],
          ),
        );
        if (modeAction == null || modeAction == 'cancel') return;
        if (modeAction == 'separate') {
          // Build the majority-mode order now; leave outliers unassigned so the
          // handler can place them in another order after checking records.
          finalPurchaseIds = selectedPurchases
              .where((purchase) => modeOf(purchase) == majority)
              .map((purchase) => (purchase['id'] as num).toInt())
              .toList();
        } else {
          await _perform(() async {
            for (final purchase in outliers) {
              await widget.api.forceStockPurchaseMode(
              (purchase['id'] as num).toInt(),
              {
                'operation_id': _uuid.v4(),
                'target_mode': majority,
                'peer_purchase_ids': selectedIds,
                'confirm_majority_mode': true,
                },
              );
            }
          });
        }
      }
    }

    if (!mounted) return;
    await _perform(() async {
      await widget.api.createPackingOrder({'operation_id': _uuid.v4(), 'name': name.text.trim(), 'purchase_ids': finalPurchaseIds, 'sale_ids': result['sale_ids']});
    });
  }

  Future<void> _perform(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      await _reload();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Packing order updated.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(error))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Packing orders'), actions: [IconButton(onPressed: _reload, icon: const Icon(Icons.refresh_rounded))]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : () async {
          final snapshot = await _future;
          final assigned = <int>{};
          final assignedSales = <int>{};
          for (final order in (snapshot['packing_orders'] as List? ?? [])) {
            for (final purchase in (order['purchases'] as List? ?? [])) {
              assigned.add((purchase['id'] as num).toInt());
            }
            for (final sale in (order['sales'] as List? ?? [])) {
              assignedSales.add((sale['id'] as num).toInt());
            }
          }
          final available = (snapshot['purchases'] as List? ?? [])
              .map((row) => Map<String, dynamic>.from(row as Map))
              .where((row) => row['is_in_packing_order'] != true && !assigned.contains((row['id'] as num).toInt()) && row['shipment_batch_id'] == null && row['status'] != 'cancelled')
              .toList();
          final availableSales = (snapshot['sales'] as List? ?? [])
              .map((row) => Map<String, dynamic>.from(row as Map))
              .where((row) => row['sale_type'] == 'preorder' &&
                  row['batch_id'] == null &&
                  row['order_status'] != 'Cancelled' &&
                  row['shipping_payment_settled'] != true &&
                  row['delivery_id'] == null &&
                  !assignedSales.contains((row['id'] as num).toInt()))
              .toList();
          if (!mounted) return;
          if (available.length < 2) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('You need at least two unassigned stock intakes.')));
            return;
          }
          await _create(available, availableSales);
        },
        icon: const Icon(Icons.inventory_2_outlined), label: const Text('Merge stock intakes'),
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text(userFacingError(snapshot.error!)));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final orders = (snapshot.data!['packing_orders'] as List? ?? []);
          if (orders.isEmpty) {
            return const Center(child: Padding(
              padding: EdgeInsets.all(28),
              child: Text('No packing orders yet. Merge two or more supplier stock intakes to create a shared packing order.', textAlign: TextAlign.center),
            ));
          }
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 90),
              children: orders.map((raw) {
                final order = Map<String, dynamic>.from(raw as Map);
                final members = (order['purchases'] as List? ?? []);
                final expenses = (order['expenses'] as List? ?? []);
                final sales = (order['sales'] as List? ?? []);
                final modeLabel = order['transport_mode'] == 'sea'
                    ? 'Sea'
                    : order['transport_mode'] == 'normal'
                        ? 'Normal Air'
                        : order['transport_mode'] == 'express'
                            ? 'Express Air'
                            : 'Mixed / needs review';
                return Card(child: ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.inventory_2_outlined)),
                  title: Text('${order['reference']} • ${order['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text('$modeLabel • ${members.length} stock intakes • ${sales.length} preorder sales • ${expenses.length} shared expenses • ${order['status']}'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    await Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => _PackingOrderDetailPage(api: widget.api, orderId: (order['id'] as num).toInt()),
                    ));
                    await _reload();
                  },
                ));
              }).toList(),
            ),
          );
        },
      ),
    );
  }
}

class _PackingOrderDetailPage extends StatefulWidget {
  const _PackingOrderDetailPage({required this.api, required this.orderId});
  final ApiClient api;
  final int orderId;

  @override
  State<_PackingOrderDetailPage> createState() => _PackingOrderDetailPageState();
}

class _PackingOrderDetailPageState extends State<_PackingOrderDetailPage> {
  final _uuid = const Uuid();
  late Future<Map<String, dynamic>> _future;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _future = widget.api.packingOrder(widget.orderId);
  }

  Future<void> _reload() async {
    final next = widget.api.packingOrder(widget.orderId);
    setState(() => _future = next);
    await next;
  }


  Future<void> _payment(Map<String, dynamic> order) async {
    final purchases = (order['purchases'] as List? ?? [])
        .map((raw) => Map<String, dynamic>.from(raw as Map)).toList();
    final outstanding = purchases.fold<double>(0, (sum, row) =>
      sum + (double.tryParse(row['supplier_balance_ngn']?.toString() ?? '') ?? 0));
    if (outstanding <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('All supplier balances in this packing order are settled.')),
      );
      return;
    }
    final amount = TextEditingController(text: outstanding.toStringAsFixed(2));
    final reference = TextEditingController();
    final note = TextEditingController();
    String method = 'bank_transfer';
    String funding = 'business';
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Settle packing-order suppliers'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Combined outstanding supplier balance: ₦${outstanding.toStringAsFixed(2)}'),
          const SizedBox(height: 8),
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'One total payment (₦)')),
          DropdownButtonFormField<String>(
            value: method, decoration: const InputDecoration(labelText: 'Payment method'),
            items: const [
              DropdownMenuItem(value: 'bank_transfer', child: Text('Bank transfer')),
              DropdownMenuItem(value: 'pos', child: Text('POS')),
              DropdownMenuItem(value: 'cash', child: Text('Cash')),
              DropdownMenuItem(value: 'ussd', child: Text('USSD')),
              DropdownMenuItem(value: 'other', child: Text('Other')),
            ],
            onChanged: (value) => setDialog(() => method = value ?? method),
          ),
          DropdownButtonFormField<String>(
            value: funding, decoration: const InputDecoration(labelText: 'Paid by'),
            items: const [
              DropdownMenuItem(value: 'business', child: Text('Company')),
              DropdownMenuItem(value: 'other', child: Text('Other funding')),
            ],
            onChanged: (value) => setDialog(() => funding = value ?? funding),
          ),
          TextField(controller: reference, decoration: const InputDecoration(labelText: 'Transaction reference (optional)')),
          TextField(controller: note, decoration: const InputDecoration(labelText: 'Note (optional)')),
          const SizedBox(height: 8),
          const Text('The amount will be distributed proportionally across the outstanding balances of every supplier. Each allocation remains recorded against its original stock intake.', style: TextStyle(fontSize: 12)),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: (double.tryParse(amount.text.trim()) ?? 0) <= 0 ||
                (double.tryParse(amount.text.trim()) ?? 0) > outstanding
                ? null : () => Navigator.pop(dialog, true),
            child: const Text('Record consolidated payment'),
          ),
        ],
      )),
    );
    if (ok != true) return;
    await _perform(() async {
      await widget.api.recordPackingOrderPayment(widget.orderId, {
        'operation_id': _uuid.v4(),
        'amount_ngn': amount.text.trim(),
        'payment_method': method,
        'funding_source': funding,
        'transaction_reference': reference.text.trim(),
        'note': note.text.trim(),
        'paid_at': DateTime.now().toIso8601String(),
      });
    });
  }

  Future<void> _expense() async {
    final orderSnapshot = await _future;
    final mode = (orderSnapshot['transport_mode'] ?? 'sea').toString();
    final basis = mode == 'sea' ? 'cbm' : 'weight';
    final hasPreorders = (orderSnapshot['sales'] as List? ?? []).isNotEmpty;
    final amount = TextEditingController();
    final description = TextEditingController(text: 'Shared packing expense');
    String funding = 'business';
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Add shared packing expense'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: description, decoration: const InputDecoration(labelText: 'Description')),
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setDialog(() {}), decoration: const InputDecoration(labelText: 'Total amount (₦)')),
          Align(
            alignment: Alignment.centerLeft,
            child: Text('Automatically allocated by ${basis == 'cbm' ? 'CBM' : 'true weight (kg)'} across stock and preorder contents.'),
          ),
          if (!hasPreorders)
            DropdownButtonFormField<String>(
              value: funding, decoration: const InputDecoration(labelText: 'Paid by'),
              items: const [
                DropdownMenuItem(value: 'business', child: Text('Company')),
                DropdownMenuItem(value: 'other', child: Text('Other')),
              ],
              onChanged: (value) => setDialog(() => funding = value ?? funding),
            )
          else
            const Align(alignment: Alignment.centerLeft, child: Text('Company-funded: the preorder share will be recovered through each customer’s shipping settlement.')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(
            onPressed: amount.text.trim().isEmpty || (double.tryParse(amount.text.trim()) ?? 0) <= 0 ? null : () => Navigator.pop(dialog, {
              'amount_ngn': amount.text.trim(), 'description': description.text.trim(),
              'allocation_basis': basis, 'funding_source': hasPreorders ? 'business' : funding,
            }),
            child: const Text('Allocate cost'),
          ),
        ],
      )),
    );
    if (values == null) return;
    await _perform(() async {
      await widget.api.recordPackingOrderExpense(widget.orderId, {
        ...values, 'operation_id': _uuid.v4(), 'paid_at': DateTime.now().toIso8601String(),
      });
    });
  }

  Future<void> _removePurchase(int purchaseId, String reference) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Remove stock intake?'),
        content: Text(
          'This will remove $reference from this draft packing order without deleting the stock intake. If it was genuinely intended for another transport mode, check your off-platform records first, then place it in a separate packing order.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Keep here')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Remove from order')),
        ],
      ),
    );
    if (confirmed != true) return;
    await _perform(() async {
      await widget.api.removePackingOrderPurchase(widget.orderId, purchaseId);
    });
  }

  Future<void> _markPacked() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Mark packing complete?'),
        content: const Text('This locks the packing order and its shared cost allocations. Check all included stock intakes and expenses first.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Confirm packed')),
        ],
      ),
    );
    if (confirmed != true) return;
    await _perform(() async {
      await widget.api.markPackingOrderPacked(widget.orderId, {'operation_id': _uuid.v4()});
    });
  }

  Future<void> _perform(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      await _reload();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Packing order updated.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(error))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Packing order'), actions: [IconButton(onPressed: _reload, icon: const Icon(Icons.refresh_rounded))]),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text(userFacingError(snapshot.error!)));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final order = snapshot.data!;
          final purchases = (order['purchases'] as List? ?? []);
          final expenses = (order['expenses'] as List? ?? []);
          final packed = order['status'] == 'packed';
          final mixedMode = order['transport_mode'] == 'mixed';
          return ListView(padding: const EdgeInsets.all(16), children: [
            Text('${order['reference']} • ${order['name']}', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
            Text('Status: ${order['status']} • Shipment mode: ${order['transport_mode']}'),
            if (mixedMode)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Text('This older packing order contains different shipment modes. Do not add expenses or mark it packed until the handler checks off-platform records and separates or corrects the outlier intake(s).',
                  style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w700)),
              ),
            const SizedBox(height: 14),
            const Text('Supplier payment summary', style: TextStyle(fontWeight: FontWeight.w900)),
            ...purchases.map((raw) {
              final purchase = raw as Map;
              return ListTile(
                dense: true, contentPadding: EdgeInsets.zero,
                title: Text('${purchase['reference']} • ${purchase['supplier_name']}'),
                subtitle: Text('Invoice ₦${purchase['supplier_invoice_ngn']} • Paid ₦${purchase['supplier_paid_ngn']}'),
                trailing: Text('Due ₦${purchase['supplier_balance_ngn']}', style: const TextStyle(fontWeight: FontWeight.w800)),
              );
            }),
            const SizedBox(height: 14),
            const Text('Included stock intakes', style: TextStyle(fontWeight: FontWeight.w900)),
            ...purchases.map((raw) {
              final purchase = raw as Map;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${purchase['reference']} • ${purchase['supplier_name']}'),
                subtitle: Text('${purchase['total_weight_kg']} kg • ${purchase['total_cbm']} CBM • ${purchase['item_count']} product lines'),
                trailing: !packed
                    ? IconButton(
                        tooltip: 'Remove from this packing order',
                        onPressed: _busy ? null : () => _removePurchase(
                          (purchase['id'] as num).toInt(),
                          purchase['reference'].toString(),
                        ),
                        icon: const Icon(Icons.remove_circle_outline),
                      )
                    : null,
              );
            }),
            if ((order['sales'] as List? ?? []).isNotEmpty) ...[
              const Divider(),
              const Text('Preorder sales packed together', style: TextStyle(fontWeight: FontWeight.w900)),
              ...((order['sales'] as List).map((raw) {
                final sale = raw as Map;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${sale['order_id']} • ${sale['customer_name']}'),
                  subtitle: Text('${sale['item_count']} product lines • ${sale['status']}'),
                );
              })),
              const Text('Carrier freight follows the existing shipment-batch rules. Any company-funded packing-order share is added separately to the customer's shipping fee at arrival.', style: TextStyle(fontSize: 12)),
            ],
            const Divider(),
            const Text('Shared packing-order expenses', style: TextStyle(fontWeight: FontWeight.w900)),
            if (expenses.isEmpty) const Text('No shared packing-order expenses recorded.'),
            ...expenses.map((raw) {
              final expense = raw as Map;
              final allocations = (expense['allocations'] as List? ?? []);
              return Card(child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(expense['description'].toString(), style: const TextStyle(fontWeight: FontWeight.w800)),
                  Text('₦${expense['amount_ngn']} • allocated by ${expense['allocation_basis']}'),
                  if (allocations.isEmpty)
                    const Text('Allocation pending until this packing order has one confirmed shipment mode.'),
                  ...allocations.map((entry) => Text(
                    entry['kind'] == 'preorder'
                        ? '  Preorder ${entry['order_id']} • ${entry['customer_name']} • ${entry['product_name']}: ₦${entry['amount_ngn']} (recoverable at shipping settlement)'
                        : '  Stock • ${entry['supplier_name']} • ${entry['product_name']}: ₦${entry['amount_ngn']}',
                  )),
                ]),
              ));
            }),
            if (!mixedMode && order['status'] != 'cancelled') ...[
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _payment(order),
                icon: const Icon(Icons.payments_outlined),
                label: const Text('Record one consolidated supplier payment'),
              ),
            ],
            if (!packed && !mixedMode) ...[
              const SizedBox(height: 14),
              OutlinedButton.icon(onPressed: _busy ? null : _expense, icon: const Icon(Icons.receipt_long_outlined), label: const Text('Add shared expense')),
              FilledButton.icon(onPressed: _busy || purchases.length < 2 ? null : _markPacked, icon: const Icon(Icons.check_circle_outline), label: const Text('Mark as packed')),
            ],
            if (_busy) const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator())),
          ]);
        },
      ),
    );
  }
}

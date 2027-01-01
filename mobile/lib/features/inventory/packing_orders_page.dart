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
    await _perform(() async {
      await widget.api.createPackingOrder({'operation_id': _uuid.v4(), 'name': name.text.trim(), 'purchase_ids': result['purchase_ids'], 'sale_ids': result['sale_ids']});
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
              .where((row) => !assigned.contains((row['id'] as num).toInt()) && row['status'] != 'cancelled')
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
                return Card(child: ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.inventory_2_outlined)),
                  title: Text('${order['reference']} • ${order['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text('${members.length} stock intakes • ${sales.length} preorder sales • ${expenses.length} shared expenses • ${order['status']}'),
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

  Future<void> _expense() async {
    final amount = TextEditingController();
    final description = TextEditingController(text: 'Shared packing expense');
    String basis = 'weight';
    String funding = 'business';
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Add shared packing expense'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: description, decoration: const InputDecoration(labelText: 'Description')),
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setDialog(() {}), decoration: const InputDecoration(labelText: 'Total amount (₦)')),
          DropdownButtonFormField<String>(
            value: basis, decoration: const InputDecoration(labelText: 'Share cost by'),
            items: const [
              DropdownMenuItem(value: 'weight', child: Text('Actual weight')),
              DropdownMenuItem(value: 'cbm', child: Text('CBM')),
              DropdownMenuItem(value: 'equal', child: Text('Equally per intake')),
            ],
            onChanged: (value) => setDialog(() => basis = value ?? basis),
          ),
          DropdownButtonFormField<String>(
            value: funding, decoration: const InputDecoration(labelText: 'Paid by'),
            items: const [
              DropdownMenuItem(value: 'business', child: Text('Company')),
              DropdownMenuItem(value: 'other', child: Text('Other')),
            ],
            onChanged: (value) => setDialog(() => funding = value ?? funding),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(
            onPressed: amount.text.trim().isEmpty || (double.tryParse(amount.text.trim()) ?? 0) <= 0 ? null : () => Navigator.pop(dialog, {
              'amount_ngn': amount.text.trim(), 'description': description.text.trim(),
              'allocation_basis': basis, 'funding_source': funding,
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
          return ListView(padding: const EdgeInsets.all(16), children: [
            Text('${order['reference']} • ${order['name']}', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
            Text('Status: ${order['status']}'),
            const SizedBox(height: 14),
            const Text('Included stock intakes', style: TextStyle(fontWeight: FontWeight.w900)),
            ...purchases.map((raw) {
              final purchase = raw as Map;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${purchase['reference']} • ${purchase['supplier_name']}'),
                subtitle: Text('${purchase['total_weight_kg']} kg • ${purchase['total_cbm']} CBM • ${purchase['item_count']} product lines'),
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
              const Text('Preorder freight remains calculated by the existing shipping-batch rules.', style: TextStyle(fontSize: 12)),
            ],
            const Divider(),
            const Text('Shared stock-intake packing expenses', style: TextStyle(fontWeight: FontWeight.w900)),
            if (expenses.isEmpty) const Text('No shared stock-intake packing expenses recorded.'),
            ...expenses.map((raw) {
              final expense = raw as Map;
              final allocations = (expense['allocations'] as List? ?? []);
              return Card(child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(expense['description'].toString(), style: const TextStyle(fontWeight: FontWeight.w800)),
                  Text('₦${expense['amount_ngn']} • allocated by ${expense['allocation_basis']}'),
                  ...allocations.map((entry) => Text('  ${entry['supplier_name']} • ${entry['product_name']}: ₦${entry['amount_ngn']}')),
                ]),
              ));
            }),
            if (!packed) ...[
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

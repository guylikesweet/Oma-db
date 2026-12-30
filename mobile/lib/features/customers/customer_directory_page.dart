import 'package:flutter/material.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/local_database.dart';
import 'customer_identity.dart';

class CustomerDirectoryPage extends StatefulWidget {
  const CustomerDirectoryPage({
    super.key,
    required this.api,
    required this.local,
  });

  final ApiClient api;
  final LocalDatabase local;

  @override
  State<CustomerDirectoryPage> createState() => _CustomerDirectoryPageState();
}

class _CustomerDirectoryPageState extends State<CustomerDirectoryPage> {
  final search = TextEditingController();
  List<Map<String, dynamic>> customers = [];
  bool busy = true;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (mounted) setState(() { busy = true; error = null; });
    List<dynamic> sales;
    List<dynamic> accounts = [];
    try {
      sales = await widget.api.sales();
      accounts = await widget.api.customers();
    } catch (e) {
      try {
        sales = await widget.local.cachedSales();
        error = 'Offline view — showing customers from saved sales. Account ledger requires a connection.';
      } catch (_) {
        if (mounted) setState(() { busy = false; error = userFacingError(e); });
        return;
      }
    }

    final grouped = <String, Map<String, dynamic>>{};
    for (final raw in accounts) {
      if (raw is! Map) continue;
      final account = Map<String, dynamic>.from(raw);
      final id = account['id'];
      grouped['id:' + id.toString()] = {
        ...account,
        'key': 'id:' + id.toString(),
        'orders': <Map<String, dynamic>>[],
      };
    }

    for (final raw in sales) {
      if (raw is! Map) continue;
      final sale = Map<String, dynamic>.from(raw);
      final name = (sale['customer_name'] ?? '').toString().trim();
      if (name.isEmpty) continue;
      final id = sale['customer_id'];
      final nameKey = name.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
      final key = id == null ? 'name:' + nameKey : 'id:' + id.toString();
      final customer = grouped.putIfAbsent(key, () => {
        'key': key, 'id': id, 'name': name,
        'phone': sale['customer_phone'] ?? '',
        'address': sale['customer_address'] ?? '',
        'city': sale['customer_city'] ?? '',
        'state': sale['customer_state'] ?? '',
        'deposit_total': 0, 'credit_granted_total': 0,
        'available_deposit': 0, 'amount_owed': 0,
        'ledger': <dynamic>[], 'orders': <Map<String, dynamic>>[],
      });
      (customer['orders'] as List<Map<String, dynamic>>).add(sale);
      for (final pair in {
        'name': name, 'phone': sale['customer_phone'] ?? '',
        'address': sale['customer_address'] ?? '',
        'city': sale['customer_city'] ?? '', 'state': sale['customer_state'] ?? '',
      }.entries) {
        final current = (customer[pair.key] ?? '').toString().trim();
        final incoming = (pair.value ?? '').toString().trim();
        if (current.isEmpty && incoming.isNotEmpty) customer[pair.key] = pair.value;
      }
    }

    final result = grouped.values.toList()
      ..sort((a, b) => (a['name'] as String).toLowerCase()
          .compareTo((b['name'] as String).toLowerCase()));
    if (mounted) setState(() { customers = result; busy = false; });
  }

  List<Map<String, dynamic>> get filtered {
    final q = search.text.trim().toLowerCase();
    if (q.isEmpty) return customers;
    return customers.where((customer) {
      return [
        customer['name'], customer['phone'], customer['city'],
        customer['state'], customer['address'],
      ].any((value) => '${value ?? ''}'.toLowerCase().contains(q));
    }).toList();
  }

  String _latestOrder(Map<String, dynamic> customer) {
    final orders = customer['orders'] as List<Map<String, dynamic>>;
    if (orders.isEmpty) return 'No order history';
    final latest = orders.first;
    return 'Latest order: ${latest['order_number'] ?? latest['sale_number'] ?? '#${latest['id'] ?? ''}'}';
  }

  Future<void> _addCustomer() async {
    final controllers = List.generate(5, (_) => TextEditingController());
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Add customer'),
        content: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: controllers[0], textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Customer name *')),
            TextField(controller: controllers[1], keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Phone / WhatsApp')),
            TextField(controller: controllers[2],
              decoration: const InputDecoration(labelText: 'Address')),
            TextField(controller: controllers[3],
              decoration: const InputDecoration(labelText: 'City')),
            TextField(controller: controllers[4],
              decoration: const InputDecoration(labelText: 'State')),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Save customer')),
        ],
      ),
    );
    if (result != true) {
      for (final controller in controllers) { controller.dispose(); }
      return;
    }
    if (controllers[0].text.trim().isEmpty) {
      for (final controller in controllers) { controller.dispose(); }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Customer name is required.')),
      );
      return;
    }
    try {
      await widget.api.createCustomer(
        name: controllers[0].text,
        phone: controllers[1].text,
        address: controllers[2].text,
        city: controllers[3].text,
        state: controllers[4].text,
      );
      await load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Customer account saved.')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(e))),
      );
    } finally {
      for (final controller in controllers) { controller.dispose(); }
    }
  }

  Future<void> _recordLedgerEntry(
    Map<String, dynamic> customer, String entryType,
  ) async {
    final customerId = customer['id'];
    if (customerId is! int) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This customer must have a saved sale before an account entry can be recorded.')),
      );
      return;
    }
    final amount = TextEditingController();
    final reference = TextEditingController();
    final notes = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(entryType == 'deposit' ? 'Record customer deposit' : 'Add company credit'),
        content: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(entryType == 'deposit'
              ? 'Record money received. This customer deposit is separate from Pay Small Small.'
              : 'Record an amount the company has allowed this customer to owe.'),
            TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Amount (₦)')),
            TextField(controller: reference, decoration: const InputDecoration(labelText: 'Reference (optional)')),
            TextField(controller: notes, maxLines: 2, decoration: const InputDecoration(labelText: 'Notes (optional)')),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Save entry')),
        ],
      ),
    );
    if (result != true) {
      amount.dispose(); reference.dispose(); notes.dispose();
      return;
    }
    final parsed = double.tryParse(amount.text.replaceAll(',', '').trim());
    if (parsed == null || !parsed.isFinite || parsed <= 0) {
      amount.dispose(); reference.dispose(); notes.dispose();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid positive amount.')),
      );
      return;
    }
    try {
      await widget.api.addCustomerLedgerEntry(
        customerId, entryType: entryType, amount: parsed,
        reference: reference.text, notes: notes.text,
      );
      await load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(entryType == 'deposit' ? 'Customer deposit recorded.' : 'Company credit recorded.')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(e))),
      );
    } finally {
      amount.dispose(); reference.dispose(); notes.dispose();
    }
  }

  void _showHistory(Map<String, dynamic> customer) {
    final orders = customer['orders'] as List<Map<String, dynamic>>;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * .68,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(customer['name'] as String,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 4),
                    Text((customer['phone'] ?? '').toString()),
                    Text(orders.length.toString() + ' recorded orders',
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 11)),
                    const SizedBox(height: 8),
                    Text('Deposits: ₦' + (customer['deposit_total'] ?? 0).toString() +
                      '  •  Company credit: ₦' + (customer['credit_granted_total'] ?? 0).toString(),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                    Text('Available deposit: ₦' + (customer['available_deposit'] ?? 0).toString() +
                      '  •  Amount owed: ₦' + (customer['amount_owed'] ?? 0).toString(),
                      style: TextStyle(color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.w800, fontSize: 12)),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, children: [
                      OutlinedButton.icon(
                        onPressed: () => _recordLedgerEntry(customer, 'deposit'),
                        icon: const Icon(Icons.savings_outlined),
                        label: const Text('Record deposit'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _recordLedgerEntry(customer, 'credit'),
                        icon: const Icon(Icons.credit_score_rounded),
                        label: const Text('Add company credit'),
                      ),
                    ]),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.separated(
                  itemCount: orders.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final order = orders[index];
                    final id = order['order_number'] ?? order['sale_number'] ?? '#${order['id'] ?? ''}';
                    final kind = order['sale_type'] == 'stock' ? 'Stock sale' : 'Preorder';
                    final status = order['order_status'] ?? order['payment_status'] ?? 'Recorded';
                    return ListTile(
                      leading: const Icon(Icons.receipt_long_rounded),
                      title: Text('$id', style: const TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: Text('$kind • $status'),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Customers'),
        actions: [
          IconButton(onPressed: _addCustomer, tooltip: 'Add customer',
            icon: const Icon(Icons.person_add_alt_1_rounded)),
          IconButton(onPressed: load, tooltip: 'Refresh customers',
            icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: TextField(
              controller: search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: 'Search name, phone or location',
                filled: true,
                fillColor: scheme.surfaceContainerLowest,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(error!, style: TextStyle(color: scheme.onSurfaceVariant,
                fontSize: 11)),
            ),
          Expanded(
            child: busy
                ? const Center(child: BrandLoader())
                : filtered.isEmpty
                    ? Center(child: Text(customers.isEmpty
                        ? 'Customers will appear as sales are recorded.'
                        : 'No customers match this search.'))
                    : RefreshIndicator(
                        onRefresh: load,
                        child: ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                          itemCount: filtered.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final customer = filtered[index];
                            final orders = customer['orders'] as List<Map<String, dynamic>>;
                            final location = [
                              customer['city'], customer['state'],
                            ].where((value) => value != null && '$value'.trim().isNotEmpty)
                              .join(', ');
                            return Card(
                              margin: EdgeInsets.zero,
                              child: ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 7),
                                leading: CircleAvatar(
                                  backgroundColor: scheme.primaryContainer,
                                  foregroundColor: scheme.onPrimaryContainer,
                                  child: Text((customer['name'] as String)[0].toUpperCase()),
                                ),
                                title: Text(customer['name'] as String,
                                  style: const TextStyle(fontWeight: FontWeight.w800)),
                                subtitle: Text([
                                  customer['phone'],
                                  if (location.isNotEmpty) location,
                                  _latestOrder(customer),
                                ].join(' • ')),
                                trailing: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text('${orders.length}',
                                      style: const TextStyle(fontWeight: FontWeight.w900,
                                        fontSize: 17)),
                                    Text('ORDERS', style: TextStyle(fontSize: 8,
                                      color: scheme.onSurfaceVariant,
                                      fontWeight: FontWeight.w800)),
                                  ],
                                ),
                                onTap: () => _showHistory(customer),
                              ),
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/local_database.dart';
import 'barcode_scanner_page.dart';

class StockIntakePage extends StatefulWidget {
  const StockIntakePage({super.key, required this.api});
  final ApiClient api;

  @override
  State<StockIntakePage> createState() => _StockIntakePageState();
}

class _StockIntakePageState extends State<StockIntakePage> {
  final _uuid = const Uuid();
  late Future<Map<String, dynamic>> _purchases;
  List<Map<String, dynamic>> _products = [];

  @override
  void initState() {
    super.initState();
    _purchases = _loadPurchases();
    _loadProducts();
  }

  Future<Map<String, dynamic>> _loadPurchases() async {
    try {
      final result = await widget.api.stockPurchases();
      final purchases = (result['purchases'] as List? ?? []);
      await LocalDatabase.instance.cacheStockPurchases(purchases);
      return result;
    } catch (_) {
      final cached = await LocalDatabase.instance.cachedStockPurchases();
      if (cached.isEmpty) rethrow;
      return {'purchases': cached, 'offline_cache': true};
    }
  }

  Future<int?> _scanProductId(List<Map<String, dynamic>> products) async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const BarcodeScannerPage()),
    );
    if (!mounted || code == null || code.trim().isEmpty) return null;
    final normalized = code.trim().toLowerCase();
    for (final product in products) {
      final barcode = (product['barcode'] ?? '').toString().trim().toLowerCase();
      final sku = (product['sku'] ?? '').toString().trim().toLowerCase();
      if (normalized == barcode || normalized == sku) {
        return product['id'] as int?;
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('No product matches scanned code "$code".')),
    );
    return null;
  }

  Future<void> _loadProducts() async {
    try {
      final result = await widget.api.products(limit: 500);
      _products = result.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _reload() async {
    final next = _loadPurchases();
    setState(() => _purchases = next);
    await next;
  }

  Future<void> _newPurchase() async {
    if (_products.isEmpty) await _loadProducts();
    if (!mounted) return;
    if (_products.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add a catalogue product first.')),
      );
      return;
    }
    final supplier = TextEditingController();
    final supplierPhone = TextEditingController();
    final purchaseDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final exchange = TextEditingController(text: '1');
    final capital = TextEditingController(text: '0');
    final itemDrafts = <_StockItemDraft>[
      _StockItemDraft(_products.first['id'] as int),
    ];
    String currency = 'CNY';
    String storageMode = 'actual';
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: const Text('New stock purchase'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: supplier, decoration: const InputDecoration(labelText: 'Supplier')),
                  TextField(controller: supplierPhone, decoration: const InputDecoration(labelText: 'Supplier phone')),
                  TextField(controller: purchaseDate, decoration: const InputDecoration(labelText: 'Purchase date (YYYY-MM-DD)')),
                  DropdownButtonFormField<String>(
                    value: currency,
                    decoration: const InputDecoration(labelText: 'Currency'),
                    items: const [
                      DropdownMenuItem(value: 'CNY', child: Text('CNY')),
                      DropdownMenuItem(value: 'NGN', child: Text('NGN')),
                      DropdownMenuItem(value: 'USD', child: Text('USD')),
                    ],
                    onChanged: (v) => setDialog(() => currency = v ?? 'CNY'),
                  ),
                  TextField(controller: exchange, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Exchange rate (₦)')),
                  TextField(
                    controller: capital,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      TextInputFormatter.withFunction((oldValue, newValue) {
                        final text = newValue.text;
                        if (text.isEmpty) return newValue;
                        final parts = text.split('.');
                        final value = double.tryParse(text);
                        if (value == null || value > 9999.9999 ||
                            parts.length > 2 || parts.first.length > 4 ||
                            (parts.length == 2 && parts.last.length > 4)) {
                          return oldValue;
                        }
                        return newValue;
                      }),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Annual capital rate (%)',
                      helperText: '0–9,999.9999%',
                    ),
                  ),
                  DropdownButtonFormField<String>(
                    value: storageMode,
                    decoration: const InputDecoration(labelText: 'Storage method'),
                    items: const [
                      DropdownMenuItem(value: 'actual', child: Text('Actual invoice')),
                      DropdownMenuItem(value: 'rate', child: Text('CBM per day')),
                    ],
                    onChanged: (v) => setDialog(() => storageMode = v ?? 'actual'),
                  ),
                  const SizedBox(height: 14),
                  Row(children: [
                    const Expanded(child: Text('Products', style: TextStyle(fontWeight: FontWeight.w900))),
                    TextButton.icon(
                      onPressed: () => setDialog(() => itemDrafts.add(_StockItemDraft(_products.first['id'] as int))),
                      icon: const Icon(Icons.add, size: 17),
                      label: const Text('Add product'),
                    ),
                  ]),
                  ...itemDrafts.asMap().entries.map((entry) {
                    final index = entry.key;
                    final draft = entry.value;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(children: [
                          Row(children: [
                            Expanded(child: DropdownButtonFormField<int>(
                              value: draft.productId,
                              isExpanded: true,
                              decoration: InputDecoration(labelText: 'Product ' + (index + 1).toString()),
                              items: _products.map((p) => DropdownMenuItem<int>(
                                value: p['id'] as int,
                                child: Text(p['name'].toString(), overflow: TextOverflow.ellipsis),
                              )).toList(),
                              onChanged: (v) => setDialog(() => draft.productId = v ?? draft.productId),
                            )),
                            IconButton(
                              tooltip: 'Scan to select product',
                              onPressed: () async {
                                final id = await _scanProductId(_products);
                                if (id != null) setDialog(() => draft.productId = id);
                              },
                              icon: const Icon(Icons.document_scanner_outlined),
                            ),
                            if (itemDrafts.length > 1)
                              IconButton(
                                onPressed: () => setDialog(() => itemDrafts.removeAt(index)),
                                icon: const Icon(Icons.delete_outline_rounded),
                              ),
                          ]),
                          Row(children: [
                            Expanded(child: TextField(controller: draft.quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity'))),
                            const SizedBox(width: 8),
                            Expanded(child: TextField(controller: draft.unitCost, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Unit cost'))),
                          ]),
                          DropdownButtonFormField<String>(
                            value: draft.shippingMethod,
                            decoration: const InputDecoration(labelText: 'Shipping method'),
                            items: const [
                              DropdownMenuItem(value: 'sea', child: Text('Sea · CBM + packing')),
                              DropdownMenuItem(value: 'normal', child: Text('Normal Air · true kg')),
                              DropdownMenuItem(value: 'express', child: Text('Express Air · true kg')),
                            ],
                            onChanged: (v) => setDialog(() => draft.shippingMethod = v ?? 'sea'),
                          ),
                          const Align(
                            alignment: Alignment.centerLeft,
                            child: Text('Uses this product’s saved CBM and true weight. Air has no packing charge.',
                              style: TextStyle(fontSize: 11, color: Colors.grey)),
                          ),
                          if (storageMode == 'rate')
                            TextField(controller: draft.storageRate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Storage / CBM / day')),
                        ]),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Create')),
          ],
        ),
      ),
    );
    if (saved != true) return;
    try {
      await widget.api.createStockPurchase({
        'operation_id': _uuid.v4(),
        'supplier_name': supplier.text.trim(),
        'supplier_phone': supplierPhone.text.trim(),
        'purchase_date': purchaseDate.text.trim(),
        'currency': currency,
        'exchange_rate': exchange.text.trim(),
        'capital_rate_percent': capital.text.trim(),
        'storage_mode': storageMode,
        'items': itemDrafts.map((draft) => {
          'product_id': draft.productId,
          'quantity_ordered': int.parse(draft.quantity.text),
          'supplier_unit_cost': draft.unitCost.text.trim(),
          'shipping_method': draft.shippingMethod,
          'storage_rate_per_cbm_day': draft.storageRate.text.trim(),
        }).toList(),
      });
      await _reload();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(e))),
      );
    }
  }

  Future<void> _open(Map<String, dynamic> purchase) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _StockPurchaseDetails(
        api: widget.api,
        purchaseId: purchase['id'] as int,
        onChanged: _reload,
      ),
    );
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Stock intake'),
        actions: [
          IconButton(onPressed: _reload, icon: const Icon(Icons.refresh_rounded)),
          IconButton(onPressed: _newPurchase, tooltip: 'New purchase', icon: const Icon(Icons.add_box_rounded)),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newPurchase,
        icon: const Icon(Icons.add),
        label: const Text('New purchase'),
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _purchases,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.cloud_off_rounded, size: 40),
              const SizedBox(height: 10),
              const Text('Stock purchases unavailable', style: TextStyle(fontWeight: FontWeight.w800)),
              Text(userFacingError(snapshot.error!)),
              TextButton(onPressed: _reload, child: const Text('Retry')),
            ]),
          ));
          if (!snapshot.hasData) return const Center(child: BrandLoader());
          final rows = (snapshot.data!['purchases'] as List? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map)).toList();
          final offline = snapshot.data!['offline_cache'] == true;
          if (rows.isEmpty) return Center(child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.inventory_2_outlined, size: 54, color: scheme.primary),
              const SizedBox(height: 12),
              const Text('No stock purchases yet', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
              const Text('Create a purchase and update it as payments, costs and goods arrive.', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(onPressed: _newPurchase, icon: const Icon(Icons.add), label: const Text('New purchase')),
            ]),
          ));
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 90),
              children: [
                if (offline)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: Chip(avatar: Icon(Icons.cloud_off_outlined, size: 17), label: Text('Offline copy • read only')),
                  ),
                ...rows.map((p) {
                final items = (p['items'] as List? ?? []);
                var ordered = 0;
                var ready = 0;
                for (final raw in items) {
                  final item = raw as Map;
                  ordered += (item['quantity_ordered'] as num? ?? 0).toInt();
                  ready += (item['quantity_sale_ready'] as num? ?? 0).toInt();
                }
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
                    leading: CircleAvatar(backgroundColor: scheme.primaryContainer, child: Icon(Icons.inventory_2_rounded, color: scheme.primary)),
                    title: Text(p['reference'].toString() + ' • ' + p['supplier_name'].toString(), style: const TextStyle(fontWeight: FontWeight.w900)),
                    subtitle: Text(ordered.toString() + ' ordered • ' + ready.toString() + ' sale-ready\n' + p['status'].toString()),
                    isThreeLine: true,
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _open(p),
                  ),
                );
              }).toList(),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StockPurchaseDetails extends StatefulWidget {
  const _StockPurchaseDetails({required this.api, required this.purchaseId, required this.onChanged});
  final ApiClient api;
  final int purchaseId;
  final Future<void> Function() onChanged;

  @override
  State<_StockPurchaseDetails> createState() => _StockPurchaseDetailsState();
}

Widget _costLine(String label, dynamic value, {bool bold = false}) {
  final amount = (double.tryParse(value?.toString() ?? '') ?? 0).toStringAsFixed(2);
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(children: [
      Expanded(child: Text(label, style: TextStyle(fontWeight: bold ? FontWeight.w900 : FontWeight.w500))),
      Text('₦' + amount, style: TextStyle(fontWeight: bold ? FontWeight.w900 : FontWeight.w600)),
    ]),
  );
}

class _StockPurchaseDetailsState extends State<_StockPurchaseDetails> {
  final _uuid = const Uuid();
  late Future<Map<String, dynamic>> future;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    future = _loadPurchase();
  }

  Future<int?> _scanProductId(List<Map<String, dynamic>> products) async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const BarcodeScannerPage()),
    );
    if (!mounted || code == null || code.trim().isEmpty) return null;
    final normalized = code.trim().toLowerCase();
    for (final product in products) {
      final barcode = (product['barcode'] ?? '').toString().trim().toLowerCase();
      final sku = (product['sku'] ?? '').toString().trim().toLowerCase();
      if (normalized == barcode || normalized == sku) {
        return product['id'] as int?;
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('No product matches scanned code "$code".')),
    );
    return null;
  }

  Future<Map<String, dynamic>> _loadPurchase() async {
    try {
      final purchase = await widget.api.stockPurchase(widget.purchaseId);
      await LocalDatabase.instance.cacheStockPurchases([purchase]);
      return purchase;
    } catch (_) {
      final cached = await LocalDatabase.instance.cachedStockPurchase(widget.purchaseId);
      if (cached == null) rethrow;
      return {...cached, 'offline_cache': true};
    }
  }

  Future<void> _refresh() async {
    setState(() => future = _loadPurchase());
    await future;
    await widget.onChanged();
  }

  Future<void> _addItem(Map<String, dynamic> p) async {
    final products = await widget.api.products(limit: 500);
    if (!mounted) return;
    if (products.isEmpty) return;
    int productId = products.first['id'] as int;
    final quantity = TextEditingController(text: '1');
    final unitCost = TextEditingController();
    final storageRate = TextEditingController(text: '0');
    String shippingMethod = 'sea';
    final result = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Add purchase item'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(child: DropdownButtonFormField<int>(
              initialValue: productId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Product'),
              items: products.map((x) => DropdownMenuItem<int>(
                value: x['id'] as int, child: Text(x['name'].toString()),
              )).toList(),
              onChanged: (v) => setDialog(() => productId = v ?? productId),
            )),
            IconButton(
              tooltip: 'Scan to select product',
              onPressed: () async {
                final rows = products.map((x) => Map<String, dynamic>.from(x as Map)).toList();
                final id = await _scanProductId(rows);
                if (id != null) setDialog(() => productId = id);
              },
              icon: const Icon(Icons.document_scanner_outlined),
            ),
          ]),
          TextField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity')),
          TextField(controller: unitCost, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Unit cost')),
          DropdownButtonFormField<String>(
            value: shippingMethod,
            decoration: const InputDecoration(labelText: 'Shipping method'),
            items: const [
              DropdownMenuItem(value: 'sea', child: Text('Sea · CBM + packing')),
              DropdownMenuItem(value: 'normal', child: Text('Normal Air · true kg')),
              DropdownMenuItem(value: 'express', child: Text('Express Air · true kg')),
            ],
            onChanged: (v) => setDialog(() => shippingMethod = v ?? 'sea'),
          ),
          const Text('Uses catalogue CBM and true weight. Air has no packing charge.',
            style: TextStyle(fontSize: 11, color: Colors.grey)),
          if (p['storage_mode'] == 'rate')
            TextField(controller: storageRate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Storage / CBM / day')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Add')),
        ],
      )),
    );
    if (result != true) return;
    await _run(() => widget.api.addStockPurchaseItem(widget.purchaseId, {
      'operation_id': _uuid.v4(), 'product_id': productId,
      'quantity_ordered': int.parse(quantity.text),
      'supplier_unit_cost': unitCost.text.trim(),
      'shipping_method': shippingMethod,
      'storage_rate_per_cbm_day': storageRate.text.trim(),
    }));
  }

  Future<void> _payment(Map<String, dynamic> p) async {
    final amount = TextEditingController();
    final exchange = TextEditingController(text: p['exchange_rate'].toString());
    final reference = TextEditingController();
    final paidDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    String currency = p['currency']?.toString() ?? 'CNY';
    String method = 'bank_transfer';
    String funding = 'business';
    final values = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Supplier payment'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: currency,
            decoration: const InputDecoration(labelText: 'Currency'),
            items: const [
              DropdownMenuItem(value: 'CNY', child: Text('CNY')),
              DropdownMenuItem(value: 'NGN', child: Text('NGN')),
              DropdownMenuItem(value: 'USD', child: Text('USD')),
            ],
            onChanged: (v) => setDialog(() {
              currency = v ?? currency;
              if (currency == 'NGN') exchange.text = '1';
            }),
          ),
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount')),
          TextField(controller: exchange, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Exchange rate')),
          TextField(controller: reference, decoration: const InputDecoration(labelText: 'Reference')),
          TextField(controller: paidDate, decoration: const InputDecoration(labelText: 'Payment date (YYYY-MM-DD)')),
          DropdownButtonFormField<String>(
            value: method,
            decoration: const InputDecoration(labelText: 'Payment method'),
            items: const [
              DropdownMenuItem(value: 'bank_transfer', child: Text('Bank transfer')),
              DropdownMenuItem(value: 'pos', child: Text('POS')),
              DropdownMenuItem(value: 'cash', child: Text('Cash')),
              DropdownMenuItem(value: 'ussd', child: Text('USSD')),
              DropdownMenuItem(value: 'other', child: Text('Other')),
            ],
            onChanged: (v) => setDialog(() => method = v ?? method),
          ),
          DropdownButtonFormField<String>(
            value: funding,
            decoration: const InputDecoration(labelText: 'Funding source'),
            items: const [
              DropdownMenuItem(value: 'business', child: Text('Oma funds')),
              DropdownMenuItem(value: 'other', child: Text('Other funding')),
            ],
            onChanged: (v) => setDialog(() => funding = v ?? funding),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Save')),
        ],
      )),
    );
    if (values != true) return;
    await _run(() => widget.api.recordStockPurchasePayment(widget.purchaseId, {
      'operation_id': _uuid.v4(),
      'amount': amount.text.trim(),
      'exchange_rate': exchange.text.trim(),
      'currency': currency,
      'funding_source': funding,
      'payment_method': method,
      'transaction_reference': reference.text.trim(),
      'paid_at': paidDate.text.trim(),
    }));
  }

  Future<void> _expense(Map<String, dynamic> p) async {
    final amount = TextEditingController();
    final exchange = TextEditingController(text: p['exchange_rate'].toString());
    final description = TextEditingController();
    final paidDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final from = TextEditingController();
    final to = TextEditingController();
    final estimates = (p['expenses'] as List? ?? [])
        .where((x) => x['is_estimate'] == true && x['actual_expense_id'] == null)
        .map((x) => Map<String, dynamic>.from(x as Map)).toList();
    String category = 'shipping';
    String currency = p['currency']?.toString() ?? 'CNY';
    String fundingSource = 'business';
    bool isEstimate = false;
    int? actualizesId;
    final values = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Purchase expense'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: category,
            decoration: const InputDecoration(labelText: 'Expense type'),
            items: [
              const DropdownMenuItem(value: 'shipping', child: Text('Shipping')),
              const DropdownMenuItem(value: 'clearing', child: Text('Clearing')),
              const DropdownMenuItem(value: 'duty', child: Text('Duty')),
              const DropdownMenuItem(value: 'handling', child: Text('Handling')),
              if (p['storage_mode'] == 'actual')
                const DropdownMenuItem(value: 'storage', child: Text('Storage')),
              const DropdownMenuItem(value: 'other', child: Text('Other')),
            ],
            onChanged: (v) => setDialog(() => category = v ?? category),
          ),
          DropdownButtonFormField<String>(
            initialValue: currency,
            decoration: const InputDecoration(labelText: 'Currency'),
            items: const [
              DropdownMenuItem(value: 'CNY', child: Text('CNY')),
              DropdownMenuItem(value: 'NGN', child: Text('NGN')),
              DropdownMenuItem(value: 'USD', child: Text('USD')),
            ],
            onChanged: (v) => setDialog(() {
              currency = v ?? currency;
              if (currency == 'NGN') exchange.text = '1';
            }),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: isEstimate,
            title: const Text('Estimate only'),
            onChanged: (v) => setDialog(() { isEstimate = v ?? false; actualizesId = null; }),
          ),
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount')),
          TextField(controller: exchange, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Exchange rate')),
          TextField(controller: description, decoration: const InputDecoration(labelText: 'Description')),
          if (!isEstimate) ...[
            DropdownButtonFormField<String>(
              initialValue: fundingSource,
              decoration: const InputDecoration(labelText: 'Funding source'),
              items: const [
                DropdownMenuItem(value: 'business', child: Text('Oma funds')),
                DropdownMenuItem(value: 'other', child: Text('Other funding')),
              ],
              onChanged: (v) => setDialog(() => fundingSource = v ?? fundingSource),
            ),
            TextField(controller: paidDate, decoration: const InputDecoration(labelText: 'Paid date (YYYY-MM-DD)')),
            if (estimates.isNotEmpty)
              DropdownButtonFormField<int?>(
                initialValue: actualizesId,
                decoration: const InputDecoration(labelText: 'Replaces estimate'),
                items: [
                  const DropdownMenuItem<int?>(value: null, child: Text('No linked estimate')),
                  ...estimates.map((e) => DropdownMenuItem<int?>(
                    value: e['id'] as int,
                    child: Text(e['category'].toString() + ' • ₦' + e['amount_ngn'].toString()),
                  )),
                ],
                onChanged: (v) => setDialog(() => actualizesId = v),
              ),
          ],
          if (category == 'storage') ...[
            TextField(controller: from, decoration: const InputDecoration(labelText: 'Service from (YYYY-MM-DD)')),
            TextField(controller: to, decoration: const InputDecoration(labelText: 'Service to (YYYY-MM-DD)')),
          ],
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Save')),
        ],
      )),
    );
    if (values != true) return;
    await _run(() => widget.api.recordStockPurchaseExpense(widget.purchaseId, {
      'operation_id': _uuid.v4(),
      'category': category,
      'amount': amount.text.trim(),
      'exchange_rate': exchange.text.trim(),
      'currency': currency,
      'funding_source': isEstimate ? 'other' : fundingSource,
      'description': description.text.trim(),
      'is_estimate': isEstimate,
      if (!isEstimate) 'paid_at': paidDate.text.trim(),
      if (!isEstimate && actualizesId != null) 'actualizes_expense_id': actualizesId,
      if (category == 'storage' && from.text.trim().isNotEmpty) 'service_from': from.text.trim(),
      if (category == 'storage' && to.text.trim().isNotEmpty) 'service_to': to.text.trim(),
    }));
  }

  Future<void> _receive(Map<String, dynamic> p) async {
    final items = (p['items'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    if (items.isEmpty) return;
    int selected = items.first['id'] as int;
    final quantity = TextEditingController();
    final damaged = TextEditingController(text: '0');
    final arrivedDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final values = await showDialog<List<String>>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Receive stock'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<int>(
            value: selected,
            isExpanded: true,
            items: items.map((i) => DropdownMenuItem<int>(value: i['id'] as int, child: Text(i['product_name'].toString()))).toList(),
            onChanged: (v) => setDialog(() => selected = v ?? selected),
          ),
          TextField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity received')),
          TextField(controller: damaged, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Damaged quantity')),
          TextField(controller: arrivedDate, decoration: const InputDecoration(labelText: 'Arrival date (YYYY-MM-DD)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, [selected.toString(), quantity.text, damaged.text, arrivedDate.text]), child: const Text('Save')),
        ],
      )),
    );
    if (values == null) return;
    await _run(() => widget.api.receiveStock(widget.purchaseId, {
      'operation_id': _uuid.v4(),
      'purchase_item_id': int.parse(values[0]),
      'quantity_received': int.parse(values[1]),
      'quantity_damaged': int.parse(values[2]),
      'arrived_at': values[3],
    }));
  }

  Future<void> _saleReady(Map<String, dynamic> p) async {
    final receipts = (p['receipts'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final pending = receipts.where((r) =>
      (r['quantity_received'] as num).toInt() >
      (r['quantity_damaged'] as num).toInt() + (r['quantity_sale_ready'] as num).toInt()).toList();
    if (pending.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No received quantity is awaiting preparation.')));
      return;
    }
    int selected = pending.first['id'] as int;
    final quantity = TextEditingController();
    final readyDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final values = await showDialog<List<String>>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Mark sale-ready'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<int>(
            value: selected,
            isExpanded: true,
            items: pending.map((r) => DropdownMenuItem<int>(value: r['id'] as int, child: Text('Receipt #' + r['id'].toString()))).toList(),
            onChanged: (v) => setDialog(() => selected = v ?? selected),
          ),
          TextField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity ready')),
          TextField(controller: readyDate, decoration: const InputDecoration(labelText: 'Sale-ready date (YYYY-MM-DD)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, [selected.toString(), quantity.text, readyDate.text]), child: const Text('Save')),
        ],
      )),
    );
    if (values == null) return;
    await _run(() => widget.api.markStockSaleReady(widget.purchaseId, int.parse(values[0]), {'operation_id': _uuid.v4(), 'quantity': int.parse(values[1]), 'sale_ready_at': values[2]}));
  }

  Future<void> _run(Future<Map<String, dynamic>> Function() action) async {
    setState(() => busy = true);
    try {
      await action();
      await _refresh();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Stock record updated.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: future,
      builder: (context, snapshot) {
        if (!snapshot.hasData) return SizedBox(height: 320, child: Center(
          child: snapshot.hasError ? Text(userFacingError(snapshot.error!)) : const BrandLoader(),
        ));
        final p = snapshot.data!;
        final offline = p['offline_cache'] == true;
        final items = (p['items'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        final payments = (p['payments'] as List? ?? []);
        final expenses = (p['expenses'] as List? ?? []);
        final receipts = (p['receipts'] as List? ?? []);
        final lots = (p['lots'] as List? ?? []);
        final events = (p['events'] as List? ?? []);
        final summary = Map<String, dynamic>.from(p['cost_summary'] as Map? ?? {});
        return SizedBox(
          height: MediaQuery.sizeOf(context).height * .88,
          child: ListView(padding: const EdgeInsets.all(18), children: [
            Row(children: [
              Expanded(child: Text(p['reference'].toString() + ' • ' + p['supplier_name'].toString(),
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900))),
              if (offline) const Chip(label: Text('Offline copy')),
              if (busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            ]),
            Text(p['status'].toString() + ' • ' + p['currency'].toString() + ' ' + p['exchange_rate'].toString()),
            const SizedBox(height: 14),
            const Text('Products', style: TextStyle(fontWeight: FontWeight.w900)),
            ...items.map((i) => ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(i['product_name'].toString()),
              subtitle: Text(i['quantity_ordered'].toString() + ' ordered • ' + i['quantity_received'].toString() + ' received • ' + i['quantity_sale_ready'].toString() + ' sale-ready\\n' +
                (i['shipping_method'] ?? 'sea').toString().toUpperCase() + ' shipping • ' +
                (i['shipping_method'] == 'sea' ? (i['shipping_cbm'] ?? 0).toString() + ' CBM' : (i['shipping_weight_kg'] ?? 0).toString() + ' true kg') +
                ' • rate ₦' + (i['shipping_rate'] ?? 0).toString() + (i['shipping_method'] == 'sea' ? '/CBM' : '/true kg') +
                ' • freight ₦' + (i['freight_cost_total'] ?? i['shipping_cost_total'] ?? 0).toString() +
                (i['shipping_method'] == 'sea' ? ' • packing ₦' + (i['packing_cost_total'] ?? 0).toString() : '') +
                ' • total ₦' + (i['shipping_cost_total'] ?? 0).toString()),
              trailing: Text('₦' + ((double.tryParse(i['supplier_unit_cost'].toString()) ?? 0) * (double.tryParse(p['exchange_rate'].toString()) ?? 1)).toStringAsFixed(2)),
            )),
            const Divider(),
            const Text('Cost breakdown', style: TextStyle(fontWeight: FontWeight.w900)),
            _costLine('Supplier invoice', summary['supplier_invoice']),
            _costLine('Supplier paid', summary['supplier_paid']),
            _costLine('Supplier balance', summary['supplier_balance']),
            if ((double.tryParse(summary['supplier_credit']?.toString() ?? '0') ?? 0) > 0) _costLine('Supplier credit', summary['supplier_credit']),
            _costLine('Cost of received stock', summary['supplier_cost']),
            _costLine('Stock-intake shipping', summary['shipping']),
            _costLine('Other expenses', summary['other_expenses']),
            _costLine('Capital locking', summary['capital_locking']),
            _costLine('Storage', summary['storage']),
            _costLine('Landed cost', summary['landed_cost'], bold: true),
            Text('Sale-ready units: ' + (summary['sale_ready_units'] ?? 0).toString() +
              ' • Available: ' + (summary['available_units'] ?? 0).toString()),
            if (lots.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text('Inventory lots (FIFO)', style: TextStyle(fontWeight: FontWeight.w900)),
              ...lots.map((lot) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(lot['product_name'].toString() + ' • ' + lot['remaining_quantity'].toString() + ' available'),
                subtitle: Text('Ready ' + lot['sale_ready_at'].toString() + ' • ' + (lot['shipping_method'] ?? 'sea').toString().toUpperCase() + ' shipping • ₦' + (lot['shipping_cost_total'] ?? lot['shipping_cost'] ?? 0).toString()),
                trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('₦' + lot['unit_cost'].toString() + '/unit'),
                  if (lot['suggested_selling_price'] != null)
                    Text('Sell ₦' + lot['suggested_selling_price'].toString(), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                ]),
              )),
            ],
            if (events.isNotEmpty) ...[
              const Divider(),
              const Text('Activity', style: TextStyle(fontWeight: FontWeight.w900)),
              ...events.map((event) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history_rounded, size: 18),
                title: Text(event['event_type'].toString().replaceAll('_', ' ')),
                subtitle: Text((event['details'] ?? '').toString() + ' • ' + event['event_at'].toString()),
                trailing: event['actor'] == null ? null : Text(event['actor'].toString(), style: const TextStyle(fontSize: 11)),
              )),
            ],
            const Divider(),
            Text('Payments (' + payments.length.toString() + ')', style: const TextStyle(fontWeight: FontWeight.w900)),
            ...payments.map((x) => ListTile(dense: true, contentPadding: EdgeInsets.zero,
              title: Text('₦' + x['amount_ngn'].toString()),
              subtitle: Text(x['funding_source'].toString() + ' • ' + x['paid_at'].toString()))),
            Text('Expenses (' + expenses.length.toString() + ')', style: const TextStyle(fontWeight: FontWeight.w900)),
            ...expenses.map((x) => ListTile(dense: true, contentPadding: EdgeInsets.zero,
              title: Text(x['category'].toString() + (x['is_estimate'] == true ? ' estimate' : ' actual') + ' • ₦' + x['amount_ngn'].toString()),
              subtitle: Text((x['description'] ?? '').toString() + (x['paid_at'] == null ? '' : ' • ' + x['paid_at'].toString())))),
            Text('Receipts (' + receipts.length.toString() + ')', style: const TextStyle(fontWeight: FontWeight.w900)),
            ...receipts.map((x) => ListTile(dense: true, contentPadding: EdgeInsets.zero,
              title: Text('Receipt #' + x['id'].toString() + ' • ' + x['quantity_received'].toString() + ' received'),
              subtitle: Text(x['quantity_damaged'].toString() + ' damaged • ' + x['quantity_sale_ready'].toString() + ' sale-ready'))),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(onPressed: busy || offline ? null : () => _addItem(p), icon: const Icon(Icons.add_box_outlined), label: const Text('Add product')),
              OutlinedButton.icon(onPressed: busy || offline ? null : () => _payment(p), icon: const Icon(Icons.payments_outlined), label: const Text('Payment')),
              OutlinedButton.icon(onPressed: busy || offline ? null : () => _expense(p), icon: const Icon(Icons.receipt_long_outlined), label: const Text('Expense')),
              OutlinedButton.icon(onPressed: busy || offline ? null : () => _receive(p), icon: const Icon(Icons.inventory_2_outlined), label: const Text('Receive')),
              FilledButton.icon(onPressed: busy || offline ? null : () => _saleReady(p), icon: const Icon(Icons.check_circle_outline), label: const Text('Sale-ready')),
            ]),
          ]),
        );
      },
    );
  }
}


class _StockItemDraft {
  _StockItemDraft(this.productId);
  int productId;
  final quantity = TextEditingController(text: '1');
  final unitCost = TextEditingController();
  final storageRate = TextEditingController(text: '0');
  String shippingMethod = 'sea';
}
).hasMatch(newValue.text)
                            ? newValue
                            : oldValue;
                      }),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Annual capital rate (%)',
                      helperText: '0–9,999.9999%',
                    ),
                  ),
                  DropdownButtonFormField<String>(
                    value: storageMode,
                    decoration: const InputDecoration(labelText: 'Storage method'),
                    items: const [
                      DropdownMenuItem(value: 'actual', child: Text('Actual invoice')),
                      DropdownMenuItem(value: 'rate', child: Text('CBM per day')),
                    ],
                    onChanged: (v) => setDialog(() => storageMode = v ?? 'actual'),
                  ),
                  const SizedBox(height: 14),
                  Row(children: [
                    const Expanded(child: Text('Products', style: TextStyle(fontWeight: FontWeight.w900))),
                    TextButton.icon(
                      onPressed: () => setDialog(() => itemDrafts.add(_StockItemDraft(_products.first['id'] as int))),
                      icon: const Icon(Icons.add, size: 17),
                      label: const Text('Add product'),
                    ),
                  ]),
                  ...itemDrafts.asMap().entries.map((entry) {
                    final index = entry.key;
                    final draft = entry.value;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(children: [
                          Row(children: [
                            Expanded(child: DropdownButtonFormField<int>(
                              value: draft.productId,
                              isExpanded: true,
                              decoration: InputDecoration(labelText: 'Product ' + (index + 1).toString()),
                              items: _products.map((p) => DropdownMenuItem<int>(
                                value: p['id'] as int,
                                child: Text(p['name'].toString(), overflow: TextOverflow.ellipsis),
                              )).toList(),
                              onChanged: (v) => setDialog(() => draft.productId = v ?? draft.productId),
                            )),
                            IconButton(
                              tooltip: 'Scan to select product',
                              onPressed: () async {
                                final id = await _scanProductId(_products);
                                if (id != null) setDialog(() => draft.productId = id);
                              },
                              icon: const Icon(Icons.document_scanner_outlined),
                            ),
                            if (itemDrafts.length > 1)
                              IconButton(
                                onPressed: () => setDialog(() => itemDrafts.removeAt(index)),
                                icon: const Icon(Icons.delete_outline_rounded),
                              ),
                          ]),
                          Row(children: [
                            Expanded(child: TextField(controller: draft.quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity'))),
                            const SizedBox(width: 8),
                            Expanded(child: TextField(controller: draft.unitCost, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Unit cost'))),
                          ]),
                          if (storageMode == 'rate')
                            TextField(controller: draft.storageRate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Storage / CBM / day')),
                        ]),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Create')),
          ],
        ),
      ),
    );
    if (saved != true) return;
    try {
      await widget.api.createStockPurchase({
        'operation_id': _uuid.v4(),
        'supplier_name': supplier.text.trim(),
        'supplier_phone': supplierPhone.text.trim(),
        'purchase_date': purchaseDate.text.trim(),
        'currency': currency,
        'exchange_rate': exchange.text.trim(),
        'capital_rate_percent': capital.text.trim(),
        'storage_mode': storageMode,
        'items': itemDrafts.map((draft) => {
          'product_id': draft.productId,
          'quantity_ordered': int.parse(draft.quantity.text),
          'supplier_unit_cost': draft.unitCost.text.trim(),
          'storage_rate_per_cbm_day': draft.storageRate.text.trim(),
        }).toList(),
      });
      await _reload();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(e))),
      );
    }
  }

  Future<void> _open(Map<String, dynamic> purchase) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _StockPurchaseDetails(
        api: widget.api,
        purchaseId: purchase['id'] as int,
        onChanged: _reload,
      ),
    );
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Stock intake'),
        actions: [
          IconButton(onPressed: _reload, icon: const Icon(Icons.refresh_rounded)),
          IconButton(onPressed: _newPurchase, tooltip: 'New purchase', icon: const Icon(Icons.add_box_rounded)),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newPurchase,
        icon: const Icon(Icons.add),
        label: const Text('New purchase'),
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _purchases,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.cloud_off_rounded, size: 40),
              const SizedBox(height: 10),
              const Text('Stock purchases unavailable', style: TextStyle(fontWeight: FontWeight.w800)),
              Text(userFacingError(snapshot.error!)),
              TextButton(onPressed: _reload, child: const Text('Retry')),
            ]),
          ));
          if (!snapshot.hasData) return const Center(child: BrandLoader());
          final rows = (snapshot.data!['purchases'] as List? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map)).toList();
          final offline = snapshot.data!['offline_cache'] == true;
          if (rows.isEmpty) return Center(child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.inventory_2_outlined, size: 54, color: scheme.primary),
              const SizedBox(height: 12),
              const Text('No stock purchases yet', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
              const Text('Create a purchase and update it as payments, costs and goods arrive.', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(onPressed: _newPurchase, icon: const Icon(Icons.add), label: const Text('New purchase')),
            ]),
          ));
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 90),
              children: [
                if (offline)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: Chip(avatar: Icon(Icons.cloud_off_outlined, size: 17), label: Text('Offline copy • read only')),
                  ),
                ...rows.map((p) {
                final items = (p['items'] as List? ?? []);
                var ordered = 0;
                var ready = 0;
                for (final raw in items) {
                  final item = raw as Map;
                  ordered += (item['quantity_ordered'] as num? ?? 0).toInt();
                  ready += (item['quantity_sale_ready'] as num? ?? 0).toInt();
                }
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
                    leading: CircleAvatar(backgroundColor: scheme.primaryContainer, child: Icon(Icons.inventory_2_rounded, color: scheme.primary)),
                    title: Text(p['reference'].toString() + ' • ' + p['supplier_name'].toString(), style: const TextStyle(fontWeight: FontWeight.w900)),
                    subtitle: Text(ordered.toString() + ' ordered • ' + ready.toString() + ' sale-ready\n' + p['status'].toString()),
                    isThreeLine: true,
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _open(p),
                  ),
                );
              }).toList(),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StockPurchaseDetails extends StatefulWidget {
  const _StockPurchaseDetails({required this.api, required this.purchaseId, required this.onChanged});
  final ApiClient api;
  final int purchaseId;
  final Future<void> Function() onChanged;

  @override
  State<_StockPurchaseDetails> createState() => _StockPurchaseDetailsState();
}

Widget _costLine(String label, dynamic value, {bool bold = false}) {
  final amount = (double.tryParse(value?.toString() ?? '') ?? 0).toStringAsFixed(2);
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(children: [
      Expanded(child: Text(label, style: TextStyle(fontWeight: bold ? FontWeight.w900 : FontWeight.w500))),
      Text('₦' + amount, style: TextStyle(fontWeight: bold ? FontWeight.w900 : FontWeight.w600)),
    ]),
  );
}

class _StockPurchaseDetailsState extends State<_StockPurchaseDetails> {
  final _uuid = const Uuid();
  late Future<Map<String, dynamic>> future;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    future = _loadPurchase();
  }

  Future<int?> _scanProductId(List<Map<String, dynamic>> products) async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const BarcodeScannerPage()),
    );
    if (!mounted || code == null || code.trim().isEmpty) return null;
    final normalized = code.trim().toLowerCase();
    for (final product in products) {
      final barcode = (product['barcode'] ?? '').toString().trim().toLowerCase();
      final sku = (product['sku'] ?? '').toString().trim().toLowerCase();
      if (normalized == barcode || normalized == sku) {
        return product['id'] as int?;
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('No product matches scanned code "$code".')),
    );
    return null;
  }

  Future<Map<String, dynamic>> _loadPurchase() async {
    try {
      final purchase = await widget.api.stockPurchase(widget.purchaseId);
      await LocalDatabase.instance.cacheStockPurchases([purchase]);
      return purchase;
    } catch (_) {
      final cached = await LocalDatabase.instance.cachedStockPurchase(widget.purchaseId);
      if (cached == null) rethrow;
      return {...cached, 'offline_cache': true};
    }
  }

  Future<void> _refresh() async {
    setState(() => future = _loadPurchase());
    await future;
    await widget.onChanged();
  }

  Future<void> _addItem(Map<String, dynamic> p) async {
    final products = await widget.api.products(limit: 500);
    if (!mounted) return;
    if (products.isEmpty) return;
    int productId = products.first['id'] as int;
    final quantity = TextEditingController(text: '1');
    final unitCost = TextEditingController();
    final storageRate = TextEditingController(text: '0');
    final result = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Add purchase item'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(child: DropdownButtonFormField<int>(
              initialValue: productId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Product'),
              items: products.map((x) => DropdownMenuItem<int>(
                value: x['id'] as int, child: Text(x['name'].toString()),
              )).toList(),
              onChanged: (v) => setDialog(() => productId = v ?? productId),
            )),
            IconButton(
              tooltip: 'Scan to select product',
              onPressed: () async {
                final rows = products.map((x) => Map<String, dynamic>.from(x as Map)).toList();
                final id = await _scanProductId(rows);
                if (id != null) setDialog(() => productId = id);
              },
              icon: const Icon(Icons.document_scanner_outlined),
            ),
          ]),
          TextField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity')),
          TextField(controller: unitCost, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Unit cost')),
          if (p['storage_mode'] == 'rate')
            TextField(controller: storageRate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Storage / CBM / day')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Add')),
        ],
      )),
    );
    if (result != true) return;
    await _run(() => widget.api.addStockPurchaseItem(widget.purchaseId, {
      'operation_id': _uuid.v4(), 'product_id': productId,
      'quantity_ordered': int.parse(quantity.text),
      'supplier_unit_cost': unitCost.text.trim(),
      'storage_rate_per_cbm_day': storageRate.text.trim(),
    }));
  }

  Future<void> _payment(Map<String, dynamic> p) async {
    final amount = TextEditingController();
    final exchange = TextEditingController(text: p['exchange_rate'].toString());
    final reference = TextEditingController();
    final paidDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    String currency = p['currency']?.toString() ?? 'CNY';
    String method = 'bank_transfer';
    String funding = 'business';
    final values = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Supplier payment'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: currency,
            decoration: const InputDecoration(labelText: 'Currency'),
            items: const [
              DropdownMenuItem(value: 'CNY', child: Text('CNY')),
              DropdownMenuItem(value: 'NGN', child: Text('NGN')),
              DropdownMenuItem(value: 'USD', child: Text('USD')),
            ],
            onChanged: (v) => setDialog(() {
              currency = v ?? currency;
              if (currency == 'NGN') exchange.text = '1';
            }),
          ),
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount')),
          TextField(controller: exchange, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Exchange rate')),
          TextField(controller: reference, decoration: const InputDecoration(labelText: 'Reference')),
          TextField(controller: paidDate, decoration: const InputDecoration(labelText: 'Payment date (YYYY-MM-DD)')),
          DropdownButtonFormField<String>(
            value: method,
            decoration: const InputDecoration(labelText: 'Payment method'),
            items: const [
              DropdownMenuItem(value: 'bank_transfer', child: Text('Bank transfer')),
              DropdownMenuItem(value: 'pos', child: Text('POS')),
              DropdownMenuItem(value: 'cash', child: Text('Cash')),
              DropdownMenuItem(value: 'ussd', child: Text('USSD')),
              DropdownMenuItem(value: 'other', child: Text('Other')),
            ],
            onChanged: (v) => setDialog(() => method = v ?? method),
          ),
          DropdownButtonFormField<String>(
            value: funding,
            decoration: const InputDecoration(labelText: 'Funding source'),
            items: const [
              DropdownMenuItem(value: 'business', child: Text('Oma funds')),
              DropdownMenuItem(value: 'other', child: Text('Other funding')),
            ],
            onChanged: (v) => setDialog(() => funding = v ?? funding),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Save')),
        ],
      )),
    );
    if (values != true) return;
    await _run(() => widget.api.recordStockPurchasePayment(widget.purchaseId, {
      'operation_id': _uuid.v4(),
      'amount': amount.text.trim(),
      'exchange_rate': exchange.text.trim(),
      'currency': currency,
      'funding_source': funding,
      'payment_method': method,
      'transaction_reference': reference.text.trim(),
      'paid_at': paidDate.text.trim(),
    }));
  }

  Future<void> _expense(Map<String, dynamic> p) async {
    final amount = TextEditingController();
    final exchange = TextEditingController(text: p['exchange_rate'].toString());
    final description = TextEditingController();
    final paidDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final from = TextEditingController();
    final to = TextEditingController();
    final estimates = (p['expenses'] as List? ?? [])
        .where((x) => x['is_estimate'] == true && x['actual_expense_id'] == null)
        .map((x) => Map<String, dynamic>.from(x as Map)).toList();
    String category = 'shipping';
    String currency = p['currency']?.toString() ?? 'CNY';
    String fundingSource = 'business';
    bool isEstimate = false;
    int? actualizesId;
    final values = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Purchase expense'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: category,
            decoration: const InputDecoration(labelText: 'Expense type'),
            items: [
              const DropdownMenuItem(value: 'shipping', child: Text('Shipping')),
              const DropdownMenuItem(value: 'clearing', child: Text('Clearing')),
              const DropdownMenuItem(value: 'duty', child: Text('Duty')),
              const DropdownMenuItem(value: 'handling', child: Text('Handling')),
              if (p['storage_mode'] == 'actual')
                const DropdownMenuItem(value: 'storage', child: Text('Storage')),
              const DropdownMenuItem(value: 'other', child: Text('Other')),
            ],
            onChanged: (v) => setDialog(() => category = v ?? category),
          ),
          DropdownButtonFormField<String>(
            initialValue: currency,
            decoration: const InputDecoration(labelText: 'Currency'),
            items: const [
              DropdownMenuItem(value: 'CNY', child: Text('CNY')),
              DropdownMenuItem(value: 'NGN', child: Text('NGN')),
              DropdownMenuItem(value: 'USD', child: Text('USD')),
            ],
            onChanged: (v) => setDialog(() {
              currency = v ?? currency;
              if (currency == 'NGN') exchange.text = '1';
            }),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: isEstimate,
            title: const Text('Estimate only'),
            onChanged: (v) => setDialog(() { isEstimate = v ?? false; actualizesId = null; }),
          ),
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount')),
          TextField(controller: exchange, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Exchange rate')),
          TextField(controller: description, decoration: const InputDecoration(labelText: 'Description')),
          if (!isEstimate) ...[
            DropdownButtonFormField<String>(
              initialValue: fundingSource,
              decoration: const InputDecoration(labelText: 'Funding source'),
              items: const [
                DropdownMenuItem(value: 'business', child: Text('Oma funds')),
                DropdownMenuItem(value: 'other', child: Text('Other funding')),
              ],
              onChanged: (v) => setDialog(() => fundingSource = v ?? fundingSource),
            ),
            TextField(controller: paidDate, decoration: const InputDecoration(labelText: 'Paid date (YYYY-MM-DD)')),
            if (estimates.isNotEmpty)
              DropdownButtonFormField<int?>(
                initialValue: actualizesId,
                decoration: const InputDecoration(labelText: 'Replaces estimate'),
                items: [
                  const DropdownMenuItem<int?>(value: null, child: Text('No linked estimate')),
                  ...estimates.map((e) => DropdownMenuItem<int?>(
                    value: e['id'] as int,
                    child: Text(e['category'].toString() + ' • ₦' + e['amount_ngn'].toString()),
                  )),
                ],
                onChanged: (v) => setDialog(() => actualizesId = v),
              ),
          ],
          if (category == 'storage') ...[
            TextField(controller: from, decoration: const InputDecoration(labelText: 'Service from (YYYY-MM-DD)')),
            TextField(controller: to, decoration: const InputDecoration(labelText: 'Service to (YYYY-MM-DD)')),
          ],
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Save')),
        ],
      )),
    );
    if (values != true) return;
    await _run(() => widget.api.recordStockPurchaseExpense(widget.purchaseId, {
      'operation_id': _uuid.v4(),
      'category': category,
      'amount': amount.text.trim(),
      'exchange_rate': exchange.text.trim(),
      'currency': currency,
      'funding_source': isEstimate ? 'other' : fundingSource,
      'description': description.text.trim(),
      'is_estimate': isEstimate,
      if (!isEstimate) 'paid_at': paidDate.text.trim(),
      if (!isEstimate && actualizesId != null) 'actualizes_expense_id': actualizesId,
      if (category == 'storage' && from.text.trim().isNotEmpty) 'service_from': from.text.trim(),
      if (category == 'storage' && to.text.trim().isNotEmpty) 'service_to': to.text.trim(),
    }));
  }

  Future<void> _receive(Map<String, dynamic> p) async {
    final items = (p['items'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    if (items.isEmpty) return;
    int selected = items.first['id'] as int;
    final quantity = TextEditingController();
    final damaged = TextEditingController(text: '0');
    final arrivedDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final values = await showDialog<List<String>>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Receive stock'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<int>(
            value: selected,
            isExpanded: true,
            items: items.map((i) => DropdownMenuItem<int>(value: i['id'] as int, child: Text(i['product_name'].toString()))).toList(),
            onChanged: (v) => setDialog(() => selected = v ?? selected),
          ),
          TextField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity received')),
          TextField(controller: damaged, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Damaged quantity')),
          TextField(controller: arrivedDate, decoration: const InputDecoration(labelText: 'Arrival date (YYYY-MM-DD)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, [selected.toString(), quantity.text, damaged.text, arrivedDate.text]), child: const Text('Save')),
        ],
      )),
    );
    if (values == null) return;
    await _run(() => widget.api.receiveStock(widget.purchaseId, {
      'operation_id': _uuid.v4(),
      'purchase_item_id': int.parse(values[0]),
      'quantity_received': int.parse(values[1]),
      'quantity_damaged': int.parse(values[2]),
      'arrived_at': values[3],
    }));
  }

  Future<void> _saleReady(Map<String, dynamic> p) async {
    final receipts = (p['receipts'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final pending = receipts.where((r) =>
      (r['quantity_received'] as num).toInt() >
      (r['quantity_damaged'] as num).toInt() + (r['quantity_sale_ready'] as num).toInt()).toList();
    if (pending.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No received quantity is awaiting preparation.')));
      return;
    }
    int selected = pending.first['id'] as int;
    final quantity = TextEditingController();
    final readyDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final values = await showDialog<List<String>>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Mark sale-ready'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<int>(
            value: selected,
            isExpanded: true,
            items: pending.map((r) => DropdownMenuItem<int>(value: r['id'] as int, child: Text('Receipt #' + r['id'].toString()))).toList(),
            onChanged: (v) => setDialog(() => selected = v ?? selected),
          ),
          TextField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity ready')),
          TextField(controller: readyDate, decoration: const InputDecoration(labelText: 'Sale-ready date (YYYY-MM-DD)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, [selected.toString(), quantity.text, readyDate.text]), child: const Text('Save')),
        ],
      )),
    );
    if (values == null) return;
    await _run(() => widget.api.markStockSaleReady(widget.purchaseId, int.parse(values[0]), {'operation_id': _uuid.v4(), 'quantity': int.parse(values[1]), 'sale_ready_at': values[2]}));
  }

  Future<void> _run(Future<Map<String, dynamic>> Function() action) async {
    setState(() => busy = true);
    try {
      await action();
      await _refresh();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Stock record updated.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: future,
      builder: (context, snapshot) {
        if (!snapshot.hasData) return SizedBox(height: 320, child: Center(
          child: snapshot.hasError ? Text(userFacingError(snapshot.error!)) : const BrandLoader(),
        ));
        final p = snapshot.data!;
        final offline = p['offline_cache'] == true;
        final items = (p['items'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        final payments = (p['payments'] as List? ?? []);
        final expenses = (p['expenses'] as List? ?? []);
        final receipts = (p['receipts'] as List? ?? []);
        final lots = (p['lots'] as List? ?? []);
        final events = (p['events'] as List? ?? []);
        final summary = Map<String, dynamic>.from(p['cost_summary'] as Map? ?? {});
        return SizedBox(
          height: MediaQuery.sizeOf(context).height * .88,
          child: ListView(padding: const EdgeInsets.all(18), children: [
            Row(children: [
              Expanded(child: Text(p['reference'].toString() + ' • ' + p['supplier_name'].toString(),
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900))),
              if (offline) const Chip(label: Text('Offline copy')),
              if (busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            ]),
            Text(p['status'].toString() + ' • ' + p['currency'].toString() + ' ' + p['exchange_rate'].toString()),
            const SizedBox(height: 14),
            const Text('Products', style: TextStyle(fontWeight: FontWeight.w900)),
            ...items.map((i) => ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(i['product_name'].toString()),
              subtitle: Text(i['quantity_ordered'].toString() + ' ordered • ' + i['quantity_received'].toString() + ' received • ' + i['quantity_sale_ready'].toString() + ' sale-ready'),
              trailing: Text('₦' + ((double.tryParse(i['supplier_unit_cost'].toString()) ?? 0) * (double.tryParse(p['exchange_rate'].toString()) ?? 1)).toStringAsFixed(2)),
            )),
            const Divider(),
            const Text('Cost breakdown', style: TextStyle(fontWeight: FontWeight.w900)),
            _costLine('Supplier invoice', summary['supplier_invoice']),
            _costLine('Supplier paid', summary['supplier_paid']),
            _costLine('Supplier balance', summary['supplier_balance']),
            if ((double.tryParse(summary['supplier_credit']?.toString() ?? '0') ?? 0) > 0) _costLine('Supplier credit', summary['supplier_credit']),
            _costLine('Cost of received stock', summary['supplier_cost']),
            _costLine('Other expenses', summary['other_expenses']),
            _costLine('Capital locking', summary['capital_locking']),
            _costLine('Storage', summary['storage']),
            _costLine('Landed cost', summary['landed_cost'], bold: true),
            Text('Sale-ready units: ' + (summary['sale_ready_units'] ?? 0).toString() +
              ' • Available: ' + (summary['available_units'] ?? 0).toString()),
            if (lots.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text('Inventory lots (FIFO)', style: TextStyle(fontWeight: FontWeight.w900)),
              ...lots.map((lot) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(lot['product_name'].toString() + ' • ' + lot['remaining_quantity'].toString() + ' available'),
                subtitle: Text('Ready ' + lot['sale_ready_at'].toString()),
                trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('₦' + lot['unit_cost'].toString() + '/unit'),
                  if (lot['suggested_selling_price'] != null)
                    Text('Sell ₦' + lot['suggested_selling_price'].toString(), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                ]),
              )),
            ],
            if (events.isNotEmpty) ...[
              const Divider(),
              const Text('Activity', style: TextStyle(fontWeight: FontWeight.w900)),
              ...events.map((event) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history_rounded, size: 18),
                title: Text(event['event_type'].toString().replaceAll('_', ' ')),
                subtitle: Text((event['details'] ?? '').toString() + ' • ' + event['event_at'].toString()),
                trailing: event['actor'] == null ? null : Text(event['actor'].toString(), style: const TextStyle(fontSize: 11)),
              )),
            ],
            const Divider(),
            Text('Payments (' + payments.length.toString() + ')', style: const TextStyle(fontWeight: FontWeight.w900)),
            ...payments.map((x) => ListTile(dense: true, contentPadding: EdgeInsets.zero,
              title: Text('₦' + x['amount_ngn'].toString()),
              subtitle: Text(x['funding_source'].toString() + ' • ' + x['paid_at'].toString()))),
            Text('Expenses (' + expenses.length.toString() + ')', style: const TextStyle(fontWeight: FontWeight.w900)),
            ...expenses.map((x) => ListTile(dense: true, contentPadding: EdgeInsets.zero,
              title: Text(x['category'].toString() + (x['is_estimate'] == true ? ' estimate' : ' actual') + ' • ₦' + x['amount_ngn'].toString()),
              subtitle: Text((x['description'] ?? '').toString() + (x['paid_at'] == null ? '' : ' • ' + x['paid_at'].toString())))),
            Text('Receipts (' + receipts.length.toString() + ')', style: const TextStyle(fontWeight: FontWeight.w900)),
            ...receipts.map((x) => ListTile(dense: true, contentPadding: EdgeInsets.zero,
              title: Text('Receipt #' + x['id'].toString() + ' • ' + x['quantity_received'].toString() + ' received'),
              subtitle: Text(x['quantity_damaged'].toString() + ' damaged • ' + x['quantity_sale_ready'].toString() + ' sale-ready'))),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(onPressed: busy || offline ? null : () => _addItem(p), icon: const Icon(Icons.add_box_outlined), label: const Text('Add product')),
              OutlinedButton.icon(onPressed: busy || offline ? null : () => _payment(p), icon: const Icon(Icons.payments_outlined), label: const Text('Payment')),
              OutlinedButton.icon(onPressed: busy || offline ? null : () => _expense(p), icon: const Icon(Icons.receipt_long_outlined), label: const Text('Expense')),
              OutlinedButton.icon(onPressed: busy || offline ? null : () => _receive(p), icon: const Icon(Icons.inventory_2_outlined), label: const Text('Receive')),
              FilledButton.icon(onPressed: busy || offline ? null : () => _saleReady(p), icon: const Icon(Icons.check_circle_outline), label: const Text('Sale-ready')),
            ]),
          ]),
        );
      },
    );
  }
}


class _StockItemDraft {
  _StockItemDraft(this.productId);
  int productId;
  final quantity = TextEditingController(text: '1');
  final unitCost = TextEditingController();
  final storageRate = TextEditingController(text: '0');
}
).hasMatch(newValue.text)
                            ? newValue
                            : oldValue;
                      }),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Annual capital rate (%)',
                      helperText: '0–9,999.9999%',
                    ),
                  ),
                  DropdownButtonFormField<String>(
                    value: storageMode,
                    decoration: const InputDecoration(labelText: 'Storage method'),
                    items: const [
                      DropdownMenuItem(value: 'actual', child: Text('Actual invoice')),
                      DropdownMenuItem(value: 'rate', child: Text('CBM per day')),
                    ],
                    onChanged: (v) => setDialog(() => storageMode = v ?? 'actual'),
                  ),
                  const SizedBox(height: 14),
                  Row(children: [
                    const Expanded(child: Text('Products', style: TextStyle(fontWeight: FontWeight.w900))),
                    TextButton.icon(
                      onPressed: () => setDialog(() => itemDrafts.add(_StockItemDraft(_products.first['id'] as int))),
                      icon: const Icon(Icons.add, size: 17),
                      label: const Text('Add product'),
                    ),
                  ]),
                  ...itemDrafts.asMap().entries.map((entry) {
                    final index = entry.key;
                    final draft = entry.value;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(children: [
                          Row(children: [
                            Expanded(child: DropdownButtonFormField<int>(
                              value: draft.productId,
                              isExpanded: true,
                              decoration: InputDecoration(labelText: 'Product ' + (index + 1).toString()),
                              items: _products.map((p) => DropdownMenuItem<int>(
                                value: p['id'] as int,
                                child: Text(p['name'].toString(), overflow: TextOverflow.ellipsis),
                              )).toList(),
                              onChanged: (v) => setDialog(() => draft.productId = v ?? draft.productId),
                            )),
                            IconButton(
                              tooltip: 'Scan to select product',
                              onPressed: () async {
                                final id = await _scanProductId(_products);
                                if (id != null) setDialog(() => draft.productId = id);
                              },
                              icon: const Icon(Icons.document_scanner_outlined),
                            ),
                            if (itemDrafts.length > 1)
                              IconButton(
                                onPressed: () => setDialog(() => itemDrafts.removeAt(index)),
                                icon: const Icon(Icons.delete_outline_rounded),
                              ),
                          ]),
                          Row(children: [
                            Expanded(child: TextField(controller: draft.quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity'))),
                            const SizedBox(width: 8),
                            Expanded(child: TextField(controller: draft.unitCost, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Unit cost'))),
                          ]),
                          if (storageMode == 'rate')
                            TextField(controller: draft.storageRate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Storage / CBM / day')),
                        ]),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Create')),
          ],
        ),
      ),
    );
    if (saved != true) return;
    try {
      await widget.api.createStockPurchase({
        'operation_id': _uuid.v4(),
        'supplier_name': supplier.text.trim(),
        'supplier_phone': supplierPhone.text.trim(),
        'purchase_date': purchaseDate.text.trim(),
        'currency': currency,
        'exchange_rate': exchange.text.trim(),
        'capital_rate_percent': capital.text.trim(),
        'storage_mode': storageMode,
        'items': itemDrafts.map((draft) => {
          'product_id': draft.productId,
          'quantity_ordered': int.parse(draft.quantity.text),
          'supplier_unit_cost': draft.unitCost.text.trim(),
          'storage_rate_per_cbm_day': draft.storageRate.text.trim(),
        }).toList(),
      });
      await _reload();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(e))),
      );
    }
  }

  Future<void> _open(Map<String, dynamic> purchase) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _StockPurchaseDetails(
        api: widget.api,
        purchaseId: purchase['id'] as int,
        onChanged: _reload,
      ),
    );
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Stock intake'),
        actions: [
          IconButton(onPressed: _reload, icon: const Icon(Icons.refresh_rounded)),
          IconButton(onPressed: _newPurchase, tooltip: 'New purchase', icon: const Icon(Icons.add_box_rounded)),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newPurchase,
        icon: const Icon(Icons.add),
        label: const Text('New purchase'),
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _purchases,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.cloud_off_rounded, size: 40),
              const SizedBox(height: 10),
              const Text('Stock purchases unavailable', style: TextStyle(fontWeight: FontWeight.w800)),
              Text(userFacingError(snapshot.error!)),
              TextButton(onPressed: _reload, child: const Text('Retry')),
            ]),
          ));
          if (!snapshot.hasData) return const Center(child: BrandLoader());
          final rows = (snapshot.data!['purchases'] as List? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map)).toList();
          final offline = snapshot.data!['offline_cache'] == true;
          if (rows.isEmpty) return Center(child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.inventory_2_outlined, size: 54, color: scheme.primary),
              const SizedBox(height: 12),
              const Text('No stock purchases yet', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
              const Text('Create a purchase and update it as payments, costs and goods arrive.', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(onPressed: _newPurchase, icon: const Icon(Icons.add), label: const Text('New purchase')),
            ]),
          ));
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 90),
              children: [
                if (offline)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: Chip(avatar: Icon(Icons.cloud_off_outlined, size: 17), label: Text('Offline copy • read only')),
                  ),
                ...rows.map((p) {
                final items = (p['items'] as List? ?? []);
                var ordered = 0;
                var ready = 0;
                for (final raw in items) {
                  final item = raw as Map;
                  ordered += (item['quantity_ordered'] as num? ?? 0).toInt();
                  ready += (item['quantity_sale_ready'] as num? ?? 0).toInt();
                }
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
                    leading: CircleAvatar(backgroundColor: scheme.primaryContainer, child: Icon(Icons.inventory_2_rounded, color: scheme.primary)),
                    title: Text(p['reference'].toString() + ' • ' + p['supplier_name'].toString(), style: const TextStyle(fontWeight: FontWeight.w900)),
                    subtitle: Text(ordered.toString() + ' ordered • ' + ready.toString() + ' sale-ready\n' + p['status'].toString()),
                    isThreeLine: true,
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _open(p),
                  ),
                );
              }).toList(),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StockPurchaseDetails extends StatefulWidget {
  const _StockPurchaseDetails({required this.api, required this.purchaseId, required this.onChanged});
  final ApiClient api;
  final int purchaseId;
  final Future<void> Function() onChanged;

  @override
  State<_StockPurchaseDetails> createState() => _StockPurchaseDetailsState();
}

Widget _costLine(String label, dynamic value, {bool bold = false}) {
  final amount = (double.tryParse(value?.toString() ?? '') ?? 0).toStringAsFixed(2);
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(children: [
      Expanded(child: Text(label, style: TextStyle(fontWeight: bold ? FontWeight.w900 : FontWeight.w500))),
      Text('₦' + amount, style: TextStyle(fontWeight: bold ? FontWeight.w900 : FontWeight.w600)),
    ]),
  );
}

class _StockPurchaseDetailsState extends State<_StockPurchaseDetails> {
  final _uuid = const Uuid();
  late Future<Map<String, dynamic>> future;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    future = _loadPurchase();
  }

  Future<int?> _scanProductId(List<Map<String, dynamic>> products) async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const BarcodeScannerPage()),
    );
    if (!mounted || code == null || code.trim().isEmpty) return null;
    final normalized = code.trim().toLowerCase();
    for (final product in products) {
      final barcode = (product['barcode'] ?? '').toString().trim().toLowerCase();
      final sku = (product['sku'] ?? '').toString().trim().toLowerCase();
      if (normalized == barcode || normalized == sku) {
        return product['id'] as int?;
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('No product matches scanned code "$code".')),
    );
    return null;
  }

  Future<Map<String, dynamic>> _loadPurchase() async {
    try {
      final purchase = await widget.api.stockPurchase(widget.purchaseId);
      await LocalDatabase.instance.cacheStockPurchases([purchase]);
      return purchase;
    } catch (_) {
      final cached = await LocalDatabase.instance.cachedStockPurchase(widget.purchaseId);
      if (cached == null) rethrow;
      return {...cached, 'offline_cache': true};
    }
  }

  Future<void> _refresh() async {
    setState(() => future = _loadPurchase());
    await future;
    await widget.onChanged();
  }

  Future<void> _addItem(Map<String, dynamic> p) async {
    final products = await widget.api.products(limit: 500);
    if (!mounted) return;
    if (products.isEmpty) return;
    int productId = products.first['id'] as int;
    final quantity = TextEditingController(text: '1');
    final unitCost = TextEditingController();
    final storageRate = TextEditingController(text: '0');
    final result = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Add purchase item'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(child: DropdownButtonFormField<int>(
              initialValue: productId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Product'),
              items: products.map((x) => DropdownMenuItem<int>(
                value: x['id'] as int, child: Text(x['name'].toString()),
              )).toList(),
              onChanged: (v) => setDialog(() => productId = v ?? productId),
            )),
            IconButton(
              tooltip: 'Scan to select product',
              onPressed: () async {
                final rows = products.map((x) => Map<String, dynamic>.from(x as Map)).toList();
                final id = await _scanProductId(rows);
                if (id != null) setDialog(() => productId = id);
              },
              icon: const Icon(Icons.document_scanner_outlined),
            ),
          ]),
          TextField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity')),
          TextField(controller: unitCost, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Unit cost')),
          if (p['storage_mode'] == 'rate')
            TextField(controller: storageRate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Storage / CBM / day')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Add')),
        ],
      )),
    );
    if (result != true) return;
    await _run(() => widget.api.addStockPurchaseItem(widget.purchaseId, {
      'operation_id': _uuid.v4(), 'product_id': productId,
      'quantity_ordered': int.parse(quantity.text),
      'supplier_unit_cost': unitCost.text.trim(),
      'storage_rate_per_cbm_day': storageRate.text.trim(),
    }));
  }

  Future<void> _payment(Map<String, dynamic> p) async {
    final amount = TextEditingController();
    final exchange = TextEditingController(text: p['exchange_rate'].toString());
    final reference = TextEditingController();
    final paidDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    String currency = p['currency']?.toString() ?? 'CNY';
    String method = 'bank_transfer';
    String funding = 'business';
    final values = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Supplier payment'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: currency,
            decoration: const InputDecoration(labelText: 'Currency'),
            items: const [
              DropdownMenuItem(value: 'CNY', child: Text('CNY')),
              DropdownMenuItem(value: 'NGN', child: Text('NGN')),
              DropdownMenuItem(value: 'USD', child: Text('USD')),
            ],
            onChanged: (v) => setDialog(() {
              currency = v ?? currency;
              if (currency == 'NGN') exchange.text = '1';
            }),
          ),
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount')),
          TextField(controller: exchange, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Exchange rate')),
          TextField(controller: reference, decoration: const InputDecoration(labelText: 'Reference')),
          TextField(controller: paidDate, decoration: const InputDecoration(labelText: 'Payment date (YYYY-MM-DD)')),
          DropdownButtonFormField<String>(
            value: method,
            decoration: const InputDecoration(labelText: 'Payment method'),
            items: const [
              DropdownMenuItem(value: 'bank_transfer', child: Text('Bank transfer')),
              DropdownMenuItem(value: 'pos', child: Text('POS')),
              DropdownMenuItem(value: 'cash', child: Text('Cash')),
              DropdownMenuItem(value: 'ussd', child: Text('USSD')),
              DropdownMenuItem(value: 'other', child: Text('Other')),
            ],
            onChanged: (v) => setDialog(() => method = v ?? method),
          ),
          DropdownButtonFormField<String>(
            value: funding,
            decoration: const InputDecoration(labelText: 'Funding source'),
            items: const [
              DropdownMenuItem(value: 'business', child: Text('Oma funds')),
              DropdownMenuItem(value: 'other', child: Text('Other funding')),
            ],
            onChanged: (v) => setDialog(() => funding = v ?? funding),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Save')),
        ],
      )),
    );
    if (values != true) return;
    await _run(() => widget.api.recordStockPurchasePayment(widget.purchaseId, {
      'operation_id': _uuid.v4(),
      'amount': amount.text.trim(),
      'exchange_rate': exchange.text.trim(),
      'currency': currency,
      'funding_source': funding,
      'payment_method': method,
      'transaction_reference': reference.text.trim(),
      'paid_at': paidDate.text.trim(),
    }));
  }

  Future<void> _expense(Map<String, dynamic> p) async {
    final amount = TextEditingController();
    final exchange = TextEditingController(text: p['exchange_rate'].toString());
    final description = TextEditingController();
    final paidDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final from = TextEditingController();
    final to = TextEditingController();
    final estimates = (p['expenses'] as List? ?? [])
        .where((x) => x['is_estimate'] == true && x['actual_expense_id'] == null)
        .map((x) => Map<String, dynamic>.from(x as Map)).toList();
    String category = 'shipping';
    String currency = p['currency']?.toString() ?? 'CNY';
    String fundingSource = 'business';
    bool isEstimate = false;
    int? actualizesId;
    final values = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Purchase expense'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: category,
            decoration: const InputDecoration(labelText: 'Expense type'),
            items: [
              const DropdownMenuItem(value: 'shipping', child: Text('Shipping')),
              const DropdownMenuItem(value: 'clearing', child: Text('Clearing')),
              const DropdownMenuItem(value: 'duty', child: Text('Duty')),
              const DropdownMenuItem(value: 'handling', child: Text('Handling')),
              if (p['storage_mode'] == 'actual')
                const DropdownMenuItem(value: 'storage', child: Text('Storage')),
              const DropdownMenuItem(value: 'other', child: Text('Other')),
            ],
            onChanged: (v) => setDialog(() => category = v ?? category),
          ),
          DropdownButtonFormField<String>(
            initialValue: currency,
            decoration: const InputDecoration(labelText: 'Currency'),
            items: const [
              DropdownMenuItem(value: 'CNY', child: Text('CNY')),
              DropdownMenuItem(value: 'NGN', child: Text('NGN')),
              DropdownMenuItem(value: 'USD', child: Text('USD')),
            ],
            onChanged: (v) => setDialog(() {
              currency = v ?? currency;
              if (currency == 'NGN') exchange.text = '1';
            }),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: isEstimate,
            title: const Text('Estimate only'),
            onChanged: (v) => setDialog(() { isEstimate = v ?? false; actualizesId = null; }),
          ),
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount')),
          TextField(controller: exchange, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Exchange rate')),
          TextField(controller: description, decoration: const InputDecoration(labelText: 'Description')),
          if (!isEstimate) ...[
            DropdownButtonFormField<String>(
              initialValue: fundingSource,
              decoration: const InputDecoration(labelText: 'Funding source'),
              items: const [
                DropdownMenuItem(value: 'business', child: Text('Oma funds')),
                DropdownMenuItem(value: 'other', child: Text('Other funding')),
              ],
              onChanged: (v) => setDialog(() => fundingSource = v ?? fundingSource),
            ),
            TextField(controller: paidDate, decoration: const InputDecoration(labelText: 'Paid date (YYYY-MM-DD)')),
            if (estimates.isNotEmpty)
              DropdownButtonFormField<int?>(
                initialValue: actualizesId,
                decoration: const InputDecoration(labelText: 'Replaces estimate'),
                items: [
                  const DropdownMenuItem<int?>(value: null, child: Text('No linked estimate')),
                  ...estimates.map((e) => DropdownMenuItem<int?>(
                    value: e['id'] as int,
                    child: Text(e['category'].toString() + ' • ₦' + e['amount_ngn'].toString()),
                  )),
                ],
                onChanged: (v) => setDialog(() => actualizesId = v),
              ),
          ],
          if (category == 'storage') ...[
            TextField(controller: from, decoration: const InputDecoration(labelText: 'Service from (YYYY-MM-DD)')),
            TextField(controller: to, decoration: const InputDecoration(labelText: 'Service to (YYYY-MM-DD)')),
          ],
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Save')),
        ],
      )),
    );
    if (values != true) return;
    await _run(() => widget.api.recordStockPurchaseExpense(widget.purchaseId, {
      'operation_id': _uuid.v4(),
      'category': category,
      'amount': amount.text.trim(),
      'exchange_rate': exchange.text.trim(),
      'currency': currency,
      'funding_source': isEstimate ? 'other' : fundingSource,
      'description': description.text.trim(),
      'is_estimate': isEstimate,
      if (!isEstimate) 'paid_at': paidDate.text.trim(),
      if (!isEstimate && actualizesId != null) 'actualizes_expense_id': actualizesId,
      if (category == 'storage' && from.text.trim().isNotEmpty) 'service_from': from.text.trim(),
      if (category == 'storage' && to.text.trim().isNotEmpty) 'service_to': to.text.trim(),
    }));
  }

  Future<void> _receive(Map<String, dynamic> p) async {
    final items = (p['items'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    if (items.isEmpty) return;
    int selected = items.first['id'] as int;
    final quantity = TextEditingController();
    final damaged = TextEditingController(text: '0');
    final arrivedDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final values = await showDialog<List<String>>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Receive stock'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<int>(
            value: selected,
            isExpanded: true,
            items: items.map((i) => DropdownMenuItem<int>(value: i['id'] as int, child: Text(i['product_name'].toString()))).toList(),
            onChanged: (v) => setDialog(() => selected = v ?? selected),
          ),
          TextField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity received')),
          TextField(controller: damaged, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Damaged quantity')),
          TextField(controller: arrivedDate, decoration: const InputDecoration(labelText: 'Arrival date (YYYY-MM-DD)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, [selected.toString(), quantity.text, damaged.text, arrivedDate.text]), child: const Text('Save')),
        ],
      )),
    );
    if (values == null) return;
    await _run(() => widget.api.receiveStock(widget.purchaseId, {
      'operation_id': _uuid.v4(),
      'purchase_item_id': int.parse(values[0]),
      'quantity_received': int.parse(values[1]),
      'quantity_damaged': int.parse(values[2]),
      'arrived_at': values[3],
    }));
  }

  Future<void> _saleReady(Map<String, dynamic> p) async {
    final receipts = (p['receipts'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final pending = receipts.where((r) =>
      (r['quantity_received'] as num).toInt() >
      (r['quantity_damaged'] as num).toInt() + (r['quantity_sale_ready'] as num).toInt()).toList();
    if (pending.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No received quantity is awaiting preparation.')));
      return;
    }
    int selected = pending.first['id'] as int;
    final quantity = TextEditingController();
    final readyDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final values = await showDialog<List<String>>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Mark sale-ready'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<int>(
            value: selected,
            isExpanded: true,
            items: pending.map((r) => DropdownMenuItem<int>(value: r['id'] as int, child: Text('Receipt #' + r['id'].toString()))).toList(),
            onChanged: (v) => setDialog(() => selected = v ?? selected),
          ),
          TextField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity ready')),
          TextField(controller: readyDate, decoration: const InputDecoration(labelText: 'Sale-ready date (YYYY-MM-DD)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, [selected.toString(), quantity.text, readyDate.text]), child: const Text('Save')),
        ],
      )),
    );
    if (values == null) return;
    await _run(() => widget.api.markStockSaleReady(widget.purchaseId, int.parse(values[0]), {'operation_id': _uuid.v4(), 'quantity': int.parse(values[1]), 'sale_ready_at': values[2]}));
  }

  Future<void> _run(Future<Map<String, dynamic>> Function() action) async {
    setState(() => busy = true);
    try {
      await action();
      await _refresh();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Stock record updated.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: future,
      builder: (context, snapshot) {
        if (!snapshot.hasData) return SizedBox(height: 320, child: Center(
          child: snapshot.hasError ? Text(userFacingError(snapshot.error!)) : const BrandLoader(),
        ));
        final p = snapshot.data!;
        final offline = p['offline_cache'] == true;
        final items = (p['items'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        final payments = (p['payments'] as List? ?? []);
        final expenses = (p['expenses'] as List? ?? []);
        final receipts = (p['receipts'] as List? ?? []);
        final lots = (p['lots'] as List? ?? []);
        final events = (p['events'] as List? ?? []);
        final summary = Map<String, dynamic>.from(p['cost_summary'] as Map? ?? {});
        return SizedBox(
          height: MediaQuery.sizeOf(context).height * .88,
          child: ListView(padding: const EdgeInsets.all(18), children: [
            Row(children: [
              Expanded(child: Text(p['reference'].toString() + ' • ' + p['supplier_name'].toString(),
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900))),
              if (offline) const Chip(label: Text('Offline copy')),
              if (busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            ]),
            Text(p['status'].toString() + ' • ' + p['currency'].toString() + ' ' + p['exchange_rate'].toString()),
            const SizedBox(height: 14),
            const Text('Products', style: TextStyle(fontWeight: FontWeight.w900)),
            ...items.map((i) => ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(i['product_name'].toString()),
              subtitle: Text(i['quantity_ordered'].toString() + ' ordered • ' + i['quantity_received'].toString() + ' received • ' + i['quantity_sale_ready'].toString() + ' sale-ready'),
              trailing: Text('₦' + ((double.tryParse(i['supplier_unit_cost'].toString()) ?? 0) * (double.tryParse(p['exchange_rate'].toString()) ?? 1)).toStringAsFixed(2)),
            )),
            const Divider(),
            const Text('Cost breakdown', style: TextStyle(fontWeight: FontWeight.w900)),
            _costLine('Supplier invoice', summary['supplier_invoice']),
            _costLine('Supplier paid', summary['supplier_paid']),
            _costLine('Supplier balance', summary['supplier_balance']),
            if ((double.tryParse(summary['supplier_credit']?.toString() ?? '0') ?? 0) > 0) _costLine('Supplier credit', summary['supplier_credit']),
            _costLine('Cost of received stock', summary['supplier_cost']),
            _costLine('Other expenses', summary['other_expenses']),
            _costLine('Capital locking', summary['capital_locking']),
            _costLine('Storage', summary['storage']),
            _costLine('Landed cost', summary['landed_cost'], bold: true),
            Text('Sale-ready units: ' + (summary['sale_ready_units'] ?? 0).toString() +
              ' • Available: ' + (summary['available_units'] ?? 0).toString()),
            if (lots.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text('Inventory lots (FIFO)', style: TextStyle(fontWeight: FontWeight.w900)),
              ...lots.map((lot) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(lot['product_name'].toString() + ' • ' + lot['remaining_quantity'].toString() + ' available'),
                subtitle: Text('Ready ' + lot['sale_ready_at'].toString()),
                trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('₦' + lot['unit_cost'].toString() + '/unit'),
                  if (lot['suggested_selling_price'] != null)
                    Text('Sell ₦' + lot['suggested_selling_price'].toString(), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                ]),
              )),
            ],
            if (events.isNotEmpty) ...[
              const Divider(),
              const Text('Activity', style: TextStyle(fontWeight: FontWeight.w900)),
              ...events.map((event) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history_rounded, size: 18),
                title: Text(event['event_type'].toString().replaceAll('_', ' ')),
                subtitle: Text((event['details'] ?? '').toString() + ' • ' + event['event_at'].toString()),
                trailing: event['actor'] == null ? null : Text(event['actor'].toString(), style: const TextStyle(fontSize: 11)),
              )),
            ],
            const Divider(),
            Text('Payments (' + payments.length.toString() + ')', style: const TextStyle(fontWeight: FontWeight.w900)),
            ...payments.map((x) => ListTile(dense: true, contentPadding: EdgeInsets.zero,
              title: Text('₦' + x['amount_ngn'].toString()),
              subtitle: Text(x['funding_source'].toString() + ' • ' + x['paid_at'].toString()))),
            Text('Expenses (' + expenses.length.toString() + ')', style: const TextStyle(fontWeight: FontWeight.w900)),
            ...expenses.map((x) => ListTile(dense: true, contentPadding: EdgeInsets.zero,
              title: Text(x['category'].toString() + (x['is_estimate'] == true ? ' estimate' : ' actual') + ' • ₦' + x['amount_ngn'].toString()),
              subtitle: Text((x['description'] ?? '').toString() + (x['paid_at'] == null ? '' : ' • ' + x['paid_at'].toString())))),
            Text('Receipts (' + receipts.length.toString() + ')', style: const TextStyle(fontWeight: FontWeight.w900)),
            ...receipts.map((x) => ListTile(dense: true, contentPadding: EdgeInsets.zero,
              title: Text('Receipt #' + x['id'].toString() + ' • ' + x['quantity_received'].toString() + ' received'),
              subtitle: Text(x['quantity_damaged'].toString() + ' damaged • ' + x['quantity_sale_ready'].toString() + ' sale-ready'))),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(onPressed: busy || offline ? null : () => _addItem(p), icon: const Icon(Icons.add_box_outlined), label: const Text('Add product')),
              OutlinedButton.icon(onPressed: busy || offline ? null : () => _payment(p), icon: const Icon(Icons.payments_outlined), label: const Text('Payment')),
              OutlinedButton.icon(onPressed: busy || offline ? null : () => _expense(p), icon: const Icon(Icons.receipt_long_outlined), label: const Text('Expense')),
              OutlinedButton.icon(onPressed: busy || offline ? null : () => _receive(p), icon: const Icon(Icons.inventory_2_outlined), label: const Text('Receive')),
              FilledButton.icon(onPressed: busy || offline ? null : () => _saleReady(p), icon: const Icon(Icons.check_circle_outline), label: const Text('Sale-ready')),
            ]),
          ]),
        );
      },
    );
  }
}


class _StockItemDraft {
  _StockItemDraft(this.productId);
  int productId;
  final quantity = TextEditingController(text: '1');
  final unitCost = TextEditingController();
  final storageRate = TextEditingController(text: '0');
}
).hasMatch(newValue.text)
                            ? newValue
                            : oldValue;
                      }),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Annual capital rate (%)',
                      helperText: '0–9,999.9999%',
                    ),
                  ),
                  DropdownButtonFormField<String>(
                    value: storageMode,
                    decoration: const InputDecoration(labelText: 'Storage method'),
                    items: const [
                      DropdownMenuItem(value: 'actual', child: Text('Actual invoice')),
                      DropdownMenuItem(value: 'rate', child: Text('CBM per day')),
                    ],
                    onChanged: (v) => setDialog(() => storageMode = v ?? 'actual'),
                  ),
                  const SizedBox(height: 14),
                  Row(children: [
                    const Expanded(child: Text('Products', style: TextStyle(fontWeight: FontWeight.w900))),
                    TextButton.icon(
                      onPressed: () => setDialog(() => itemDrafts.add(_StockItemDraft(_products.first['id'] as int))),
                      icon: const Icon(Icons.add, size: 17),
                      label: const Text('Add product'),
                    ),
                  ]),
                  ...itemDrafts.asMap().entries.map((entry) {
                    final index = entry.key;
                    final draft = entry.value;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(children: [
                          Row(children: [
                            Expanded(child: DropdownButtonFormField<int>(
                              value: draft.productId,
                              isExpanded: true,
                              decoration: InputDecoration(labelText: 'Product ' + (index + 1).toString()),
                              items: _products.map((p) => DropdownMenuItem<int>(
                                value: p['id'] as int,
                                child: Text(p['name'].toString(), overflow: TextOverflow.ellipsis),
                              )).toList(),
                              onChanged: (v) => setDialog(() => draft.productId = v ?? draft.productId),
                            )),
                            IconButton(
                              tooltip: 'Scan to select product',
                              onPressed: () async {
                                final id = await _scanProductId(_products);
                                if (id != null) setDialog(() => draft.productId = id);
                              },
                              icon: const Icon(Icons.document_scanner_outlined),
                            ),
                            if (itemDrafts.length > 1)
                              IconButton(
                                onPressed: () => setDialog(() => itemDrafts.removeAt(index)),
                                icon: const Icon(Icons.delete_outline_rounded),
                              ),
                          ]),
                          Row(children: [
                            Expanded(child: TextField(controller: draft.quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity'))),
                            const SizedBox(width: 8),
                            Expanded(child: TextField(controller: draft.unitCost, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Unit cost'))),
                          ]),
                          if (storageMode == 'rate')
                            TextField(controller: draft.storageRate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Storage / CBM / day')),
                        ]),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Create')),
          ],
        ),
      ),
    );
    if (saved != true) return;
    try {
      await widget.api.createStockPurchase({
        'operation_id': _uuid.v4(),
        'supplier_name': supplier.text.trim(),
        'supplier_phone': supplierPhone.text.trim(),
        'purchase_date': purchaseDate.text.trim(),
        'currency': currency,
        'exchange_rate': exchange.text.trim(),
        'capital_rate_percent': capital.text.trim(),
        'storage_mode': storageMode,
        'items': itemDrafts.map((draft) => {
          'product_id': draft.productId,
          'quantity_ordered': int.parse(draft.quantity.text),
          'supplier_unit_cost': draft.unitCost.text.trim(),
          'storage_rate_per_cbm_day': draft.storageRate.text.trim(),
        }).toList(),
      });
      await _reload();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(e))),
      );
    }
  }

  Future<void> _open(Map<String, dynamic> purchase) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _StockPurchaseDetails(
        api: widget.api,
        purchaseId: purchase['id'] as int,
        onChanged: _reload,
      ),
    );
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Stock intake'),
        actions: [
          IconButton(onPressed: _reload, icon: const Icon(Icons.refresh_rounded)),
          IconButton(onPressed: _newPurchase, tooltip: 'New purchase', icon: const Icon(Icons.add_box_rounded)),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newPurchase,
        icon: const Icon(Icons.add),
        label: const Text('New purchase'),
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _purchases,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.cloud_off_rounded, size: 40),
              const SizedBox(height: 10),
              const Text('Stock purchases unavailable', style: TextStyle(fontWeight: FontWeight.w800)),
              Text(userFacingError(snapshot.error!)),
              TextButton(onPressed: _reload, child: const Text('Retry')),
            ]),
          ));
          if (!snapshot.hasData) return const Center(child: BrandLoader());
          final rows = (snapshot.data!['purchases'] as List? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map)).toList();
          final offline = snapshot.data!['offline_cache'] == true;
          if (rows.isEmpty) return Center(child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.inventory_2_outlined, size: 54, color: scheme.primary),
              const SizedBox(height: 12),
              const Text('No stock purchases yet', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
              const Text('Create a purchase and update it as payments, costs and goods arrive.', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(onPressed: _newPurchase, icon: const Icon(Icons.add), label: const Text('New purchase')),
            ]),
          ));
          return RefreshIndicator(
            onRefresh: _reload,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 90),
              children: [
                if (offline)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: Chip(avatar: Icon(Icons.cloud_off_outlined, size: 17), label: Text('Offline copy • read only')),
                  ),
                ...rows.map((p) {
                final items = (p['items'] as List? ?? []);
                var ordered = 0;
                var ready = 0;
                for (final raw in items) {
                  final item = raw as Map;
                  ordered += (item['quantity_ordered'] as num? ?? 0).toInt();
                  ready += (item['quantity_sale_ready'] as num? ?? 0).toInt();
                }
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
                    leading: CircleAvatar(backgroundColor: scheme.primaryContainer, child: Icon(Icons.inventory_2_rounded, color: scheme.primary)),
                    title: Text(p['reference'].toString() + ' • ' + p['supplier_name'].toString(), style: const TextStyle(fontWeight: FontWeight.w900)),
                    subtitle: Text(ordered.toString() + ' ordered • ' + ready.toString() + ' sale-ready\n' + p['status'].toString()),
                    isThreeLine: true,
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _open(p),
                  ),
                );
              }).toList(),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StockPurchaseDetails extends StatefulWidget {
  const _StockPurchaseDetails({required this.api, required this.purchaseId, required this.onChanged});
  final ApiClient api;
  final int purchaseId;
  final Future<void> Function() onChanged;

  @override
  State<_StockPurchaseDetails> createState() => _StockPurchaseDetailsState();
}

Widget _costLine(String label, dynamic value, {bool bold = false}) {
  final amount = (double.tryParse(value?.toString() ?? '') ?? 0).toStringAsFixed(2);
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(children: [
      Expanded(child: Text(label, style: TextStyle(fontWeight: bold ? FontWeight.w900 : FontWeight.w500))),
      Text('₦' + amount, style: TextStyle(fontWeight: bold ? FontWeight.w900 : FontWeight.w600)),
    ]),
  );
}

class _StockPurchaseDetailsState extends State<_StockPurchaseDetails> {
  final _uuid = const Uuid();
  late Future<Map<String, dynamic>> future;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    future = _loadPurchase();
  }

  Future<int?> _scanProductId(List<Map<String, dynamic>> products) async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const BarcodeScannerPage()),
    );
    if (!mounted || code == null || code.trim().isEmpty) return null;
    final normalized = code.trim().toLowerCase();
    for (final product in products) {
      final barcode = (product['barcode'] ?? '').toString().trim().toLowerCase();
      final sku = (product['sku'] ?? '').toString().trim().toLowerCase();
      if (normalized == barcode || normalized == sku) {
        return product['id'] as int?;
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('No product matches scanned code "$code".')),
    );
    return null;
  }

  Future<Map<String, dynamic>> _loadPurchase() async {
    try {
      final purchase = await widget.api.stockPurchase(widget.purchaseId);
      await LocalDatabase.instance.cacheStockPurchases([purchase]);
      return purchase;
    } catch (_) {
      final cached = await LocalDatabase.instance.cachedStockPurchase(widget.purchaseId);
      if (cached == null) rethrow;
      return {...cached, 'offline_cache': true};
    }
  }

  Future<void> _refresh() async {
    setState(() => future = _loadPurchase());
    await future;
    await widget.onChanged();
  }

  Future<void> _addItem(Map<String, dynamic> p) async {
    final products = await widget.api.products(limit: 500);
    if (!mounted) return;
    if (products.isEmpty) return;
    int productId = products.first['id'] as int;
    final quantity = TextEditingController(text: '1');
    final unitCost = TextEditingController();
    final storageRate = TextEditingController(text: '0');
    final result = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Add purchase item'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(child: DropdownButtonFormField<int>(
              initialValue: productId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Product'),
              items: products.map((x) => DropdownMenuItem<int>(
                value: x['id'] as int, child: Text(x['name'].toString()),
              )).toList(),
              onChanged: (v) => setDialog(() => productId = v ?? productId),
            )),
            IconButton(
              tooltip: 'Scan to select product',
              onPressed: () async {
                final rows = products.map((x) => Map<String, dynamic>.from(x as Map)).toList();
                final id = await _scanProductId(rows);
                if (id != null) setDialog(() => productId = id);
              },
              icon: const Icon(Icons.document_scanner_outlined),
            ),
          ]),
          TextField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity')),
          TextField(controller: unitCost, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Unit cost')),
          if (p['storage_mode'] == 'rate')
            TextField(controller: storageRate, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Storage / CBM / day')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Add')),
        ],
      )),
    );
    if (result != true) return;
    await _run(() => widget.api.addStockPurchaseItem(widget.purchaseId, {
      'operation_id': _uuid.v4(), 'product_id': productId,
      'quantity_ordered': int.parse(quantity.text),
      'supplier_unit_cost': unitCost.text.trim(),
      'storage_rate_per_cbm_day': storageRate.text.trim(),
    }));
  }

  Future<void> _payment(Map<String, dynamic> p) async {
    final amount = TextEditingController();
    final exchange = TextEditingController(text: p['exchange_rate'].toString());
    final reference = TextEditingController();
    final paidDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    String currency = p['currency']?.toString() ?? 'CNY';
    String method = 'bank_transfer';
    String funding = 'business';
    final values = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Supplier payment'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: currency,
            decoration: const InputDecoration(labelText: 'Currency'),
            items: const [
              DropdownMenuItem(value: 'CNY', child: Text('CNY')),
              DropdownMenuItem(value: 'NGN', child: Text('NGN')),
              DropdownMenuItem(value: 'USD', child: Text('USD')),
            ],
            onChanged: (v) => setDialog(() {
              currency = v ?? currency;
              if (currency == 'NGN') exchange.text = '1';
            }),
          ),
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount')),
          TextField(controller: exchange, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Exchange rate')),
          TextField(controller: reference, decoration: const InputDecoration(labelText: 'Reference')),
          TextField(controller: paidDate, decoration: const InputDecoration(labelText: 'Payment date (YYYY-MM-DD)')),
          DropdownButtonFormField<String>(
            value: method,
            decoration: const InputDecoration(labelText: 'Payment method'),
            items: const [
              DropdownMenuItem(value: 'bank_transfer', child: Text('Bank transfer')),
              DropdownMenuItem(value: 'pos', child: Text('POS')),
              DropdownMenuItem(value: 'cash', child: Text('Cash')),
              DropdownMenuItem(value: 'ussd', child: Text('USSD')),
              DropdownMenuItem(value: 'other', child: Text('Other')),
            ],
            onChanged: (v) => setDialog(() => method = v ?? method),
          ),
          DropdownButtonFormField<String>(
            value: funding,
            decoration: const InputDecoration(labelText: 'Funding source'),
            items: const [
              DropdownMenuItem(value: 'business', child: Text('Oma funds')),
              DropdownMenuItem(value: 'other', child: Text('Other funding')),
            ],
            onChanged: (v) => setDialog(() => funding = v ?? funding),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Save')),
        ],
      )),
    );
    if (values != true) return;
    await _run(() => widget.api.recordStockPurchasePayment(widget.purchaseId, {
      'operation_id': _uuid.v4(),
      'amount': amount.text.trim(),
      'exchange_rate': exchange.text.trim(),
      'currency': currency,
      'funding_source': funding,
      'payment_method': method,
      'transaction_reference': reference.text.trim(),
      'paid_at': paidDate.text.trim(),
    }));
  }

  Future<void> _expense(Map<String, dynamic> p) async {
    final amount = TextEditingController();
    final exchange = TextEditingController(text: p['exchange_rate'].toString());
    final description = TextEditingController();
    final paidDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final from = TextEditingController();
    final to = TextEditingController();
    final estimates = (p['expenses'] as List? ?? [])
        .where((x) => x['is_estimate'] == true && x['actual_expense_id'] == null)
        .map((x) => Map<String, dynamic>.from(x as Map)).toList();
    String category = 'shipping';
    String currency = p['currency']?.toString() ?? 'CNY';
    String fundingSource = 'business';
    bool isEstimate = false;
    int? actualizesId;
    final values = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Purchase expense'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: category,
            decoration: const InputDecoration(labelText: 'Expense type'),
            items: [
              const DropdownMenuItem(value: 'shipping', child: Text('Shipping')),
              const DropdownMenuItem(value: 'clearing', child: Text('Clearing')),
              const DropdownMenuItem(value: 'duty', child: Text('Duty')),
              const DropdownMenuItem(value: 'handling', child: Text('Handling')),
              if (p['storage_mode'] == 'actual')
                const DropdownMenuItem(value: 'storage', child: Text('Storage')),
              const DropdownMenuItem(value: 'other', child: Text('Other')),
            ],
            onChanged: (v) => setDialog(() => category = v ?? category),
          ),
          DropdownButtonFormField<String>(
            initialValue: currency,
            decoration: const InputDecoration(labelText: 'Currency'),
            items: const [
              DropdownMenuItem(value: 'CNY', child: Text('CNY')),
              DropdownMenuItem(value: 'NGN', child: Text('NGN')),
              DropdownMenuItem(value: 'USD', child: Text('USD')),
            ],
            onChanged: (v) => setDialog(() {
              currency = v ?? currency;
              if (currency == 'NGN') exchange.text = '1';
            }),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: isEstimate,
            title: const Text('Estimate only'),
            onChanged: (v) => setDialog(() { isEstimate = v ?? false; actualizesId = null; }),
          ),
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount')),
          TextField(controller: exchange, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Exchange rate')),
          TextField(controller: description, decoration: const InputDecoration(labelText: 'Description')),
          if (!isEstimate) ...[
            DropdownButtonFormField<String>(
              initialValue: fundingSource,
              decoration: const InputDecoration(labelText: 'Funding source'),
              items: const [
                DropdownMenuItem(value: 'business', child: Text('Oma funds')),
                DropdownMenuItem(value: 'other', child: Text('Other funding')),
              ],
              onChanged: (v) => setDialog(() => fundingSource = v ?? fundingSource),
            ),
            TextField(controller: paidDate, decoration: const InputDecoration(labelText: 'Paid date (YYYY-MM-DD)')),
            if (estimates.isNotEmpty)
              DropdownButtonFormField<int?>(
                initialValue: actualizesId,
                decoration: const InputDecoration(labelText: 'Replaces estimate'),
                items: [
                  const DropdownMenuItem<int?>(value: null, child: Text('No linked estimate')),
                  ...estimates.map((e) => DropdownMenuItem<int?>(
                    value: e['id'] as int,
                    child: Text(e['category'].toString() + ' • ₦' + e['amount_ngn'].toString()),
                  )),
                ],
                onChanged: (v) => setDialog(() => actualizesId = v),
              ),
          ],
          if (category == 'storage') ...[
            TextField(controller: from, decoration: const InputDecoration(labelText: 'Service from (YYYY-MM-DD)')),
            TextField(controller: to, decoration: const InputDecoration(labelText: 'Service to (YYYY-MM-DD)')),
          ],
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Save')),
        ],
      )),
    );
    if (values != true) return;
    await _run(() => widget.api.recordStockPurchaseExpense(widget.purchaseId, {
      'operation_id': _uuid.v4(),
      'category': category,
      'amount': amount.text.trim(),
      'exchange_rate': exchange.text.trim(),
      'currency': currency,
      'funding_source': isEstimate ? 'other' : fundingSource,
      'description': description.text.trim(),
      'is_estimate': isEstimate,
      if (!isEstimate) 'paid_at': paidDate.text.trim(),
      if (!isEstimate && actualizesId != null) 'actualizes_expense_id': actualizesId,
      if (category == 'storage' && from.text.trim().isNotEmpty) 'service_from': from.text.trim(),
      if (category == 'storage' && to.text.trim().isNotEmpty) 'service_to': to.text.trim(),
    }));
  }

  Future<void> _receive(Map<String, dynamic> p) async {
    final items = (p['items'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    if (items.isEmpty) return;
    int selected = items.first['id'] as int;
    final quantity = TextEditingController();
    final damaged = TextEditingController(text: '0');
    final arrivedDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final values = await showDialog<List<String>>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Receive stock'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<int>(
            value: selected,
            isExpanded: true,
            items: items.map((i) => DropdownMenuItem<int>(value: i['id'] as int, child: Text(i['product_name'].toString()))).toList(),
            onChanged: (v) => setDialog(() => selected = v ?? selected),
          ),
          TextField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity received')),
          TextField(controller: damaged, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Damaged quantity')),
          TextField(controller: arrivedDate, decoration: const InputDecoration(labelText: 'Arrival date (YYYY-MM-DD)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, [selected.toString(), quantity.text, damaged.text, arrivedDate.text]), child: const Text('Save')),
        ],
      )),
    );
    if (values == null) return;
    await _run(() => widget.api.receiveStock(widget.purchaseId, {
      'operation_id': _uuid.v4(),
      'purchase_item_id': int.parse(values[0]),
      'quantity_received': int.parse(values[1]),
      'quantity_damaged': int.parse(values[2]),
      'arrived_at': values[3],
    }));
  }

  Future<void> _saleReady(Map<String, dynamic> p) async {
    final receipts = (p['receipts'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final pending = receipts.where((r) =>
      (r['quantity_received'] as num).toInt() >
      (r['quantity_damaged'] as num).toInt() + (r['quantity_sale_ready'] as num).toInt()).toList();
    if (pending.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No received quantity is awaiting preparation.')));
      return;
    }
    int selected = pending.first['id'] as int;
    final quantity = TextEditingController();
    final readyDate = TextEditingController(text: DateTime.now().toIso8601String().substring(0, 10));
    final values = await showDialog<List<String>>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Mark sale-ready'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<int>(
            value: selected,
            isExpanded: true,
            items: pending.map((r) => DropdownMenuItem<int>(value: r['id'] as int, child: Text('Receipt #' + r['id'].toString()))).toList(),
            onChanged: (v) => setDialog(() => selected = v ?? selected),
          ),
          TextField(controller: quantity, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Quantity ready')),
          TextField(controller: readyDate, decoration: const InputDecoration(labelText: 'Sale-ready date (YYYY-MM-DD)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, [selected.toString(), quantity.text, readyDate.text]), child: const Text('Save')),
        ],
      )),
    );
    if (values == null) return;
    await _run(() => widget.api.markStockSaleReady(widget.purchaseId, int.parse(values[0]), {'operation_id': _uuid.v4(), 'quantity': int.parse(values[1]), 'sale_ready_at': values[2]}));
  }

  Future<void> _run(Future<Map<String, dynamic>> Function() action) async {
    setState(() => busy = true);
    try {
      await action();
      await _refresh();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Stock record updated.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: future,
      builder: (context, snapshot) {
        if (!snapshot.hasData) return SizedBox(height: 320, child: Center(
          child: snapshot.hasError ? Text(userFacingError(snapshot.error!)) : const BrandLoader(),
        ));
        final p = snapshot.data!;
        final offline = p['offline_cache'] == true;
        final items = (p['items'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        final payments = (p['payments'] as List? ?? []);
        final expenses = (p['expenses'] as List? ?? []);
        final receipts = (p['receipts'] as List? ?? []);
        final lots = (p['lots'] as List? ?? []);
        final events = (p['events'] as List? ?? []);
        final summary = Map<String, dynamic>.from(p['cost_summary'] as Map? ?? {});
        return SizedBox(
          height: MediaQuery.sizeOf(context).height * .88,
          child: ListView(padding: const EdgeInsets.all(18), children: [
            Row(children: [
              Expanded(child: Text(p['reference'].toString() + ' • ' + p['supplier_name'].toString(),
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900))),
              if (offline) const Chip(label: Text('Offline copy')),
              if (busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            ]),
            Text(p['status'].toString() + ' • ' + p['currency'].toString() + ' ' + p['exchange_rate'].toString()),
            const SizedBox(height: 14),
            const Text('Products', style: TextStyle(fontWeight: FontWeight.w900)),
            ...items.map((i) => ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(i['product_name'].toString()),
              subtitle: Text(i['quantity_ordered'].toString() + ' ordered • ' + i['quantity_received'].toString() + ' received • ' + i['quantity_sale_ready'].toString() + ' sale-ready'),
              trailing: Text('₦' + ((double.tryParse(i['supplier_unit_cost'].toString()) ?? 0) * (double.tryParse(p['exchange_rate'].toString()) ?? 1)).toStringAsFixed(2)),
            )),
            const Divider(),
            const Text('Cost breakdown', style: TextStyle(fontWeight: FontWeight.w900)),
            _costLine('Supplier invoice', summary['supplier_invoice']),
            _costLine('Supplier paid', summary['supplier_paid']),
            _costLine('Supplier balance', summary['supplier_balance']),
            if ((double.tryParse(summary['supplier_credit']?.toString() ?? '0') ?? 0) > 0) _costLine('Supplier credit', summary['supplier_credit']),
            _costLine('Cost of received stock', summary['supplier_cost']),
            _costLine('Other expenses', summary['other_expenses']),
            _costLine('Capital locking', summary['capital_locking']),
            _costLine('Storage', summary['storage']),
            _costLine('Landed cost', summary['landed_cost'], bold: true),
            Text('Sale-ready units: ' + (summary['sale_ready_units'] ?? 0).toString() +
              ' • Available: ' + (summary['available_units'] ?? 0).toString()),
            if (lots.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text('Inventory lots (FIFO)', style: TextStyle(fontWeight: FontWeight.w900)),
              ...lots.map((lot) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(lot['product_name'].toString() + ' • ' + lot['remaining_quantity'].toString() + ' available'),
                subtitle: Text('Ready ' + lot['sale_ready_at'].toString()),
                trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('₦' + lot['unit_cost'].toString() + '/unit'),
                  if (lot['suggested_selling_price'] != null)
                    Text('Sell ₦' + lot['suggested_selling_price'].toString(), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                ]),
              )),
            ],
            if (events.isNotEmpty) ...[
              const Divider(),
              const Text('Activity', style: TextStyle(fontWeight: FontWeight.w900)),
              ...events.map((event) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history_rounded, size: 18),
                title: Text(event['event_type'].toString().replaceAll('_', ' ')),
                subtitle: Text((event['details'] ?? '').toString() + ' • ' + event['event_at'].toString()),
                trailing: event['actor'] == null ? null : Text(event['actor'].toString(), style: const TextStyle(fontSize: 11)),
              )),
            ],
            const Divider(),
            Text('Payments (' + payments.length.toString() + ')', style: const TextStyle(fontWeight: FontWeight.w900)),
            ...payments.map((x) => ListTile(dense: true, contentPadding: EdgeInsets.zero,
              title: Text('₦' + x['amount_ngn'].toString()),
              subtitle: Text(x['funding_source'].toString() + ' • ' + x['paid_at'].toString()))),
            Text('Expenses (' + expenses.length.toString() + ')', style: const TextStyle(fontWeight: FontWeight.w900)),
            ...expenses.map((x) => ListTile(dense: true, contentPadding: EdgeInsets.zero,
              title: Text(x['category'].toString() + (x['is_estimate'] == true ? ' estimate' : ' actual') + ' • ₦' + x['amount_ngn'].toString()),
              subtitle: Text((x['description'] ?? '').toString() + (x['paid_at'] == null ? '' : ' • ' + x['paid_at'].toString())))),
            Text('Receipts (' + receipts.length.toString() + ')', style: const TextStyle(fontWeight: FontWeight.w900)),
            ...receipts.map((x) => ListTile(dense: true, contentPadding: EdgeInsets.zero,
              title: Text('Receipt #' + x['id'].toString() + ' • ' + x['quantity_received'].toString() + ' received'),
              subtitle: Text(x['quantity_damaged'].toString() + ' damaged • ' + x['quantity_sale_ready'].toString() + ' sale-ready'))),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(onPressed: busy || offline ? null : () => _addItem(p), icon: const Icon(Icons.add_box_outlined), label: const Text('Add product')),
              OutlinedButton.icon(onPressed: busy || offline ? null : () => _payment(p), icon: const Icon(Icons.payments_outlined), label: const Text('Payment')),
              OutlinedButton.icon(onPressed: busy || offline ? null : () => _expense(p), icon: const Icon(Icons.receipt_long_outlined), label: const Text('Expense')),
              OutlinedButton.icon(onPressed: busy || offline ? null : () => _receive(p), icon: const Icon(Icons.inventory_2_outlined), label: const Text('Receive')),
              FilledButton.icon(onPressed: busy || offline ? null : () => _saleReady(p), icon: const Icon(Icons.check_circle_outline), label: const Text('Sale-ready')),
            ]),
          ]),
        );
      },
    );
  }
}


class _StockItemDraft {
  _StockItemDraft(this.productId);
  int productId;
  final quantity = TextEditingController(text: '1');
  final unitCost = TextEditingController();
  final storageRate = TextEditingController(text: '0');
}

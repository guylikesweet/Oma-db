import 'package:flutter/material.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/sync_repository.dart';
import '../../journey_widgets.dart';
import 'batches_page.dart';
import 'deliveries_page.dart';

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



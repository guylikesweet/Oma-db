import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/sync_repository.dart';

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


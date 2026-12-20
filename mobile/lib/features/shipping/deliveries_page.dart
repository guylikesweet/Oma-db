import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/sync_repository.dart';
import 'delivery_detail_page.dart';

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

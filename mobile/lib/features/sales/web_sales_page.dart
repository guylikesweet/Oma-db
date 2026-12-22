import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../brand_loader.dart';
import '../../core/biometric_guard.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/app_session.dart';
import '../../data/local_database.dart';
import '../../data/sync_repository.dart';
import '../../invoice_actions.dart';
import '../../new_sale_page.dart';
import '../../widgets/feature_hero.dart';
import 'arrival_notice.dart';
import 'sale_payments_page.dart';

class WebSalesPage extends StatefulWidget {
  const WebSalesPage({super.key, required this.api, required this.repo});

  final ApiClient api;
  final SyncRepository repo;

  @override
  State<WebSalesPage> createState() => _WebSalesPageState();
}

class _WebSalesPageState extends State<WebSalesPage> {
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
      if (kIsWeb) {
        rows = await widget.api.sales();
      } else {
        // Sync first, then refresh the sales list from the authoritative API.
        // Payment rows are related records and are not part of the ordinary
        // sale delta payload, so a delta-only SQLite snapshot can retain stale
        // amount_paid/product_balance values after an installment is recorded.
        try {
          await widget.repo.syncOnce();
        } catch (_) {
          // The authenticated full-history endpoint below is the recovery path.
        }

        try {
          final remote = await widget.api.sales();
          for (final raw in remote) {
            if (raw is Map) {
              await LocalDatabase.instance.upsertSaleFromResponse(
                Map<String, dynamic>.from(raw),
              );
            }
          }
          // Use the response directly so the ledger always shows current
          // payment totals, including verified partial payments.
          rows = remote;
        } catch (_) {
          // Keep the last local snapshot available when offline. Its raw_json
          // holds the most recent full API response and is merged below.
          final db = await LocalDatabase.instance.db;
          final cached = await db.query('sales', orderBy: 'id DESC');
          rows = cached.map((row) {
            final local = Map<String, dynamic>.from(row);
            final rawJson = local['raw_json']?.toString();
            if (rawJson == null || rawJson.isEmpty) return local;
            try {
              final decoded = Map<String, dynamic>.from(
                jsonDecode(rawJson) as Map,
              );
              return <String, dynamic>{...decoded, ...local};
            } catch (_) {
              return local;
            }
          }).toList();
        }
      }
    } catch (error) {
      loadError = userFacingError(error);
    }

    if (mounted) {
      setState(() => busy = false);
    }
  }

  Future<void> changeStatus(int id, String current) async {
    String selected = const ['New', 'Packed', 'Shipped', 'Delivered', 'Cancelled'].contains(current)
        ? current
        : 'New';

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Update status'),
              content: DropdownButtonFormField<String>(
                initialValue: selected,
                items: const [
                  'New',
                  'Packed',
                  'Shipped',
                  'Delivered',
                  'Cancelled',
                ]
                    .map(
                      (value) => DropdownMenuItem(
                        value: value,
                        child: Text(value),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    setDialogState(
                      () => selected = value,
                    );
                  }
                },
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
      },
    );

    if (ok != true) return;

    try {
      if (kIsWeb) {
        await widget.api.updateSaleStatus(id, {'status': selected});
      } else {
        await widget.repo.queueSaleStatus(id, selected);
        await widget.repo.syncOnce();
      }

      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> changePaymentStatus(int id, String current) async {
    String selected =
        ['Paid', 'Pending', 'Refunded'].contains(current) ? current : 'Pending';

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Update payment status'),
              content: DropdownButtonFormField<String>(
                initialValue: selected,
                items: const [
                  'Paid',
                  'Pending',
                  'Refunded',
                ]
                    .map(
                      (value) => DropdownMenuItem(
                        value: value,
                        child: Text(value),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    setDialogState(
                      () => selected = value,
                    );
                  }
                },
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
      },
    );

    if (ok != true) return;

    try {
      if (kIsWeb) {
        await widget.api.updateSaleStatus(id, {'payment_status': selected});
      } else {
        await widget.repo.queuePaymentStatus(id, selected);
        await widget.repo.syncOnce();
      }

      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> settleShipping(int id) async {
    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before settling shipping for this sale.',
    )) return;

    try {
      if (kIsWeb) {
        await widget.api.settleShipping(id, {});
      } else {
        await widget.repo.queueSettleShipping(id);
        await widget.repo.syncOnce();
      }
      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  // Share and print both go through one popup so each is a fresh tap
  // (see invoice_actions.dart for why that matters).
  Future<void> shareInvoice(int id) =>
      showInvoiceDialog(context, widget.api, id);

  Future<void> printInvoice(int id) =>
      showInvoiceDialog(context, widget.api, id);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sales'),
        actions: [
          IconButton(
            tooltip: 'New stock sale',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => NewSalePage(
                  stocked: true,
                ),
              ),
            ).then((_) => load()),
            icon: const Icon(Icons.inventory_2_outlined),
          ),
          IconButton(
            tooltip: 'New preorder sale',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const NewSalePage(),
              ),
            ).then((_) => load()),
            icon: const Icon(Icons.add_shopping_cart),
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
: rows.isEmpty
            ? ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                children: [
                  OmaFeatureHero(
                    eyebrow: 'TRADE PERFORMANCE',
                    title: 'Orders & sales',
                    subtitle: '0 orders in your workspace',
                    icon: Icons.receipt_long_rounded,
                  ),
                  const SizedBox(height: 16),
                  if (loadError != null)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          children: [
                            Icon(
                              Icons.cloud_off_rounded,
                              size: 38,
                              color: Theme.of(context).colorScheme.error,
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'Sales could not be loaded',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 15,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              loadError!,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: load,
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('Try again'),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 18),
                        child: Column(children: [
                          Icon(Icons.receipt_long_outlined, size: 38,
                            color: Theme.of(context).colorScheme.primary),
                          const SizedBox(height: 10),
                          const Text('No sales yet',
                            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                          const SizedBox(height: 4),
                          Text('Create a preorder or stock sale to start tracking orders.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant,
                              fontSize: 12)),
                        ]),
                      ),
                    ),
                ],
              )
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
                itemCount: rows.length + 1 + (loadError == null ? 0 : 1),
                itemBuilder: (_, index) {
                  if (index == 0) return OmaFeatureHero(
                    eyebrow: 'TRADE PERFORMANCE',
                    title: 'Orders & sales',
                    subtitle: '${rows.length} order${rows.length == 1 ? '' : 's'} in your workspace',
                    icon: Icons.receipt_long_rounded,
                  );
                  if (loadError != null && index == 1) {
                    return Card(
                      child: ListTile(
                        leading: Icon(
                          Icons.cloud_off_rounded,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        title: const Text('Showing saved sales'),
                        subtitle: Text(loadError!),
                        trailing: IconButton(
                          tooltip: 'Retry loading sales',
                          onPressed: load,
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ),
                    );
                  }
                  final sale =
                      Map<String, dynamic>.from(
                    rows[index - 1 - (loadError == null ? 0 : 1)] as Map,
                  );

                  return Card(
                    child: ListTile(
                      title: Text(
                        '${sale['order_id'] ?? '#${sale['id']}'}'
                        ' • ${sale['customer_name'] ?? ''}',
                      ),
                      subtitle: Text(
                        '${sale['journey_label'] ?? sale['order_status'] ?? ''}'
                        ' • ${sale['payment_status'] ?? ''}'
                        ' • Paid ₦${sale['amount_paid'] ?? 0}'
                        ' • Balance ₦${sale['product_balance'] ?? sale['subtotal_amount'] ?? 0}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Generate receipt',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => shareInvoice(sale['id'] as int),
                            icon: const Icon(Icons.receipt_long_outlined),
                          ),
                          PopupMenuButton<String>(
                            onSelected: (value) async {
                              if (value == 'status') {
                                await changeStatus(
                                  sale['id'] as int,
                                  '${sale['order_status'] ?? ''}',
                                );
                              }
                              if (value == 'payments') {
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => SalePaymentsPage(
                                      api: widget.api,
                                      saleId: sale['id'] as int,
                                      isAdmin: AppSession.isAdmin,
                                    ),
                                  ),
                                );
                                await load();
                              }
                              if (value == 'settle') {
                                await settleShipping(sale['id'] as int);
                              }
                              if (value == 'notify') {
                                await openArrivalNotice(
                                  context,
                                  widget.api,
                                  sale['id'] as int,
                                );
                              }
                            },
                            itemBuilder: (_) => [
                              const PopupMenuItem(
                                value: 'status',
                                child: Text('Update status'),
                              ),
                              if ((sale['sale_type'] ?? 'preorder') != 'stock')
                                const PopupMenuItem(
                                  value: 'payments',
                                  child: Text('Pay Small Small / Payment history'),
                                ),
                              if (sale['batch_id'] != null &&
                                  sale['shipping_payment_settled'] != true)
                                const PopupMenuItem(
                                  value: 'settle',
                                  child: Text('Settle shipping'),
                                ),
                              // actual_shipping_cost is filled after batch arrival.
                              if (sale['batch_id'] != null &&
                                  sale['shipping_payment_settled'] != true)
                                const PopupMenuItem(
                                  value: 'notify',
                                  child: Text('Notify customer on WhatsApp'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}



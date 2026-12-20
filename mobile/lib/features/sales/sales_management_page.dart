import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../brand_loader.dart';
import '../../core/biometric_guard.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/app_session.dart';
import '../../data/local_database.dart';
import '../../data/sync_repository.dart';
import '../../invoice_actions.dart';
import 'arrival_notice.dart';
import '../../journey_widgets.dart';
import '../../new_sale_page.dart';
import '../../widgets/feature_hero.dart';

String _money(dynamic value) {
  if (value == null) return '₦0.00';
  final number = value is num ? value : num.tryParse('$value') ?? 0;
  return '₦${number.toStringAsFixed(2)}';
}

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
        // Sync first for normal operation, but do not let an empty/stale
        // SQLite snapshot hide server sales when bootstrap or delta sync fails.
        try {
          await widget.repo.syncOnce();
        } catch (_) {
          // The authenticated full-history endpoint below is the recovery path.
        }
        final db = await LocalDatabase.instance.db;
        rows = await db.query('sales', orderBy: 'id DESC');
        if (rows.isEmpty) {
          final remote = await widget.api.sales();
          for (final raw in remote) {
            if (raw is Map) {
              await LocalDatabase.instance.upsertSaleFromResponse(
                Map<String, dynamic>.from(raw),
              );
            }
          }
          rows = await db.query('sales', orderBy: 'id DESC');
          if (rows.isEmpty) rows = remote;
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


class SalePaymentsPage extends StatefulWidget {
  const SalePaymentsPage({super.key, required this.api, required this.saleId, required this.isAdmin});
  final ApiClient api;
  final int saleId;
  final bool isAdmin;
  @override
  State<SalePaymentsPage> createState() => _SalePaymentsPageState();
}

class _SalePaymentsPageState extends State<SalePaymentsPage> {
  Map<String, dynamic>? data;
  bool busy = true;
  String? error;

  @override
  void initState() { super.initState(); load(); }

  Future<void> load() async {
    try {
      final value = await widget.api.salePayments(widget.saleId);
      if (mounted) setState(() { data = value; error = null; });
    } catch (e) {
      if (mounted) setState(() => error = userFacingError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> addPayment() async {
    final amount = TextEditingController();
    final reference = TextEditingController();
    final session = TextEditingController();
    bool verified = false;
    final minimum = (data?['minimum_first_payment'] as num?)?.toDouble() ?? 0;
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, setDialogState) => AlertDialog(
        title: const Text('Record verified bank transfer'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('First payment minimum: NGN ${minimum.toStringAsFixed(0)}. Later payments can be any amount up to the outstanding product balance.'),
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount received (NGN)')),
          TextField(controller: reference, decoration: const InputDecoration(labelText: 'Bank transaction reference')),
          TextField(controller: session, decoration: const InputDecoration(labelText: 'Session ID (optional)')),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: verified,
            onChanged: (v) => setDialogState(() => verified = v == true),
            title: const Text('I have checked the bank account and verified this transfer.'),
            controlAffinity: ListTileControlAffinity.leading,
          ),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Record payment')),
        ],
      )),
    );
    if (result != true) return;
    final parsed = double.tryParse(amount.text.replaceAll(',', '').trim());
    if (parsed == null || parsed <= 0 || reference.text.trim().isEmpty || !verified) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a valid amount and reference, then confirm the transfer was verified.')));
      return;
    }
    try {
      await widget.api.recordSalePayment(widget.saleId, amount: parsed, transactionReference: reference.text.trim(), sessionId: session.text.trim(), verificationConfirmed: verified);
      await load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Verified payment recorded.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    }
  }

  Future<void> voidPayment(Map<String, dynamic> payment) async {
    if (!widget.isAdmin || payment['voided_at'] != null) return;
    final reason = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Void this payment?'),
        content: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('NGN ${payment['amount']} • Ref: ${payment['transaction_reference'] ?? '—'}'),
            const SizedBox(height: 8),
            const Text('Only continue if this payment was recorded by mistake and the money was not received. The original record remains in the audit history.'),
            const SizedBox(height: 12),
            TextField(controller: reason, minLines: 2, maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Correction reason',
                hintText: 'Duplicate entry; only one transfer was received.',
                border: OutlineInputBorder(),
              )),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(dialogContext).colorScheme.error),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Void payment'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (reason.text.trim().length < 10) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a reason of at least 10 characters.')),
      );
      return;
    }
    try {
      await widget.api.voidSalePayment(widget.saleId, payment['id'] as int, reason: reason.text.trim());
      await load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Payment voided. The balance has been recalculated.')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(e))),
      );
    }
  }

  Future<void> shareReceipt(Map<String, dynamic> payment) async {
    try {
      final id = payment['id'] as int;
      final bytes = await widget.api.paymentReceipt(widget.saleId, id);
      await Share.shareXFiles([XFile.fromData(bytes, mimeType: 'image/png', name: 'payment-receipt-$id.png')],
        text: 'Oma payment receipt • Order ${data?['order_id'] ?? widget.saleId} • NGN ${payment['amount']}');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final payments = (data?['payments'] as List?) ?? const [];
    final activePaymentCount = payments.where((raw) {
      final payment = Map<String, dynamic>.from(raw as Map);
      return payment['voided_at'] == null;
    }).length;
    final totalAmount = (data?['total'] as num?)?.toDouble() ?? 0;
    final paidAmount = (data?['amount_paid'] as num?)?.toDouble() ?? 0;
    final paymentProgress = totalAmount <= 0 ? 0.0 : (paidAmount / totalAmount).clamp(0.0, 1.0).toDouble();
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Pay Small Small'), actions: [IconButton(onPressed: load, icon: const Icon(Icons.refresh))]),
      floatingActionButton: data != null &&
              (data!['outstanding'] as num? ?? 0) > 0 &&
              activePaymentCount < 3
          ? FloatingActionButton.extended(onPressed: addPayment, icon: const Icon(Icons.add), label: const Text('Record payment'))
          : null,
      body: busy ? const Center(child: BrandLoader()) : error != null ? Center(child: Text(error!)) : RefreshIndicator(
        onRefresh: load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 90), children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [scheme.primary, scheme.primary.withValues(alpha: .84)],
              ),
              borderRadius: BorderRadius.circular(23),
              boxShadow: [BoxShadow(color: scheme.primary.withValues(alpha: .15), blurRadius: 20, offset: const Offset(0, 8))],
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.account_balance_wallet_rounded, color: Colors.white, size: 22),
                const SizedBox(width: 9),
                const Expanded(child: Text('PAY SMALL SMALL', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.1))),
                Text('Order ${data?['order_id'] ?? widget.saleId}', style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: 18),
              const Text('Outstanding balance', style: TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(_money(data?['outstanding']), style: const TextStyle(color: Colors.white, fontSize: 29, fontWeight: FontWeight.w900, letterSpacing: -.8)),
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: LinearProgressIndicator(value: paymentProgress, minHeight: 7, backgroundColor: Colors.white.withValues(alpha: .2), color: Colors.white),
              ),
              const SizedBox(height: 8),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text('${(paymentProgress * 100).round()}% paid', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
                Text('${_money(data?['amount_paid'])} of ${_money(data?['total'])}', style: const TextStyle(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.w600)),
              ]),
              const SizedBox(height: 17),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: scheme.surfaceContainerLowest, borderRadius: BorderRadius.circular(15)),
                child: Column(children: [
                  _summary('Product total', data?['total']),
                  _summary('Payments received', data?['amount_paid']),
                  _summary('Outstanding product balance', data?['outstanding']),
                  Text('Shipping is separate and is not included in this balance.', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 10)),
                  if (data?['minimum_first_payment'] != null)
                    _summary('Minimum first payment', data?['minimum_first_payment']),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          Text('Payment history', style: Theme.of(context).textTheme.titleMedium),
          if (payments.isEmpty) const Padding(padding: EdgeInsets.all(18), child: Text('No payments recorded yet.')),
          ...payments.map((raw) {
            final p = Map<String, dynamic>.from(raw as Map);
            final isVoided = p['voided_at'] != null;
            return Card(
              child: ListTile(
                leading: Icon(isVoided ? Icons.block_rounded : Icons.verified_outlined,
                  color: isVoided ? scheme.error : scheme.primary),
                title: Text(
                  'NGN ${(p['amount'] as num?)?.toStringAsFixed(2) ?? p['amount']}',
                  style: TextStyle(decoration: isVoided ? TextDecoration.lineThrough : null),
                ),
                subtitle: Text(
                  'Ref: ${p['transaction_reference'] ?? '—'}'
                  '\n${p['received_at']} • Verified by ${p['verified_by'] ?? 'system'}'
                  '${p['session_id'] == null ? '' : '\nSession: ${p['session_id']}'}'
                  '${isVoided ? '\nVOIDED: ${p['void_reason'] ?? 'Admin correction'}' : ''}',
                ),
                isThreeLine: true,
                trailing: Wrap(
                  spacing: 0,
                  children: [
                    if (!isVoided)
                      IconButton(tooltip: 'Share payment receipt',
                        onPressed: () => shareReceipt(p), icon: const Icon(Icons.share_outlined)),
                    if (widget.isAdmin && !isVoided)
                      IconButton(tooltip: 'Void duplicate payment',
                        onPressed: () => voidPayment(p),
                        icon: Icon(Icons.remove_circle_outline, color: scheme.error)),
                  ],
                ),
              ),
            );
          }),
        ]),
      ),
    );
  }

  Widget _summary(String label, dynamic value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Expanded(child: Text(label)),
      Text('NGN ${(value as num?)?.toStringAsFixed(2) ?? value ?? '0.00'}', style: const TextStyle(fontWeight: FontWeight.w700)),
    ]),
  );
}




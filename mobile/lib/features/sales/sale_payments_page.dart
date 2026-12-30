import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import 'sales_management_formatters.dart';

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
          Text('First payment minimum: NGN ${minimum.toStringAsFixed(0)}. Any amount above the remaining balance is saved as a deposit on the customer account.'),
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
      final result = await widget.api.recordSalePayment(widget.saleId, amount: parsed, transactionReference: reference.text.trim(), sessionId: session.text.trim(), verificationConfirmed: verified);
      await load();
      final deposit = (result['customer_deposit_added'] as num?)?.toDouble() ?? 0;
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(deposit > 0
          ? 'Payment recorded. ₦${deposit.toStringAsFixed(2)} saved as customer deposit.'
          : 'Verified payment recorded.'),
      ));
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
              Text(salesManagementMoney(data?['outstanding']), style: const TextStyle(color: Colors.white, fontSize: 29, fontWeight: FontWeight.w900, letterSpacing: -.8)),
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: LinearProgressIndicator(value: paymentProgress, minHeight: 7, backgroundColor: Colors.white.withValues(alpha: .2), color: Colors.white),
              ),
              const SizedBox(height: 8),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text('${(paymentProgress * 100).round()}% paid', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
                Text('${salesManagementMoney(data?['amount_paid'])} of ${salesManagementMoney(data?['total'])}', style: const TextStyle(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.w600)),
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




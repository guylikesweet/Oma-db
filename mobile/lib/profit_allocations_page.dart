import 'package:flutter/material.dart';

import 'data/api_client.dart';
import 'core/network_errors.dart';

class ProfitAllocationsPage extends StatefulWidget {
  const ProfitAllocationsPage({super.key, required this.api});
  final ApiClient api;

  @override
  State<ProfitAllocationsPage> createState() => _ProfitAllocationsPageState();
}

class _ProfitAllocationsPageState extends State<ProfitAllocationsPage> {
  late DateTime month;
  Map<String, dynamic>? data;
  bool busy = true;
  bool saving = false;
  String? error;
  final note = TextEditingController();
  final account = {
    'owner_salary': TextEditingController(),
    'business_growth': TextEditingController(),
    'tax_emergency': TextEditingController(),
  };
  final reference = {
    'owner_salary': TextEditingController(),
    'business_growth': TextEditingController(),
    'tax_emergency': TextEditingController(),
  };

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    month = DateTime(now.year, now.month);
    load(generate: true);
  }

  @override
  void dispose() {
    note.dispose();
    for (final c in account.values) { c.dispose(); }
    for (final c in reference.values) { c.dispose(); }
    super.dispose();
  }

  String get period =>
      '${month.year.toString().padLeft(4, '0')}-${month.month.toString().padLeft(2, '0')}';

  Future<void> load({bool generate = false}) async {
    setState(() { busy = true; error = null; });
    try {
      final result = generate
          ? await widget.api.generateProfitAllocations(period)
          : await widget.api.profitAllocations(period);
      if (!mounted) return;
      setState(() { data = result; busy = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() { error = userFacingError(e); busy = false; });
    }
  }

  Future<void> chooseMonth() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: month,
      firstDate: DateTime(2020),
      lastDate: DateTime(DateTime.now().year + 1, 12),
      helpText: 'Choose any date in the accounting month',
    );
    if (picked == null) return;
    setState(() { month = DateTime(picked.year, picked.month); data = null; });
    await load(generate: true);
  }

  Future<void> disburse(String key) async {
    if (account[key]!.text.trim().isEmpty || reference[key]!.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter the destination account and transfer reference for this allocation.')),
      );
      return;
    }
    final totals = Map<String, dynamic>.from(data?['totals'] as Map? ?? const {});
    final rawAmount = totals[key];
    final amount = rawAmount is num ? rawAmount.toDouble() : double.tryParse('$rawAmount') ?? 0;
    setState(() => saving = true);
    try {
      final result = await widget.api.disburseProfitAllocation(
        period, bucket: key, account: account[key]!.text.trim(),
        reference: reference[key]!.text.trim(), amount: amount, note: note.text,
      );
      if (!mounted) return;
      setState(() { data = result; saving = false; });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This allocation is now marked sent to accounts. Confirm it as dispensed after the funds have been distributed.')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    }
  }

  String money(dynamic value) {
    final n = value is num ? value : num.tryParse('$value') ?? 0;
    return '₦${n.toStringAsFixed(2)}';
  }

  Widget bucket(String key, String title, String percentage, IconData icon, Color color) {
    final totals = Map<String, dynamic>.from(data?['totals'] as Map? ?? const {});
    final amount = totals[key] ?? 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Row(children: [
          CircleAvatar(backgroundColor: color.withValues(alpha: .12), child: Icon(icon, color: color)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 3),
            Text('$percentage of eligible profit', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 11)),
          ])),
          Text(money(amount), style: const TextStyle(fontWeight: FontWeight.w900)),
        ]),
      ),
    );
  }

  Future<void> confirmDispensed(String key) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm dispensed?'),
        content: const Text('Confirm only after the funds sent to accounts have actually been distributed from that account. This confirmation is recorded permanently.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Not yet')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Confirm dispensed')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => saving = true);
    try {
      final result = await widget.api.confirmProfitAllocationDispensed(period, bucket: key);
      if (!mounted) return;
      setState(() { data = result; saving = false; });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This allocation is now confirmed as dispensed.')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    }
  }

  Widget disbursementField(String key, String title) {
    final transfers = Map<String, dynamic>.from(data?['disbursements'] as Map? ?? const {});
    final transferRaw = transfers[key];
    final transfer = transferRaw is Map ? Map<String, dynamic>.from(transferRaw) : null;
    final totals = Map<String, dynamic>.from(data?['totals'] as Map? ?? const {});
    final rawAmount = totals[key];
    final amount = rawAmount is num ? rawAmount.toDouble() : double.tryParse('$rawAmount') ?? 0;
    final transferStatus = transfer?['status']?.toString() ?? (transfer == null ? '' : 'dispensed');
    final sent = transferStatus == 'sent_to_accounts';
    final dispensed = transferStatus == 'dispensed';
    final statusLabel = dispensed
        ? 'DISPENSED'
        : sent
            ? 'SENT TO ACCOUNTS'
            : amount <= 0
                ? 'OFFSET PENDING'
                : 'OUTSTANDING';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800))),
            Text(statusLabel, style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w900,
              color: dispensed ? Colors.green : sent ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.error,
            )),
          ]),
          const SizedBox(height: 7),
          Text('Amount: ${money(totals[key])}', style: const TextStyle(fontWeight: FontWeight.w800)),
          if (transfer != null) ...[
            const SizedBox(height: 8),
            Text('Destination account: ${transfer['account'] ?? ''}'),
            Text('Transfer reference: ${transfer['reference'] ?? ''}'),
            Text('Sent to accounts: ${transfer['sent_to_accounts_at'] ?? transfer['disbursed_at'] ?? ''}', style: const TextStyle(fontSize: 11)),
            if (transfer['sent_to_accounts_by'] != null || transfer['disbursed_by'] != null)
              Text('Recorded by: ${transfer['sent_to_accounts_by'] ?? transfer['disbursed_by']}'),
            if (dispensed) ...[
              const SizedBox(height: 7),
              Text('Dispensed: ${transfer['dispensed_at'] ?? ''}', style: const TextStyle(fontSize: 11)),
              if (transfer['dispensed_by'] != null) Text('Confirmed by: ${transfer['dispensed_by']}'),
            ] else if (sent) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: saving ? null : () => confirmDispensed(key),
                  icon: saving
                      ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.task_alt_rounded),
                  label: Text(saving ? 'Confirming…' : 'Confirm dispensed'),
                ),
              ),
            ],
          ] else if (amount <= 0) ...[
            const SizedBox(height: 8),
            const Text('No positive balance is available to transfer after reversals.'),
          ] else ...[
            const SizedBox(height: 9),
            TextField(controller: account[key], decoration: const InputDecoration(labelText: 'Destination account / recipient', border: OutlineInputBorder())),
            const SizedBox(height: 9),
            TextField(controller: reference[key], decoration: const InputDecoration(labelText: 'Transfer reference', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, child: FilledButton.icon(
              onPressed: saving ? null : () => disburse(key),
              icon: saving ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.account_balance_rounded),
              label: Text(saving ? 'Recording…' : 'Mark sent to accounts'),
            )),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final totals = Map<String, dynamic>.from(data?['totals'] as Map? ?? const {});
    final allocations = List<dynamic>.from(data?['allocations'] as List? ?? const []);
    final adjustments = List<dynamic>.from(data?['adjustments'] as List? ?? const []);
    final hasFinancialRows = allocations.isNotEmpty || adjustments.isNotEmpty;
    final status = switch (data?['status']) {
      'not_generated' => 'Not generated',
      'dispensed' => 'Dispensed',
      'partially_dispensed' => 'Partially dispensed',
      'sent_to_accounts' => 'Sent to accounts · awaiting confirmation',
      _ => 'Outstanding',
    };
    return Scaffold(
      appBar: AppBar(
        title: const Text('Profit allocation'),
        actions: [IconButton(onPressed: busy ? null : () => load(generate: true), icon: const Icon(Icons.refresh_rounded), tooltip: 'Refresh eligible sales')],
      ),
      body: busy
          ? const Center(child: CircularProgressIndicator())
          : error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.cloud_off_rounded, size: 40),
                  const SizedBox(height: 10),
                  Text(error!, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton.icon(onPressed: () => load(generate: true), icon: const Icon(Icons.refresh), label: const Text('Try again')),
                ])))
              : RefreshIndicator(
                  onRefresh: () => load(generate: true),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 30),
                    children: [
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(colors: [Color(0xFF073B2C), Color(0xFF087653)]),
                          borderRadius: BorderRadius.all(Radius.circular(22)),
                        ),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Text('PROFIT DISTRIBUTION', style: TextStyle(color: Color(0xFFBCE8D5), fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 1.1)),
                          const SizedBox(height: 9),
                          Row(children: [
                            Expanded(child: Text(period, style: const TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w900))),
                            TextButton.icon(onPressed: chooseMonth, style: TextButton.styleFrom(foregroundColor: Colors.white), icon: const Icon(Icons.calendar_month), label: const Text('Period')),
                          ]),
                          const SizedBox(height: 10),
                          const Text('Eligible net profit', style: TextStyle(color: Colors.white70, fontSize: 11)),
                          Text(money(totals['eligible_profit']), style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w900)),
                          const SizedBox(height: 7),
                          Text(status.toUpperCase(), style: const TextStyle(color: Color(0xFFFFC09F), fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1)),
                        ]),
                      ),
                      const SizedBox(height: 12),
                      bucket('owner_salary', 'Owner salary', '50%', Icons.person_rounded, Theme.of(context).colorScheme.primary),
                      bucket('business_growth', 'Business growth', '30%', Icons.trending_up_rounded, Theme.of(context).colorScheme.secondary),
                      bucket('tax_emergency', 'Tax / emergency', '20%', Icons.savings_rounded, Theme.of(context).colorScheme.tertiary),
                      const SizedBox(height: 12),
                      Text('Eligible sales', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
                      if (allocations.isEmpty && adjustments.isEmpty)
                        const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('No fully paid, profit-positive sales were eligible for this period.')))
                      else
                        ...allocations.map((raw) {
                          final row = Map<String, dynamic>.from(raw as Map);
                          return Card(child: ListTile(
                            leading: const CircleAvatar(child: Icon(Icons.receipt_long_rounded)),
                            title: Text('${row['order_id'] ?? 'Sale #${row['sale_id']}'}', style: const TextStyle(fontWeight: FontWeight.w800)),
                            subtitle: Text('${row['customer_name'] ?? 'Customer'} • ${row['completed_at'] ?? ''}${row['carried_forward'] == true ? ' • Carried forward' : ''}${row['reversed'] == true ? ' • Reversed: ${row['reversal_reason'] ?? 'ineligible'}' : ''}'),
                            trailing: Text(money(row['eligible_profit']), style: const TextStyle(fontWeight: FontWeight.w800)),
                          ));
                        }),
                      if (adjustments.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Text('Reversals and carry-forward adjustments', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
                        ...adjustments.map((raw) {
                          final item = Map<String, dynamic>.from(raw as Map);
                          return Card(child: ListTile(
                            leading: const CircleAvatar(child: Icon(Icons.undo_rounded)),
                            title: Text(item['order_id'] ?? item['customer_name'] ?? 'Reversal adjustment'),
                            subtitle: Text('${item['reason'] ?? 'Adjustment'}'),
                            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                              Text('Owner ${money(item['owner_salary'])}', style: const TextStyle(fontSize: 10)),
                              Text('Growth ${money(item['business_growth'])}', style: const TextStyle(fontSize: 10)),
                              Text('Tax ${money(item['tax_emergency'])}', style: const TextStyle(fontSize: 10)),
                            ]),
                          ));
                        }),
                      ],
                      if (hasFinancialRows) ...[
                        const SizedBox(height: 16),
                        Text('Transfer status', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
                        const Text('Record each account transfer independently. Positive balances remain outstanding until sent; reversal balances carry forward.', style: TextStyle(fontSize: 11)),
                        disbursementField('owner_salary', '50% · Owner salary'),
                        disbursementField('business_growth', '30% · Business growth'),
                        disbursementField('tax_emergency', '20% · Tax / emergency'),
                        TextField(controller: note, maxLines: 2, decoration: const InputDecoration(labelText: 'Optional note for the next transfer', border: OutlineInputBorder())),
                      ],
                    ],
                  ),
                ),
    );
  }
}

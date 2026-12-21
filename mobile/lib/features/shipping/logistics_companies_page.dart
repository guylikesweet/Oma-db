import 'package:flutter/material.dart';

import '../../data/api_client.dart';

class LogisticsCompaniesPage extends StatefulWidget {
  const LogisticsCompaniesPage({super.key, required this.api, required this.isAdmin});
  final ApiClient api;
  final bool isAdmin;

  @override
  State<LogisticsCompaniesPage> createState() => _LogisticsCompaniesPageState();
}

class _LogisticsCompaniesPageState extends State<LogisticsCompaniesPage> {
  List<Map<String, dynamic>> companies = [];
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final rows = await widget.api.logisticsCompanies();
      companies = rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
      error = null;
    } catch (e) {
      error = e.toString();
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> addCompany() async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final website = TextEditingController();
    final tracking = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add logistics company'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Company name')),
          TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Contact phone')),
          TextField(controller: website, decoration: const InputDecoration(labelText: 'Website (optional)')),
          TextField(controller: tracking, decoration: const InputDecoration(labelText: 'Tracking URL template', hintText: 'https://track.example/{tracking_number}')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save company')),
        ],
      ),
    );
    if (saved != true) return;
    try {
      await widget.api.createLogisticsCompany({
        'name': name.text.trim(), 'contact_phone': phone.text.trim(),
        'website': website.text.trim(), 'tracking_url_template': tracking.text.trim(),
      });
      await load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> addRate(Map<String, dynamic> company) async {
    final min = TextEditingController(text: '0');
    final max = TextEditingController();
    final base = TextEditingController(text: '0');
    final perKg = TextEditingController();
    final divisor = TextEditingController(text: '5000');
    String route = 'both';
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialogState) => AlertDialog(
        title: Text('Add rate • ${company['name']}'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            key: ValueKey(route),
            initialValue: route,
            decoration: const InputDecoration(labelText: 'Route'),
            items: const [
              DropdownMenuItem(value: 'both', child: Text('Both')),
              DropdownMenuItem(value: 'interstate', child: Text('Interstate')),
              DropdownMenuItem(value: 'intra_city', child: Text('Intra-city')),
            ],
            onChanged: (v) => setDialogState(() => route = v ?? 'both'),
          ),
          TextField(controller: min, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Minimum actual weight (kg)')),
          TextField(controller: max, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Maximum actual weight (kg)', hintText: 'Leave blank for no upper limit')),
          TextField(controller: base, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Base fee (₦)')),
          TextField(controller: perKg, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Charge per chargeable kg (₦)')),
          TextField(controller: divisor, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Volumetric divisor', hintText: 'Common air/courier divisor: 5000')),
          const SizedBox(height: 8),
          const Text('Chargeable weight is the greater of actual and volumetric weight (L × W × H ÷ divisor).', style: TextStyle(fontSize: 12)),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save rate')),
        ],
      )),
    );
    if (saved != true) return;
    try {
      await widget.api.addLogisticsCompanyRate(company['id'] as int, {
        'route_type': route, 'min_weight_kg': min.text.trim(),
        'max_weight_kg': max.text.trim().isEmpty ? null : max.text.trim(),
        'base_fee': base.text.trim(), 'price_per_kg': perKg.text.trim(),
        'volumetric_divisor': divisor.text.trim(),
      });
      await load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> toggleCompany(Map<String, dynamic> company) async {
    try {
      await widget.api.updateLogisticsCompany(company['id'] as int, {'is_active': !(company['is_active'] == true)});
      await load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> deleteRate(int id) async {
    try {
      await widget.api.deleteLogisticsCompanyRate(id);
      await load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Logistics companies'),
        actions: [if (widget.isAdmin) IconButton(onPressed: addCompany, icon: const Icon(Icons.add_business_outlined))],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (error != null) Card(color: Theme.of(context).colorScheme.errorContainer, child: Padding(padding: const EdgeInsets.all(12), child: Text(error!))),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerLow, borderRadius: BorderRadius.circular(18)),
                    child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('COURIER NETWORK', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
                      SizedBox(height: 6),
                      Text('Provider directory & rate cards', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
                      SizedBox(height: 4),
                      Text('Rates compare actual and volumetric weight. Configure separate tariffs for intra-city and interstate deliveries.'),
                    ]),
                  ),
                  const SizedBox(height: 12),
                  if (companies.isEmpty) const Padding(padding: EdgeInsets.all(30), child: Center(child: Text('No logistics companies have been added yet.'))),
                  ...companies.map((company) {
                    final rates = (company['rates'] as List? ?? const []).whereType<Map>().map((x) => Map<String, dynamic>.from(x)).toList();
                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: ExpansionTile(
                        leading: Icon(company['is_active'] == true ? Icons.local_shipping_rounded : Icons.pause_circle_outline),
                        title: Text('${company['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                        subtitle: Text('${company['contact_phone'] ?? 'No contact'} • ${company['is_active'] == true ? 'Active' : 'Inactive'}'),
                        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        children: [
                          if ('${company['website'] ?? ''}'.isNotEmpty) Align(alignment: Alignment.centerLeft, child: Text('Website: ${company['website']}')),
                          if ('${company['tracking_url_template'] ?? ''}'.isNotEmpty) Align(alignment: Alignment.centerLeft, child: Text('Tracking: ${company['tracking_url_template']}')),
                          const SizedBox(height: 8),
                          Row(children: [
                            const Expanded(child: Text('Rate cards', style: TextStyle(fontWeight: FontWeight.w900))),
                            if (widget.isAdmin) TextButton.icon(onPressed: () => addRate(company), icon: const Icon(Icons.add), label: const Text('Add rate')),
                            if (widget.isAdmin) IconButton(tooltip: 'Activate / deactivate', onPressed: () => toggleCompany(company), icon: const Icon(Icons.toggle_on_outlined)),
                          ]),
                          if (rates.isEmpty) const Align(alignment: Alignment.centerLeft, child: Text('No rate cards configured.')),
                          ...rates.map((rate) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text('${rate['route_type']} • ₦${rate['base_fee']} + ₦${rate['price_per_kg']}/kg'),
                            subtitle: Text('Actual weight range: ${rate['min_weight_kg']}–${rate['max_weight_kg'] ?? '∞'} kg • Volumetric divisor ${rate['volumetric_divisor']}'),
                            trailing: widget.isAdmin ? IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => deleteRate(rate['id'] as int)) : null,
                          )),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
    );
  }
}

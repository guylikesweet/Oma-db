import 'package:flutter/material.dart';

import '../../brand_loader.dart';
import '../../core/biometric_guard.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/app_session.dart';
import '../../data/local_database.dart';

class ClearDataPage extends StatefulWidget {
  const ClearDataPage({
    super.key,
    required this.api,
    required this.local,
  });

  final ApiClient api;
  final LocalDatabase local;

  @override
  State<ClearDataPage> createState() =>
      _ClearDataPageState();
}

class _ClearDataPageState
    extends State<ClearDataPage> {
  Future<void> clear() async {
    final confirmation =
        TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text(
            'Delete all test data',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'This permanently clears the '
                'test transaction data on the server. '
                'Type the exact confirmation phrase.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: confirmation,
                decoration:
                    const InputDecoration(
                  labelText:
                      'Confirmation phrase',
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
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (ok != true) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before permanently clearing test data.',
    )) return;

    try {
      await widget.api.clearTestData(
        confirmation: confirmation.text,
      );
      // The server has no way to tell an already-cached phone that these
      // rows are gone (see clearTestDataLocally's doc comment), so wipe the
      // local copies directly — otherwise the Sales tab and the dashboard
      // counts keep showing the deleted data until who-knows-when.
      await widget.local.clearTestDataLocally();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Test data cleared.',
            ),
          ),
        );
      }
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
        title: const Text(
          'Clear test data',
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 30),
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(19, 20, 19, 20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF3A211D), Color(0xFF742F25), Color(0xFF4C2420)],
              ),
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF742F25).withValues(alpha: .18),
                  blurRadius: 22,
                  offset: const Offset(0, 9),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Icon(Icons.admin_panel_settings_rounded,
                    color: Color(0xFFFFB49A), size: 27),
                ),
                const SizedBox(width: 13),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('ADMINISTRATIVE CONTROL',
                        style: TextStyle(color: Color(0xFFFFC6B3), fontSize: 9,
                          fontWeight: FontWeight.w900, letterSpacing: 1.1)),
                      SizedBox(height: 6),
                      Text('Test data cleanup',
                        style: TextStyle(color: Colors.white, fontSize: 21,
                          fontWeight: FontWeight.w900, letterSpacing: -.5)),
                      SizedBox(height: 4),
                      Text('A protected maintenance action for non-production records.',
                        style: TextStyle(color: Colors.white70, fontSize: 11, height: 1.4)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(17),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Icon(Icons.warning_amber_rounded,
                      color: Theme.of(context).colorScheme.error, size: 22),
                    const SizedBox(width: 9),
                    const Expanded(child: Text('Before you continue',
                      style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15))),
                  ]),
                  const SizedBox(height: 9),
                  Text(
                    'Use this only when you intentionally want to remove test transaction data. '
                    'Do not use it for routine cleanup or live business records.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      height: 1.5,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
              minimumSize: const Size.fromHeight(54),
            ),
            onPressed: clear,
            icon: const Icon(Icons.delete_forever_rounded),
            label: const Text('Clear test data'),
          ),
        ],
      ),
    );
  }
}

class AuditLogPage extends StatefulWidget {
  const AuditLogPage({super.key, required this.api});
  final ApiClient api;
  @override
  State<AuditLogPage> createState() => _AuditLogPageState();
}

class _AuditLogPageState extends State<AuditLogPage> {
  final TextEditingController search = TextEditingController();
  List<dynamic> rows = [];
  DateTimeRange? range;
  bool busy = true;
  String? error;

  String _iso(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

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
    if (mounted) setState(() => busy = true);
    try {
      final result = await widget.api.auditLog(
        limit: 200,
        search: search.text,
        since: range == null ? null : _iso(range!.start),
        until: range == null ? null : _iso(range!.end),
      );
      if (mounted) setState(() { rows = result; error = null; });
    } catch (e) {
      if (mounted) setState(() => error = userFacingError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pickRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1),
      initialDateRange: range,
    );
    if (picked != null && mounted) {
      setState(() => range = picked);
      await load();
    }
  }

  Future<void> clearFilters() async {
    search.clear();
    setState(() => range = null);
    await load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Audit log'),
        actions: [
          IconButton(
            onPressed: pickRange,
            icon: const Icon(Icons.date_range_rounded),
            tooltip: 'Filter by date',
          ),
          IconButton(onPressed: load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
            child: Column(
              children: [
                TextField(
                  controller: search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => load(),
                  decoration: InputDecoration(
                    hintText: 'Search actor, action, record or details',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: IconButton(
                      onPressed: load,
                      icon: const Icon(Icons.arrow_forward_rounded),
                      tooltip: 'Search audit history',
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(15),
                    ),
                    isDense: true,
                  ),
                ),
                if (range != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${_iso(range!.start)} — ${_iso(range!.end)}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: clearFilters,
                          icon: const Icon(Icons.close, size: 16),
                          label: const Text('Clear filters'),
                        ),
                      ],
                    ),
                  )
                else if (search.text.isNotEmpty)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: clearFilters,
                      child: const Text('Clear search'),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: busy
                ? const Center(child: BrandLoader())
                : error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(error!, textAlign: TextAlign.center),
                              const SizedBox(height: 12),
                              FilledButton.icon(
                                onPressed: load,
                                icon: const Icon(Icons.refresh),
                                label: const Text('Try again'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : rows.isEmpty
                        ? RefreshIndicator(
                            onRefresh: load,
                            child: ListView(
                              children: const [
                                SizedBox(height: 120),
                                Center(child: Text('No matching audit entries.')),
                              ],
                            ),
                          )
                        : RefreshIndicator(
                            onRefresh: load,
                            child: ListView.separated(
                              padding: const EdgeInsets.fromLTRB(14, 12, 14, 26),
                              itemCount: rows.length + 1,
                              separatorBuilder: (_, index) => index == 0
                                  ? const SizedBox(height: 12)
                                  : const Divider(height: 1),
                              itemBuilder: (_, index) {
                                if (index == 0) {
                                  return Container(
                                    padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [Color(0xFF102B23), Color(0xFF17654B), Color(0xFF214B3A)],
                                      ),
                                      borderRadius: BorderRadius.circular(23),
                                    ),
                                    child: Row(children: [
                                      Expanded(child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('OPERATIONAL TRANSPARENCY',
                                            style: TextStyle(color: Color(0xFFBCE8D5),
                                              fontSize: 9, fontWeight: FontWeight.w900,
                                              letterSpacing: 1.15)),
                                          const SizedBox(height: 7),
                                          const Text('Activity history',
                                            style: TextStyle(color: Colors.white, fontSize: 22,
                                              fontWeight: FontWeight.w900, letterSpacing: -.5)),
                                          const SizedBox(height: 4),
                                          Text(
                                            '${rows.length} matching recorded ${rows.length == 1 ? 'event' : 'events'}.',
                                            style: const TextStyle(color: Colors.white70,
                                              fontSize: 11, height: 1.4),
                                          ),
                                        ],
                                      )),
                                      const SizedBox(width: 10),
                                      const Icon(Icons.manage_search_rounded,
                                        color: Color(0xFFFFA17B), size: 37),
                                    ]),
                                  );
                                }
                                final row = Map<String, dynamic>.from(rows[index - 1] as Map);
                                final detail = row['details'];
                                final subtitle = [
                                  AppSession.formatUsername((row['username'] ?? 'System').toString()),
                                  (row['target_type']?.toString() ?? '') +
                                      ' #' +
                                      (row['target_id']?.toString() ?? ''),
                                  (row['created_at'] ?? '').toString(),
                                  if (detail != null) detail.toString(),
                                ].join(' • ');
                                return ListTile(
                                  leading: Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      color: Theme.of(context).colorScheme.primaryContainer,
                                      borderRadius: BorderRadius.circular(13),
                                    ),
                                    child: Icon(Icons.history_rounded,
                                      color: Theme.of(context).colorScheme.onPrimaryContainer),
                                  ),
                                  title: Text(row['action']?.toString() ?? 'Action',
                                    style: const TextStyle(fontWeight: FontWeight.w800)),
                                  subtitle: Text(subtitle),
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


/// Central manager for optional, on-device resources. Partial model bytes are
/// kept in app-private storage so a later visit can resume without restarting.

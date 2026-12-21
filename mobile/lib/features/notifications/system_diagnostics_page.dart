import 'package:flutter/material.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/local_database.dart';

class SystemDiagnosticsPage extends StatefulWidget {
  const SystemDiagnosticsPage({
    super.key,
    required this.api,
    required this.localDatabase,
  });

  final ApiClient api;
  final LocalDatabase localDatabase;

  @override
  State<SystemDiagnosticsPage> createState() => _SystemDiagnosticsPageState();
}

class _SystemDiagnosticsPageState extends State<SystemDiagnosticsPage> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _loading = true;
  final Set<int> _retryingTaskIds = <int>{};

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (mounted) {
      setState(() {
        _loading = _data == null;
        _error = null;
      });
    }
    try {
      final result = await widget.api.systemDiagnostics();
      if (!mounted) return;
      setState(() => _data = result);
    } catch (error) {
      if (mounted) setState(() => _error = userFacingError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _retryTask(Map<String, dynamic> task) async {
    final id = (task['id'] as num?)?.toInt();
    if (id == null || _retryingTaskIds.contains(id)) return;
    setState(() => _retryingTaskIds.add(id));
    try {
      await widget.api.retryAnnieReplyTask(id);
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Annie reply queued for retry.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(error))),
        );
      }
    } finally {
      if (mounted) setState(() => _retryingTaskIds.remove(id));
    }
  }

  Widget _metric(BuildContext context, String label, String value, IconData icon) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 150,
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: scheme.primary, size: 19),
          const SizedBox(height: 9),
          Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
          Text(label, style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final notifications = Map<String, dynamic>.from(_data?['notification_outbox'] as Map? ?? const {});
    final operations = Map<String, dynamic>.from(_data?['mobile_operation_statuses'] as Map? ?? const {});
    final annie = Map<String, dynamic>.from(_data?['annie_reply_tasks'] as Map? ?? const {});
    final failed = (_data?['recent_failed_annie_tasks'] as List? ?? const [])
        .whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
    final databaseOk = _data?['database'] == 'ok';
    return Scaffold(
      appBar: AppBar(
        title: const Text('System diagnostics'),
        actions: [
          IconButton(onPressed: load, tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: _loading
          ? const Center(child: BrandLoader())
          : _error != null && _data == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cloud_off_rounded, size: 40, color: scheme.error),
                        const SizedBox(height: 10),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(onPressed: load, icon: const Icon(Icons.refresh), label: const Text('Try again')),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    children: [
                      Card(
                        child: ListTile(
                          leading: Icon(
                            widget.localDatabase.isEncryptedAtRest
                                ? Icons.lock_rounded
                                : Icons.lock_open_rounded,
                            color: widget.localDatabase.isEncryptedAtRest
                                ? scheme.primary
                                : scheme.error,
                          ),
                          title: const Text('Local business database'),
                          subtitle: Text(widget.localDatabase.encryptionDescription),
                          trailing: Text(
                            widget.localDatabase.isEncryptedAtRest ? 'ENCRYPTED' : 'UNENCRYPTED',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              color: widget.localDatabase.isEncryptedAtRest
                                  ? scheme.primary
                                  : scheme.error,
                            ),
                          ),
                        ),
                      ),
                      Card(
                        child: ListTile(
                          leading: Icon(
                            databaseOk ? Icons.storage_rounded : Icons.storage_outlined,
                            color: databaseOk ? scheme.primary : scheme.error,
                          ),
                          title: const Text('API and database'),
                          subtitle: Text(databaseOk
                              ? 'Authenticated API responded and database probe passed'
                              : 'Database probe did not pass'),
                          trailing: Text(
                            databaseOk ? 'HEALTHY' : 'DEGRADED',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              color: databaseOk ? scheme.primary : scheme.error,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _metric(context, 'Active staff', '${_data?['active_users'] ?? 0}', Icons.people_alt_outlined),
                          _metric(context, 'Push devices', '${_data?['enabled_push_devices'] ?? 0}', Icons.devices_outlined),
                          _metric(context, 'Chat messages', '${_data?['chat_messages'] ?? 0}', Icons.forum_outlined),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Text('NOTIFICATION OUTBOX', style: TextStyle(fontSize: 10, letterSpacing: 1.1, fontWeight: FontWeight.w900, color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _metric(context, 'Pending', '${notifications['pending'] ?? 0}', Icons.schedule_rounded),
                          _metric(context, 'Sending', '${notifications['sending'] ?? 0}', Icons.sync_rounded),
                          _metric(context, 'Failed', '${notifications['failed'] ?? 0}', Icons.error_outline_rounded),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Text('OFFLINE SYNC OPERATIONS', style: TextStyle(fontSize: 10, letterSpacing: 1.1, fontWeight: FontWeight.w900, color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _metric(context, 'Change feed rows', '${_data?['mobile_change_rows'] ?? 0}', Icons.sync_alt_rounded),
                          _metric(context, 'Latest cursor', '${_data?['latest_mobile_change_sequence'] ?? '—'}', Icons.timeline_rounded),
                          ...operations.entries.map((entry) => _metric(
                            context,
                            'Operations · ${entry.key}',
                            entry.value.toString(),
                            entry.key == 'failed' ? Icons.error_outline_rounded : Icons.cloud_sync_outlined,
                          )),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Text('ANNIE REPLY QUEUE', style: TextStyle(fontSize: 10, letterSpacing: 1.1, fontWeight: FontWeight.w900, color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: annie.entries.map((entry) => _metric(
                          context,
                          entry.key.toString(),
                          entry.value.toString(),
                          entry.key == 'failed' ? Icons.error_outline_rounded : Icons.auto_awesome_outlined,
                        )).toList(),
                      ),
                      const SizedBox(height: 18),
                      Text('RECENT ANNIE FAILURES', style: TextStyle(fontSize: 10, letterSpacing: 1.1, fontWeight: FontWeight.w900, color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 8),
                      if (failed.isEmpty)
                        const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('No failed Annie reply tasks are recorded.')))
                      else
                        ...failed.map((task) => Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: Padding(
                            padding: const EdgeInsets.all(13),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Annie task #${task['id'] ?? ''} · ${task['attempts'] ?? 0} attempts',
                                  style: const TextStyle(fontWeight: FontWeight.w800)),
                                const SizedBox(height: 5),
                                Text('${task['last_error'] ?? 'No error details'}',
                                  style: TextStyle(fontSize: 12, color: scheme.error)),
                                const SizedBox(height: 4),
                                Text('${task['created_at'] ?? ''}',
                                  style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
                                const SizedBox(height: 8),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: OutlinedButton.icon(
                                    onPressed: _retryingTaskIds.contains((task['id'] as num?)?.toInt())
                                        ? null
                                        : () => _retryTask(task),
                                    icon: _retryingTaskIds.contains((task['id'] as num?)?.toInt())
                                        ? const SizedBox(
                                            width: 15,
                                            height: 15,
                                            child: CircularProgressIndicator(strokeWidth: 2),
                                          )
                                        : const Icon(Icons.replay_rounded, size: 17),
                                    label: const Text('Retry reply'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )),
                      const SizedBox(height: 18),
                      Text(
                        'Audit history: ${_data?['audit_log_entries'] ?? 0} entries · Latest: ${_data?['latest_audit_at'] ?? '—'}',
                        style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                      ),
                      if (_data?['latest_chat_at'] != null)
                        Text('Latest team chat activity: ${_data?['latest_chat_at']}',
                          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';

class PushDiagnosticsPage extends StatefulWidget {
  const PushDiagnosticsPage({super.key, required this.api});

  final ApiClient api;

  @override
  State<PushDiagnosticsPage> createState() => _PushDiagnosticsPageState();
}

class _PushDiagnosticsPageState extends State<PushDiagnosticsPage> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _loading = true;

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
      final result = await widget.api.pushNotificationDiagnostic();
      if (!mounted) return;
      setState(() => _data = result);
    } catch (error) {
      if (mounted) setState(() => _error = userFacingError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _metric(BuildContext context, String label, String value, IconData icon) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Container(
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
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final devices = (_data?['devices'] as List? ?? const [])
        .whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
    final errors = (_data?['recent_errors'] as List? ?? const [])
        .whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Push delivery health'),
        actions: [IconButton(onPressed: load, tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded))],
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
                            _data?['firebase_configured'] == true
                                ? Icons.cloud_done_rounded
                                : Icons.cloud_off_rounded,
                            color: _data?['firebase_configured'] == true
                                ? scheme.primary
                                : scheme.error,
                          ),
                          title: const Text('Firebase Cloud Messaging'),
                          subtitle: Text(_data?['firebase_configured'] == true
                              ? 'Server configuration is available'
                              : 'Server configuration is unavailable'),
                          trailing: Text(
                            _data?['firebase_configured'] == true ? 'READY' : 'OFFLINE',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              color: _data?['firebase_configured'] == true
                                  ? scheme.primary
                                  : scheme.error,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          _metric(context, 'Enabled devices', '${devices.where((d) => d['enabled'] == true).length}', Icons.devices_rounded),
                          const SizedBox(width: 8),
                          _metric(context, 'Pending', '${_data?['pending_outbox'] ?? 0}', Icons.schedule_rounded),
                          const SizedBox(width: 8),
                          _metric(context, 'Failed', '${_data?['failed_outbox'] ?? 0}', Icons.error_outline_rounded),
                        ],
                      ),
                      const SizedBox(height: 20),
                      Text('REGISTERED DEVICES', style: TextStyle(fontSize: 10, letterSpacing: 1.1, fontWeight: FontWeight.w900, color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 8),
                      if (devices.isEmpty)
                        const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('No push devices are registered for this account.')))
                      else
                        ...devices.map((device) => Card(
                          margin: const EdgeInsets.only(bottom: 7),
                          child: ListTile(
                            leading: Icon(device['enabled'] == true ? Icons.smartphone_rounded : Icons.phonelink_erase_rounded),
                            title: Text('${device['platform'] ?? 'Unknown platform'} device'),
                            subtitle: Text('Channel: ${device['channel_version'] ?? 'legacy'} · Last seen: ${device['last_seen_at'] ?? 'Unknown'}'),
                            trailing: Icon(
                              device['enabled'] == true ? Icons.check_circle_rounded : Icons.cancel_rounded,
                              color: device['enabled'] == true ? scheme.primary : scheme.error,
                            ),
                          ),
                        )),
                      const SizedBox(height: 18),
                      Text('RECENT DELIVERY ERRORS', style: TextStyle(fontSize: 10, letterSpacing: 1.1, fontWeight: FontWeight.w900, color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 8),
                      if (errors.isEmpty)
                        const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('No recent delivery errors.')))
                      else
                        ...errors.map((error) => Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: Padding(
                            padding: const EdgeInsets.all(13),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${error['event_type'] ?? 'Notification'} · #${error['id'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800)),
                                const SizedBox(height: 5),
                                Text('${error['last_error'] ?? 'Unknown delivery error'}', style: TextStyle(fontSize: 12, color: scheme.error)),
                                const SizedBox(height: 4),
                                Text('Attempts: ${error['attempts'] ?? 0} · Status: ${error['status'] ?? 'unknown'}', style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
                              ],
                            ),
                          ),
                        )),
                    ],
                  ),
                ),
    );
  }
}

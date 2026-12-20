import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/local_database.dart';
import '../../data/app_session.dart';
import '../../data/sync_repository.dart';
import '../../profile_page.dart';
import '../../theme_settings_page.dart';
import '../more/more_features_page.dart';
import '../sync/sync_queue_page.dart';
import '../notifications/notification_centre_page.dart';
import '../notifications/push_diagnostics_page.dart';
import '../notifications/system_diagnostics_page.dart';

class MorePage extends StatelessWidget {
  const MorePage({
    super.key,
    required this.api,
    required this.local,
    required this.repo,
    required this.onLogout,
    required this.onSync,
    required this.refreshKey,
  });

  final ApiClient api;
  final LocalDatabase local;
  final SyncRepository repo;
  final Future<void> Function() onLogout;
  final Future<void> Function({bool silent}) onSync;
  final int refreshKey;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget item({
      required IconData icon,
      required String title,
      required String subtitle,
      required VoidCallback onTap,
      Color? accent,
    }) => Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        leading: Container(
          width: 42, height: 42,
          decoration: BoxDecoration(
            color: (accent ?? scheme.primary).withValues(alpha: .11),
            borderRadius: BorderRadius.circular(13)),
          child: Icon(icon, color: accent ?? scheme.primary, size: 21),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
        subtitle: Text(subtitle, style: const TextStyle(fontSize: 11)),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: onTap,
      ),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('More')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          Container(
            padding: const EdgeInsets.all(19),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft, end: Alignment.bottomRight,
                colors: [scheme.primary, scheme.primary.withValues(alpha: .82)]),
              borderRadius: BorderRadius.circular(22)),
            child: Row(children: [
              Container(
                width: 48, height: 48,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .17),
                  borderRadius: BorderRadius.circular(15)),
                child: const Icon(Icons.storefront_rounded, color: Colors.white, size: 25)),
              const SizedBox(width: 13),
              const Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('OMA SALES', style: TextStyle(color: Colors.white,
                    fontWeight: FontWeight.w900, letterSpacing: 1.2, fontSize: 11)),
                  SizedBox(height: 4),
                  Text('Workspace & preferences', style: TextStyle(color: Colors.white,
                    fontWeight: FontWeight.w800, fontSize: 17)),
                ],
              )),
            ]),
          ),
          const SizedBox(height: 22),
          Text('PERSONALISE', style: TextStyle(fontSize: 10, letterSpacing: 1.2,
            fontWeight: FontWeight.w900, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 10),
          item(icon: Icons.palette_outlined, title: 'Appearance',
            subtitle: 'System, sunset to sunrise, light or dark',
            onTap: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => const ThemeSettingsPage()))),
          item(icon: Icons.account_circle_outlined, title: 'My profile',
            subtitle: 'Username, profile photo and password',
            onTap: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => ProfilePage(api: api)))),
          const SizedBox(height: 14),
          Text('BUSINESS TOOLS', style: TextStyle(fontSize: 10, letterSpacing: 1.2,
            fontWeight: FontWeight.w900, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 10),
          item(icon: Icons.apps_rounded, title: 'More features',
            subtitle: 'Batches, deliveries, rates, reports and team settings',
            onTap: () => Navigator.push(context, MaterialPageRoute(
              builder: (_) => WebsiteFeaturesPage(api: api, local: local,
                repo: repo, refreshKey: refreshKey)))),
          if (!kIsWeb)
            item(icon: Icons.cloud_sync_rounded, title: 'Sync queue',
              subtitle: 'Pending, failed and retrying operations',
              onTap: () => Navigator.push(context, MaterialPageRoute(
                builder: (_) => SyncQueuePage(repo: repo, local: local)))),
          if (!kIsWeb)
            item(icon: Icons.sync_rounded, title: 'Sync now',
              subtitle: 'Refresh this device with the latest business data',
              onTap: () => onSync(silent: false)),
          item(
            icon: Icons.notifications_outlined,
            title: 'Notification centre',
            subtitle: 'Recent alerts, unread items and delivery status',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => NotificationCentrePage(api: api, repo: repo),
              ),
            ),
          ),
          if (AppSession.isAdmin)
            item(
              icon: Icons.monitor_heart_outlined,
              title: 'System diagnostics',
              subtitle: 'Database, Annie tasks, chat and notification queues',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => SystemDiagnosticsPage(
                    api: api,
                    localDatabase: widget.local,
                  ),
                ),
              ),
            ),
          if (AppSession.isAdmin)
            item(
              icon: Icons.health_and_safety_outlined,
              title: 'Push delivery health',
              subtitle: 'Registered devices, queued alerts and delivery errors',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => PushDiagnosticsPage(api: api),
                ),
              ),
            ),
          if (!kIsWeb)
            item(icon: Icons.notifications_active_outlined, title: 'Test push notifications',
              subtitle: 'Send a test notification to this device',
              onTap: () async {
                final messenger = ScaffoldMessenger.of(context);
                try {
                  final result = await api.testPushNotification();
                  final sent = result['sent'] ?? 0;
                  final errors = (result['errors'] as List?)
                    ?.map((x) => '$x').where((x) => x.isNotEmpty).toList()
                    ?? const <String>[];
                  messenger.showSnackBar(SnackBar(content: Text(
                    sent > 0 ? 'Push test sent. Check this device.' :
                    (errors.isNotEmpty ? errors.first : 'Push test was not delivered.'))));
                } catch (e) {
                  messenger.showSnackBar(SnackBar(
                    content: Text('Push test failed: ${userFacingError(e)}')));
                }
              }),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              foregroundColor: scheme.error,
              side: BorderSide(color: scheme.error.withValues(alpha: .4)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            onPressed: () async {
              final sure = await showDialog<bool>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  title: const Text('Log out?'),
                  content: const Text('Are you sure you want to log out?'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(dialogContext, false),
                      child: const Text('Cancel')),
                    FilledButton(onPressed: () => Navigator.pop(dialogContext, true),
                      child: const Text('Log out')),
                  ],
                ),
              );
              if (sure == true) await onLogout();
            },
            icon: const Icon(Icons.logout_rounded),
            label: const Text('Log out'),
          ),
        ],
      ),
    );
  }
}

class ChangePasswordDialog extends StatefulWidget {
  const ChangePasswordDialog({
    super.key,
    required this.api,
  });

  final ApiClient api;

  @override
  State<ChangePasswordDialog> createState() =>
      _ChangePasswordDialogState();
}

class _ChangePasswordDialogState
    extends State<ChangePasswordDialog> {
  final current = TextEditingController();
  final next = TextEditingController();
  final confirm = TextEditingController();

  bool busy = false;
  bool obscureCurrent = true;
  bool obscureNext = true;
  bool obscureConfirm = true;
  String? error;

  Future<void> save() async {
    if (next.text.length < 8 ||
        next.text != confirm.text) {
      setState(
        () => error =
            'New passwords must match and be at least 8 characters.',
      );
      return;
    }

    setState(() => busy = true);

    try {
      final result = await widget.api.changePassword(
        current.text,
        next.text,
      );
      final token = result['token']?.toString();
      if (token != null && token.isNotEmpty) {
        await widget.api.saveToken(token);
      }
      await widget.api.clearBiometricCredential();

      if (mounted) {
        Navigator.pop(context);

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content:
                Text('Password changed successfully.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = userFacingError(e));
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Change password'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: current,
              obscureText: obscureCurrent,
              decoration: InputDecoration(
                labelText: 'Current password',
                suffixIcon: IconButton(
                  onPressed: () => setState(() => obscureCurrent = !obscureCurrent),
                  icon: Icon(obscureCurrent ? Icons.visibility : Icons.visibility_off),
                ),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: next,
              obscureText: obscureNext,
              decoration: InputDecoration(
                labelText: 'New password',
                suffixIcon: IconButton(
                  onPressed: () => setState(() => obscureNext = !obscureNext),
                  icon: Icon(obscureNext ? Icons.visibility : Icons.visibility_off),
                ),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: confirm,
              obscureText: obscureConfirm,
              decoration: InputDecoration(
                labelText: 'Confirm new password',
                suffixIcon: IconButton(
                  onPressed: () => setState(() => obscureConfirm = !obscureConfirm),
                  icon: Icon(obscureConfirm ? Icons.visibility : Icons.visibility_off),
                ),
              ),
            ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(
                  color:
                      Theme.of(context).colorScheme.error,
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed:
                busy ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: busy ? null : save,
            child: Text(
              busy ? 'Saving...' : 'Change',
            ),
          ),
        ],
      );
}

Widget _syncQueueHero(BuildContext context, int count) {
  final scheme = Theme.of(context).colorScheme;
  return Container(
    padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF172A22), Color(0xFF365244)],
      ),
      borderRadius: BorderRadius.circular(22),
    ),
    child: Row(children: [
      Expanded(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('OFFLINE RELIABILITY',
            style: TextStyle(color: Color(0xFFBCE8D5), fontSize: 9,
              fontWeight: FontWeight.w900, letterSpacing: 1.2)),
          const SizedBox(height: 7),
          const Text('Sync control',
            style: TextStyle(color: Colors.white, fontSize: 22,
              fontWeight: FontWeight.w900, letterSpacing: -.6)),
          const SizedBox(height: 4),
          Text('${count} operation${count == 1 ? '' : 's'} in the local queue',
            style: TextStyle(color: Colors.white.withValues(alpha: .78),
              fontSize: 11)),
        ],
      )),
      Container(
        width: 50, height: 50,
        decoration: BoxDecoration(
          color: scheme.secondary.withValues(alpha: .18),
          borderRadius: BorderRadius.circular(16),
        ),
        child: const Icon(Icons.sync_rounded,
          color: Color(0xFFFFA17B), size: 27),
      ),
    ]),
  );
}

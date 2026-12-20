import 'package:flutter/material.dart';

import '../../brand_loader.dart';
import '../../core/biometric_guard.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/app_session.dart';
import '../../widgets/password_field.dart';

class UsersPage extends StatefulWidget {
  const UsersPage({super.key, required this.api});

  final ApiClient api;

  @override
  State<UsersPage> createState() =>
      _UsersPageState();
}

class _UsersPageState
    extends State<UsersPage> {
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
      rows = await widget.api.users();
    } catch (error) {
      loadError = userFacingError(error);
    }

    if (mounted) {
      setState(() => busy = false);
    }
  }

  Future<void> add() async {
    final username = TextEditingController();
    final password = TextEditingController();
    String role = 'staff';

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: const Text('New user'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: username,
                  decoration: const InputDecoration(
                    labelText: 'Username',
                  ),
                ),
                const SizedBox(height: 14),
                PasswordField(
                  controller: password,
                  label: 'Password',
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'staff', label: Text('Staff')),
                    ButtonSegment(value: 'admin', label: Text('Admin')),
                  ],
                  selected: {role},
                  onSelectionChanged: (s) =>
                      setDialogState(() => role = s.first),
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
                child: const Text('Create'),
              ),
            ],
          ),
        );
      },
    );

    if (ok != true) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before creating a user account.',
    )) return;

    try {
      await widget.api.createUser({
        'username': username.text.trim(),
        'password': password.text,
        'role': role,
      });

      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> changeRole(
    Map<String, dynamic> user,
  ) async {
    final id = user['id'] as int;
    final isPrimary = user['is_primary_admin'] == true;
    final currentRole = '${user['role'] ?? 'staff'}';
    final isAdmin = currentRole == 'admin';

    if (isPrimary) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('The original admin must remain an admin.'),
        ),
      );
      return;
    }

    if (isAdmin && !AppSession.isPrimaryAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Only the original admin can downgrade another admin.'),
        ),
      );
      return;
    }

    final nextRole = isAdmin ? 'staff' : 'admin';
    final label = nextRole == 'admin'
        ? 'Upgrade ${AppSession.formatUsername((user['username'] ?? "user").toString())} to admin?'
        : 'Downgrade ${AppSession.formatUsername('${user['username'] ?? 'user'}')} to staff?';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(label),
        content: Text(
          nextRole == 'admin'
              ? 'This user will receive admin access.'
              : 'This user will lose admin-only access.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(nextRole == 'admin' ? 'Upgrade' : 'Downgrade'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before changing a user role.',
    )) return;

    try {
      await widget.api.updateUser(
        id,
        {'role': nextRole},
      );
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              nextRole == 'admin'
                  ? 'User upgraded to admin.'
                  : 'User downgraded to staff.',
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

  Future<void> deleteUser(
    Map<String, dynamic> user,
  ) async {
    if (user['is_primary_admin'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('The original admin account cannot be removed.'),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete user'),
          content: Text(
            'Remove "${AppSession.formatUsername((user['username'] ?? "").toString())}"?',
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

    if (confirmed != true) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before deleting a user account.',
    )) return;

    try {
      await widget.api.deleteUser(
        user['id'] as int,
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Users'),
        actions: [
          IconButton(
            onPressed: add,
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
            : rows.isEmpty
            ? ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  const SizedBox(height: 120),
                  Icon(
                    loadError == null
                        ? Icons.people_outline_rounded
                        : Icons.cloud_off_rounded,
                    size: 38,
                    color: loadError == null
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: Text(
                      loadError == null ? 'No users found.' : 'Team members could not be loaded.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  if (loadError != null) ...[
                    const SizedBox(height: 6),
                    Center(child: Text(loadError!, textAlign: TextAlign.center)),
                    const SizedBox(height: 12),
                    Center(
                      child: OutlinedButton.icon(
                        onPressed: load,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Try again'),
                      ),
                    ),
                  ],
                ],
              )
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
                itemCount: rows.length + 1 + (loadError == null ? 0 : 1),
                itemBuilder: (_, index) {
                  if (index == 0) {
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.fromLTRB(18, 17, 18, 18),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF182B23), Color(0xFF365244)],
                        ),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('PEOPLE & PERMISSIONS',
                                  style: TextStyle(color: Color(0xFFBCE8D5),
                                    fontSize: 9, fontWeight: FontWeight.w900,
                                    letterSpacing: 1.2)),
                                SizedBox(height: 7),
                                Text('Team access',
                                  style: TextStyle(color: Colors.white,
                                    fontSize: 22, fontWeight: FontWeight.w900,
                                    letterSpacing: -.6)),
                                SizedBox(height: 4),
                                Text('Manage the people behind your operations.',
                                  style: TextStyle(color: Colors.white70, fontSize: 11)),
                              ],
                            ),
                          ),
                          const Icon(Icons.admin_panel_settings_rounded,
                            color: Color(0xFFFFA17B), size: 38),
                        ],
                      ),
                    );
                  }
                  if (loadError != null && index == 1) {
                    return Card(
                      child: ListTile(
                        leading: Icon(
                          Icons.cloud_off_rounded,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        title: const Text('Showing the last loaded team list'),
                        subtitle: Text(loadError!),
                        trailing: IconButton(
                          tooltip: 'Retry loading team members',
                          onPressed: load,
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ),
                    );
                  }
                  final user =
                      Map<String, dynamic>.from(
                    rows[index - 1 - (loadError == null ? 0 : 1)] as Map,
                  );

                  final isPrimary = user['is_primary_admin'] == true;
                  final role = '${user['role'] ?? 'staff'}';
                  return ListTile(
                    leading: Icon(
                      role == 'admin' ? Icons.shield : Icons.person_outline,
                    ),
                    title: Text(
                      AppSession.formatUsername('${user['username'] ?? ''}'),
                    ),
                    subtitle: Text(
                      isPrimary
                          ? '${role == 'admin' ? 'Admin' : 'Staff'} • Original admin'
                          : (role == 'admin' ? 'Admin' : 'Staff'),
                    ),
                    trailing: isPrimary
                        ? const Tooltip(
                            message: 'The original admin cannot be removed or downgraded',
                            child: Icon(Icons.lock_outline),
                          )
                        : PopupMenuButton<String>(
                            onSelected: (value) {
                              if (value == 'role') {
                                changeRole(user);
                              } else if (value == 'delete') {
                                deleteUser(user);
                              }
                            },
                            itemBuilder: (_) => [
                              if (role == 'staff')
                                const PopupMenuItem(
                                  value: 'role',
                                  child: Text('Upgrade to Admin'),
                                ),
                              if (role == 'admin' && AppSession.isPrimaryAdmin)
                                const PopupMenuItem(
                                  value: 'role',
                                  child: Text('Downgrade to Staff'),
                                ),
                              const PopupMenuItem(
                                value: 'delete',
                                child: Text('Delete user'),
                              ),
                            ],
                          ),
                  );
                },
              ),
      ),
    );
  }
}


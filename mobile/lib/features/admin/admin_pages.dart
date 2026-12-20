import 'package:flutter/material.dart';

import '../../brand_loader.dart';
import '../../core/biometric_guard.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/app_session.dart';
import '../../data/local_database.dart';
import '../../widgets/password_field.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.api});

  final ApiClient api;

  @override
  State<SettingsPage> createState() =>
      _SettingsPageState();
}

class _SettingsPageState
    extends State<SettingsPage> {
  final name = TextEditingController();
  final phone = TextEditingController();
  final instagram = TextEditingController();
  final address = TextEditingController();
  final width = TextEditingController();
  final height = TextEditingController();
  // Shipping payment account, sent to customers when their goods arrive.
  final bankName = TextEditingController();
  final bankNumber = TextEditingController();
  final bankAccountName = TextEditingController();
  // NGN per kg of product weight, added to the CBM charge.
  final kgRate = TextEditingController();

  bool loading = true;
  String? loadError;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (mounted) {
      setState(() {
        loading = true;
        loadError = null;
      });
    }
    try {
      final settings =
          await widget.api.settings();

      name.text =
          '${settings['business_name'] ?? ''}';

      phone.text =
          '${settings['business_phone'] ?? ''}';

      instagram.text =
          '${settings['instagram_handle'] ?? ''}';

      address.text =
          '${settings['business_address'] ?? ''}';

      width.text =
          '${settings['label_width_mm'] ?? 100}';

      height.text =
          '${settings['label_height_mm'] ?? 150}';

      bankName.text =
          '${settings['bank_name'] ?? ''}';

      bankNumber.text =
          '${settings['bank_account_number'] ?? ''}';

      bankAccountName.text =
          '${settings['bank_account_name'] ?? ''}';

      final rawKg = settings['shipping_rate_per_kg'];
      kgRate.text = rawKg is num
          ? (rawKg == rawKg.roundToDouble()
              ? rawKg.round().toString()
              : rawKg.toString())
          : '${rawKg ?? ''}';
    } catch (error) {
      loadError = userFacingError(error);
    }

    if (mounted) {
      setState(() => loading = false);
    }
  }

  Future<void> save() async {
    if (loadError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Refresh business settings successfully before saving changes.'),
        ),
      );
      return;
    }

    final kg = double.tryParse(kgRate.text.trim().replaceAll(',', ''));

    if (kg == null || kg < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Enter a valid packing rate per kg (0 or more).',
          ),
        ),
      );
      return;
    }

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before changing business, label, rate or bank settings.',
    )) return;

    try {
      await widget.api.updateSettings({
        'shipping_rate_per_kg': kg,
        'business_name': name.text.trim(),
        'business_phone': phone.text.trim(),
        'instagram_handle': instagram.text.trim(),
        'business_address': address.text.trim(),
        'label_width_mm':
            int.tryParse(width.text.trim()),
        'label_height_mm':
            int.tryParse(height.text.trim()),
        'bank_name': bankName.text.trim(),
        'bank_account_number': bankNumber.text.trim(),
        'bank_account_name': bankAccountName.text.trim(),
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Settings saved.'),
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

  Future<void> deleteSelectedSale() async {
    final sales = await widget.api.sales();
    if (!mounted) return;
    int? selected;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Delete selected sale'),
          content: DropdownButtonFormField<int>(
            initialValue: selected,
            decoration: const InputDecoration(labelText: 'Sale'),
            items: sales.whereType<Map>().map((raw) {
              final sale = Map<String, dynamic>.from(raw);
              return DropdownMenuItem<int>(
                value: (sale['id'] as num).toInt(),
                child: Text(
                  '${sale['order_id'] ?? '#${sale['id']}'} • ${sale['customer_name'] ?? 'Customer'}',
                  overflow: TextOverflow.ellipsis,
                ),
              );
            }).toList(),
            onChanged: (value) => setState(() => selected = value),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: selected == null
                  ? null
                  : () => Navigator.pop(dialogContext, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || selected == null) return;
    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before deleting a sale.',
    )) return;

    try {
      await widget.api.deleteSale(selected!);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sale deleted.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
      }
    }
  }


  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    address.dispose();
    width.dispose();
    height.dispose();
    bankName.dispose();
    bankNumber.dispose();
    bankAccountName.dispose();
    kgRate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: loading
          ? const Center(
              child: BrandLoader(),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  padding: const EdgeInsets.all(17),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Theme.of(context).colorScheme.primary, Theme.of(context).colorScheme.primary.withValues(alpha: .84)],
                    ),
                    borderRadius: BorderRadius.circular(21),
                  ),
                  child: const Row(children: [
                    Icon(Icons.tune_rounded, color: Colors.white, size: 27),
                    SizedBox(width: 13),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Business configuration', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w900)),
                      SizedBox(height: 4),
                      Text('Protected details used on customer receipts, labels and shipping payment notices.', style: TextStyle(color: Colors.white70, fontSize: 11, height: 1.4)),
                    ])),
                  ]),
                ),
                if (loadError != null)
                  Card(
                    child: ListTile(
                      leading: Icon(
                        Icons.cloud_off_rounded,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      title: const Text('Settings could not be refreshed'),
                      subtitle: Text(loadError!),
                      trailing: IconButton(
                        tooltip: 'Retry loading settings',
                        onPressed: load,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ),
                  ),
                const SizedBox(height: 14),
                Card(
                  color: Theme.of(context).colorScheme.secondaryContainer,
                  child: const ListTile(
                    leading: Icon(Icons.fingerprint),
                    title: Text('Biometric verification required'),
                    subtitle: Text(
                      'Saving these settings changes business details, label settings, packing rates or bank details.',
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: name,
                  decoration: const InputDecoration(
                    labelText: 'Business name',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: phone,
                  decoration: const InputDecoration(
                    labelText: 'Business phone',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: instagram,
                  decoration: const InputDecoration(
                    labelText: 'Instagram handle (shown on receipts)',
                    hintText: '@yourbusiness',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: address,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Business address',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: width,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Label width (mm)',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: height,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Label height (mm)',
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'Packing rate',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Added to every shipment: weight in kg × this packing rate, '
                  'on top of the volume charge (Sea: CBM × the monthly Sea '
                  'rate, Air: volumetric kg × the monthly Air rate — both set '
                  'on the Rates page). Change it here when the rate changes; '
                  'it applies to new estimates and to batches that arrive '
                  'from now on.',
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: kgRate,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Packing rate per kg (₦)',
                    prefixText: '₦',
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'Shipping payment account',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Sent to customers on WhatsApp when their goods arrive, '
                  'together with the business name above. Change it here '
                  'whenever the account changes.',
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: bankName,
                  decoration: const InputDecoration(
                    labelText: 'Bank name',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: bankNumber,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Account number',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: bankAccountName,
                  decoration: const InputDecoration(
                    labelText: 'Account name',
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'Selected data management',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Use these controls to remove an eligible sale. Sales already assigned to a departed shipment batch are locked and cannot be deleted.',
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: deleteSelectedSale,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete selected sale'),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: save,
                  icon: const Icon(Icons.fingerprint),
                  label: const Text('Verify & save settings'),
                ),
              ],
            ),
    );
  }
}

class ChangePasswordPage extends StatefulWidget {
  const ChangePasswordPage({
    super.key,
    required this.api,
  });

  final ApiClient api;

  @override
  State<ChangePasswordPage> createState() =>
      _ChangePasswordPageState();
}

class _ChangePasswordPageState
    extends State<ChangePasswordPage> {
  final current = TextEditingController();
  final next = TextEditingController();
  final confirm = TextEditingController();
  final newUsername = TextEditingController(text: AppSession.username);

  Future<void> saveUsername() async {
    final u = newUsername.text.trim();
    if (u.isEmpty || u == AppSession.username) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before changing your username.',
    )) return;

    try {
      final result = await widget.api.changeUsername(u);
      AppSession.username = '${result['username'] ?? u}';

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Username updated.'),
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

  Future<void> save() async {
    if (next.text.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'New password must be at least 8 characters.',
          ),
        ),
      );
      return;
    }

    if (next.text != confirm.text) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'New passwords do not match.',
          ),
        ),
      );
      return;
    }

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before changing your password.',
    )) return;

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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Password changed successfully.',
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
  void dispose() {
    current.dispose();
    next.dispose();
    confirm.dispose();
    newUsername.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My account'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Username',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: newUsername,
            decoration: const InputDecoration(
              labelText: 'Username',
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.tonal(
            onPressed: saveUsername,
            child: const Text('Save username'),
          ),
          const Divider(height: 40),
          Text(
            'Password',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          PasswordField(
            controller: current,
            label: 'Current password',
          ),
          const SizedBox(height: 14),
          PasswordField(
            controller: next,
            label: 'New password',
          ),
          const SizedBox(height: 14),
          PasswordField(
            controller: confirm,
            label: 'Confirm password',
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: save,
            child: const Text(
              'Change password',
            ),
          ),
        ],
      ),
    );
  }
}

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

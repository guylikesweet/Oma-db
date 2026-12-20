import 'package:flutter/material.dart';

import '../../brand_loader.dart';
import '../../core/biometric_guard.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/app_session.dart';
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


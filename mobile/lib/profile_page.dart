import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'brand_loader.dart';
import 'data/api_client.dart';
import 'core/network_errors.dart';
import 'data/app_session.dart';
import 'widgets/user_identity_badge.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, required this.api});

  final ApiClient api;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final username = TextEditingController();
  final currentPassword = TextEditingController();
  final password = TextEditingController();
  final confirm = TextEditingController();
  Uint8List? photo;
  String? currentPhotoUrl;
  Uint8List? currentPhotoBytes;
  bool loading = true;
  bool saving = false;
  bool obscureCurrentPassword = true;
  bool obscurePassword = true;
  bool obscureConfirm = true;
  String? error;
  List<Map<String, dynamic>> _sessions = [];
  bool _sessionsLoading = true;
  String? _sessionsError;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    username.dispose();
    currentPassword.dispose();
    password.dispose();
    confirm.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final profile = await widget.api.getProfile();
      if (!mounted) return;
      username.text = '${profile['username'] ?? AppSession.username}';
      currentPhotoUrl = profile['profile_photo_url']?.toString();
      if (currentPhotoUrl != null && currentPhotoUrl!.isNotEmpty) {
        try {
          currentPhotoBytes = await widget.api.downloadChatAttachment(currentPhotoUrl!);
        } catch (_) {
          // Keep the initials fallback if the protected avatar cannot be loaded.
        }
      }
      if (mounted) setState(() => loading = false);
      await loadSessions();
    } catch (e) {
      if (mounted) setState(() { loading = false; error = userFacingError(e); });
    }
  }

  Future<void> loadSessions() async {
    if (mounted) setState(() { _sessionsLoading = true; _sessionsError = null; });
    try {
      final rows = await widget.api.apiSessions();
      if (!mounted) return;
      setState(() {
        _sessions = rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
        _sessionsLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() { _sessionsLoading = false; _sessionsError = userFacingError(e); });
    }
  }

  Future<void> revokeSession(Map<String, dynamic> session) async {
    final id = int.tryParse('${session['id'] ?? ''}');
    if (id == null || session['current'] == true) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Revoke this device?'),
        content: Text('This signs out ${session['device_name'] ?? 'the selected device'} and blocks its saved session token.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Revoke device')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.api.revokeApiSession(id);
      await loadSessions();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Device session revoked.')),
        );
      }
    } catch (e) {
      if (mounted) showNetworkError(context, e, onRetry: () => revokeSession(session));
    }
  }

  Future<void> pickPhoto() async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 80,
      maxWidth: 1000,
      maxHeight: 1000,
    );
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    setState(() => photo = bytes);
  }

  Future<void> save() async {
    if (password.text.isNotEmpty && password.text != confirm.text) {
      setState(() => error = 'Passwords do not match.');
      return;
    }
    setState(() { saving = true; error = null; });
    try {
      Map<String, dynamic>? passwordResult;
      if (password.text.isNotEmpty) {
        if (currentPassword.text.isEmpty) {
          throw Exception('Enter your current password to set a new password.');
        }
        passwordResult = await widget.api.changePassword(
          currentPassword.text,
          password.text,
        );
        await widget.api.clearBiometricCredential();
      }

      final payload = <String, dynamic>{'username': username.text.trim()};
      if (photo != null) payload['profile_photo_base64'] = base64Encode(photo!);
      final result = await widget.api.updateProfile(payload);
      if (passwordResult != null && passwordResult['token'] != null) {
        await widget.api.saveToken('${passwordResult['token']}');
      }
      if (result['profile_photo_url'] != null) {
        currentPhotoUrl = result['profile_photo_url'].toString();
        try {
          currentPhotoBytes = await widget.api.downloadChatAttachment(currentPhotoUrl!);
        } catch (_) {}
      }
      currentPassword.clear();
      password.clear();
      confirm.clear();
      await AppSession.refresh(widget.api);
      if (mounted) {
        setState(() { saving = false; photo = null; });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Profile updated successfully.')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() { saving = false; error = userFacingError(e); });
      if (classifyNetworkError(e) != null) {
        showNetworkError(context, e, onRetry: save);
      }
    }
  }

  Widget avatar() {
    final ImageProvider<Object>? image = photo != null
        ? MemoryImage(photo!)
        : (currentPhotoBytes == null ? null : MemoryImage(currentPhotoBytes!));
    return CircleAvatar(
      radius: 43,
      backgroundColor: Theme.of(context).colorScheme.primaryContainer,
      backgroundImage: image,
      child: image == null
          ? Text(
              username.text.isEmpty ? '?' : username.text[0].toUpperCase(),
              style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900),
            )
          : null,
    );
  }

  Widget _section(String title, String subtitle, IconData icon, List<Widget> children) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: scheme.onPrimaryContainer, size: 20),
              ),
              const SizedBox(width: 11),
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                ],
              )),
            ]),
            const SizedBox(height: 17),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _passwordField({
    required TextEditingController controller,
    required String label,
    required bool obscure,
    required VoidCallback toggle,
    bool required = false,
  }) {
    return TextField(
      controller: controller,
      enabled: !saving,
      obscureText: obscure,
      autofillHints: required ? const [AutofillHints.password] : null,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: const Icon(Icons.lock_outline_rounded),
        suffixIcon: IconButton(
          tooltip: obscure ? 'Show password' : 'Hide password',
          onPressed: saving ? null : toggle,
          icon: Icon(obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (loading) {
      return const Scaffold(body: Center(child: BrandLoader()));
    }

    return Scaffold(
      appBar: AppBar(title: const Text('My profile')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            Container(
              padding: const EdgeInsets.all(19),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [scheme.primary, scheme.primary.withValues(alpha: .82)],
                ),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(children: [
                Stack(
                  alignment: Alignment.bottomRight,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white.withValues(alpha: .7), width: 2),
                      ),
                      child: avatar(),
                    ),
                    IconButton.filled(
                      tooltip: 'Change profile photo',
                      onPressed: saving ? null : pickPhoto,
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: scheme.primary,
                        minimumSize: const Size(38, 38),
                      ),
                      icon: const Icon(Icons.camera_alt_rounded, size: 18),
                    ),
                  ],
                ),
                const SizedBox(width: 16),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    UserIdentityBadge(
                      username: AppSession.username.isNotEmpty
                          ? AppSession.username
                          : username.text,
                      isAdmin: AppSession.isAdmin,
                      isPrimaryAdmin: AppSession.isPrimaryAdmin,
                      nameStyle: const TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'OmaSales team account',
                      style: TextStyle(color: Colors.white.withValues(alpha: .86), fontSize: 12),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: .16),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text('PROFILE & SECURITY', style: TextStyle(
                        color: Colors.white, fontSize: 9, letterSpacing: 1, fontWeight: FontWeight.w900,
                      )),
                    ),
                  ],
                )),
              ]),
            ),
            const SizedBox(height: 10),
            Text(
              'Your photo is automatically compressed for team use.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            _section('Personal details', 'Manage how your name appears in OmaSales.', Icons.person_outline_rounded, [
              TextField(
                controller: username,
                enabled: !saving,
                textCapitalization: TextCapitalization.none,
                decoration: const InputDecoration(
                  labelText: 'Username',
                  prefixIcon: Icon(Icons.alternate_email_rounded),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            _section('Password & security', 'Change your password without losing your account.', Icons.shield_outlined, [
              _passwordField(
                controller: currentPassword,
                label: 'Current password (required to change it)',
                obscure: obscureCurrentPassword,
                toggle: () => setState(() => obscureCurrentPassword = !obscureCurrentPassword),
                required: true,
              ),
              const SizedBox(height: 12),
              _passwordField(
                controller: password,
                label: 'New password (optional)',
                obscure: obscurePassword,
                toggle: () => setState(() => obscurePassword = !obscurePassword),
              ),
              const SizedBox(height: 12),
              _passwordField(
                controller: confirm,
                label: 'Confirm new password',
                obscure: obscureConfirm,
                toggle: () => setState(() => obscureConfirm = !obscureConfirm),
              ),
              const SizedBox(height: 8),
              Text(
                'Changing your password resets the saved biometric sign-in on this device.',
                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, height: 1.4),
              ),
            ]),
            const SizedBox(height: 12),
            _section('Signed-in devices', 'Review active sessions and revoke access from devices you no longer use.', Icons.devices_rounded, [
              if (_sessionsLoading)
                const Center(child: Padding(
                  padding: EdgeInsets.all(12),
                  child: CircularProgressIndicator(),
                ))
              else if (_sessionsError != null)
                ListTile(
                  leading: const Icon(Icons.cloud_off_rounded),
                  title: const Text('Could not load device sessions'),
                  subtitle: Text(_sessionsError!),
                  trailing: IconButton(onPressed: loadSessions, icon: const Icon(Icons.refresh_rounded)),
                )
              else if (_sessions.isEmpty)
                const Text('No device sessions were returned.')
              else
                ..._sessions.map((session) {
                  final current = session['current'] == true;
                  final revoked = session['revoked_at'] != null;
                  final expiresAt = DateTime.tryParse('${session['expires_at'] ?? ''}');
                  final expired = !revoked && expiresAt != null && !expiresAt.isAfter(DateTime.now());
                  final deviceName = '${session['device_name'] ?? 'OmaSales device'}';
                  final lastActive = '${session['last_activity_at'] ?? 'Unknown'}';
                  final status = current ? 'CURRENT' : revoked ? 'REVOKED' : expired ? 'EXPIRED' : 'ACTIVE';
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: Icon(
                        current ? Icons.phone_android_rounded : Icons.devices_other_rounded,
                        color: revoked || expired ? scheme.onSurfaceVariant : scheme.primary,
                      ),
                      title: Text(deviceName, style: const TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: Text('${current ? 'This device' : 'Other device'} • Last active: $lastActive'),
                      trailing: current
                          ? const Chip(label: Text('CURRENT'))
                          : revoked || expired
                              ? Chip(label: Text(status))
                              : Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Chip(label: Text('ACTIVE')),
                                    IconButton(
                                      tooltip: 'Revoke this device session',
                                      onPressed: () => revokeSession(session),
                                      icon: const Icon(Icons.logout_rounded),
                                    ),
                                  ],
                                ),
                    ),
                  );
                }),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _sessionsLoading ? null : loadSessions,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Refresh devices'),
                ),
              ),
            ]),
            if (error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.error_outline_rounded, color: scheme.onErrorContainer),
                  const SizedBox(width: 9),
                  Expanded(child: Text(error!, style: TextStyle(color: scheme.onErrorContainer))),
                ]),
              ),
            ],
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: saving ? null : save,
              icon: saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.check_rounded),
              label: Text(saving ? 'Saving changes…' : 'Save profile changes'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
            ),
          ],
        ),
      ),
    );
  }
}

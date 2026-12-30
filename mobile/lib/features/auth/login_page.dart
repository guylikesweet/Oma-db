import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../core/biometric_guard.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/app_session.dart';
import '../../login_background.dart';
import '../shell/app_shell.dart';
import '../shipping/shipping_cost_calculator_page.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.api, this.onAuthenticated});

  final ApiClient api;
  final Future<void> Function()? onAuthenticated;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final username = TextEditingController();
  final password = TextEditingController();

  bool busy = false;
  bool obscure = true;
  String? error;
  bool biometricAvailable = false;
  String? savedBiometricUsername;

  @override
  void initState() {
    super.initState();
    _loadBiometricLogin();
  }

  Future<void> _loadBiometricLogin() async {
    final username = await widget.api.biometricUsername();
    final available = await BiometricGuard.canUseBiometrics();
    if (!mounted) return;
    setState(() {
      savedBiometricUsername = username;
      biometricAvailable = available;
      if (username != null && username.isNotEmpty) {
        this.username.text = username;
      }
    });

    // If this device already has a biometric credential for the account,
    // present the OS biometric prompt immediately when the login screen is
    // reached (including after the six-hour inactivity timeout).
    if (username != null &&
        username.isNotEmpty &&
        available &&
        mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !busy) biometricLogin();
      });
    }
  }

  Future<void> biometricLogin() async {
    final entered = username.text.trim();
    final savedUser = savedBiometricUsername;
    final credential = await widget.api.biometricCredential();

    if (!biometricAvailable ||
        entered.isEmpty ||
        savedUser == null ||
        credential == null ||
        entered.toLowerCase() != savedUser.toLowerCase()) {
      if (mounted) {
        setState(() => error =
            'Biometric sign-in is not available on this device. Use your password once.');
      }
      return;
    }

    final authenticated = await BiometricGuard.authenticateForLogin(
      reason: 'Use your fingerprint or device biometric to sign in to OmaSales.',
    );
    if (!authenticated) return;

    setState(() {
      busy = true;
      error = null;
    });

    try {
      final result = await widget.api.biometricLogin(
        entered,
        credential,
      );
      final token = result['token']?.toString();
      if (token == null || token.isEmpty) {
        throw Exception('Biometric login did not return a valid session.');
      }

      await widget.api.saveToken(token);
      final biometricCredential = result['biometric_credential']?.toString();
      if (biometricCredential != null && biometricCredential.isNotEmpty) {
        await widget.api.saveBiometricCredential(
          username.text.trim(),
          biometricCredential,
        );
      }
      await AppSession.refresh(widget.api);

      if (widget.onAuthenticated != null) {
        await widget.onAuthenticated!();
        if (mounted) Navigator.of(context).pop();
        return;
      }
      if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => AppShell(api: widget.api)),
        );
      }
    } catch (e) {
      await widget.api.clearBiometricCredential();
      if (mounted) {
        setState(() {
          savedBiometricUsername = null;
          error = 'Biometric login expired. Sign in with your password once to re-enable it.';
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> login() async {
    if (username.text.trim().isEmpty || password.text.isEmpty) {
      setState(() => error = 'Enter your username and password.');
      return;
    }

    setState(() {
      busy = true;
      error = null;
    });

    try {
      final result = await widget.api.login(
        username.text.trim(),
        password.text,
      );

      final token = result['token']?.toString();

      if (token == null || token.isEmpty) {
        throw Exception('Server did not return an API token.');
      }

      await widget.api.saveToken(token);
      final biometricCredential = result['biometric_credential']?.toString();
      if (biometricCredential != null && biometricCredential.isNotEmpty) {
        await widget.api.saveBiometricCredential(
          username.text.trim(),
          biometricCredential,
        );
      }
      await AppSession.refresh(widget.api);

      if (widget.onAuthenticated != null) {
        await widget.onAuthenticated!();
        if (mounted) Navigator.of(context).pop();
        return;
      }
      if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => AppShell(api: widget.api),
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
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: Stack(children: [
        const Positioned.fill(child: LoginBackground()),
        SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: LoginPopIn(
                  child: Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft, end: Alignment.bottomRight,
                            colors: [scheme.primary, scheme.primary.withValues(alpha: .82)]),
                        ),
                        child: Column(children: [
                          Container(
                            width: 224, height: 76,
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(color: Colors.white.withValues(alpha: .7)),
                              boxShadow: [
                                BoxShadow(color: Colors.black.withValues(alpha: .16),
                                  blurRadius: 26, offset: const Offset(0, 10)),
                                BoxShadow(color: Colors.white.withValues(alpha: .45),
                                  blurRadius: 1, spreadRadius: 1),
                              ],
                            ),
                            child: Image.asset('assets/images/logo.png',
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => Image.asset(
                                'assets/images/app_icon.png', fit: BoxFit.contain)),
                          ),
                          const SizedBox(height: 17),
                          const Text('Good to have you back.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white,
                              fontSize: 24, fontWeight: FontWeight.w900,
                              letterSpacing: -.7)),
                          const SizedBox(height: 6),
                          Text('Your people, products and daily trade — all moving together.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white.withValues(alpha: .88),
                              fontSize: 12, height: 1.45, fontWeight: FontWeight.w600)),
                        ]),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(22, 23, 22, 24),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Text('Welcome back',
                            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w900, letterSpacing: -.4)),
                          const SizedBox(height: 4),
                          Text('Sign in to continue to your workspace.',
                            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                          const SizedBox(height: 20),
                          TextField(
                            controller: username,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: 'Username',
                              prefixIcon: Icon(Icons.person_outline_rounded)),
                            onChanged: (_) => setState(() {}),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: password,
                            obscureText: obscure,
                            onSubmitted: (_) => login(),
                            decoration: InputDecoration(
                              labelText: 'Password',
                              prefixIcon: const Icon(Icons.lock_outline_rounded),
                              suffixIcon: IconButton(
                                tooltip: obscure ? 'Show password' : 'Hide password',
                                icon: Icon(obscure
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined),
                                onPressed: () => setState(() => obscure = !obscure),
                              ),
                            ),
                          ),
                          if (error != null) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: scheme.errorContainer,
                                borderRadius: BorderRadius.circular(12)),
                              child: Row(children: [
                                Icon(Icons.error_outline_rounded,
                                  color: scheme.onErrorContainer, size: 19),
                                const SizedBox(width: 8),
                                Expanded(child: Text(error!,
                                  style: TextStyle(color: scheme.onErrorContainer,
                                    fontSize: 12, fontWeight: FontWeight.w600))),
                              ]),
                            ),
                          ],
                          if (biometricAvailable &&
                              savedBiometricUsername != null &&
                              username.text.trim().toLowerCase() ==
                                  savedBiometricUsername!.toLowerCase()) ...[
                            const SizedBox(height: 13),
                            OutlinedButton.icon(
                              onPressed: busy ? null : biometricLogin,
                              icon: const Icon(Icons.fingerprint_rounded),
                              label: const Text('Use biometrics'),
                            ),
                          ],
                          const SizedBox(height: 18),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(52)),
                            onPressed: busy ? null : login,
                            icon: busy
                              ? const SizedBox(width: 18, height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.login_rounded),
                            label: Text(busy ? 'Signing in…' : 'Sign in'),
                          ),
                          const SizedBox(height: 13),
                          Center(child: Text('SECURE STAFF ACCESS',
                            style: TextStyle(fontSize: 9, letterSpacing: 1.3,
                              fontWeight: FontWeight.w900,
                              color: scheme.onSurfaceVariant))),
                          if (!kIsWeb) ...[
                          const SizedBox(height: 13),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                              side: BorderSide(color: scheme.primary.withValues(alpha: .45)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14)),
                            ),
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const ShippingCostCalculatorPage(),
                              ),
                            ),
                            icon: const Icon(Icons.calculate_outlined),
                            label: const Text('Offline shipping cost calculator'),
                          ),
                          const SizedBox(height: 8),
                          Text('Available anytime — no account, internet or server required.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 10,
                              color: scheme.onSurfaceVariant)),
                          ],
                        ]),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

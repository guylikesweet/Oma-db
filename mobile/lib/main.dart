import 'dart:async';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart'
    show debugPrint, defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'core/brand_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite_common/sqflite.dart' show databaseFactory;
import 'package:sqflite_sqlcipher/sqflite.dart' as sqlcipher show databaseFactory;
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';
import 'brand_loader.dart';
import 'data/api_client.dart';
import 'data/background_sync.dart';
import 'data/local_database.dart';
import 'core/theme_controller.dart';
import 'core/biometric_guard.dart';
import 'core/push_notifications.dart';
import 'features/shell/app_shell.dart';
import 'features/auth/login_page.dart';
import 'features/shipping/shipping_cost_calculator_page.dart';
import 'presentation/controllers/session_controller.dart';
import 'presentation/providers/app_providers.dart';

@pragma('vm:entry-point')
Future<void> omaFirebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await OmaPushNotifications.handleBackgroundMessage(message);
}

Future<void> _initializeOma() async {
  if (kIsWeb) {
    // The browser uses the IndexedDB-backed SQLite factory. Android uses the
    // SQLCipher factory below; both expose the same sqflite_common API.
    databaseFactory = databaseFactoryFfiWeb;
  } else if (defaultTargetPlatform == TargetPlatform.android) {
    // Android opens the local database through SQLCipher; its key is held by
    // Android Keystore via flutter_secure_storage.
    databaseFactory = sqlcipher.databaseFactory;
  }

  await LocalDatabase.instance.db;
  await OmaThemeController.initialize(LocalDatabase.instance);
}

// Optional platform services must not hold the first usable screen hostage.
// Start them after the local database/theme are ready and the first frame has
// been rendered. Offline sales remain available if notification or WorkManager
// setup fails on a particular Android build/device.
Future<void> _initializeOptionalServices() async {
  try {
    debugPrint('OmaStartup: initializing local notification permissions');
    await OmaPushNotifications.requestInitialPermissions(LocalDatabase.instance);
  } catch (error, stackTrace) {
    debugPrint('OmaStartup: notification permission setup failed: $error');
    debugPrint('$stackTrace');
  }

  try {
    debugPrint('OmaStartup: initializing background sync');
    await OmaBackgroundSync.initialize();
    await OmaBackgroundSync.requestStartupSync();
  } catch (error, stackTrace) {
    debugPrint('OmaStartup: background sync setup failed: $error');
    debugPrint('$stackTrace');
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb) {
    FirebaseMessaging.onBackgroundMessage(
      omaFirebaseMessagingBackgroundHandler,
    );
  }
  runApp(
    const ProviderScope(
      child: OmaMobileAppRoot(),
    ),
  );
}

class OmaMobileAppRoot extends StatefulWidget {
  const OmaMobileAppRoot({super.key});

  @override
  State<OmaMobileAppRoot> createState() => _OmaMobileAppRootState();
}

class _OmaMobileAppRootState extends State<OmaMobileAppRoot> {
  late final Future<void> _initialization;

  @override
  void initState() {
    super.initState();
    // A Future created in build can be restarted on every rebuild. Keep the
    // database, notification and background-worker initialization single-shot.
    _initialization = _initializeOma();
  }

  @override
  Widget build(BuildContext context) {
    return OmaMobileApp(initialization: _initialization);
  }
}

class OmaMobileApp extends StatefulWidget {
  const OmaMobileApp({super.key, required this.initialization});

  final Future<void> initialization;

  @override State<OmaMobileApp> createState() => _OmaMobileAppState();
}

class _OmaMobileAppState extends State<OmaMobileApp> with WidgetsBindingObserver {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => OmaThemeController.refresh(
        systemBrightness:
            WidgetsBinding.instance.platformDispatcher.platformBrightness,
      ),
    );

    widget.initialization.then((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_initializeOptionalServices());
      });
    }).catchError((Object error, StackTrace stackTrace) {
      debugPrint('OmaStartup: core initialization failed: $error');
      debugPrint('$stackTrace');
    });
  }

  @override
  void didChangePlatformBrightness() {
    OmaThemeController.refresh(
      systemBrightness:
          WidgetsBinding.instance.platformDispatcher.platformBrightness,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      OmaPushNotifications.clearPendingReminders();
      OmaThemeController.refresh(
        systemBrightness:
            WidgetsBinding.instance.platformDispatcher.platformBrightness,
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: OmaThemeController.resolvedMode,
      builder: (context, mode, _) => MaterialApp(
        title: 'Oma Mobile',
        debugShowCheckedModeBanner: false,
        themeMode: mode,
        theme: brandTheme(Brightness.light),
        darkTheme: brandTheme(Brightness.dark),
        builder: (context, child) {
          final dark = mode == ThemeMode.dark;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
              statusBarBrightness: dark ? Brightness.dark : Brightness.light,
              systemNavigationBarColor: dark
                  ? const Color(0xFF0B100D)
                  : const Color(0xFFFFFFFF),
              systemNavigationBarIconBrightness:
                  dark ? Brightness.light : Brightness.dark,
              systemNavigationBarDividerColor: Colors.transparent,
            ),
            // Android 15/16 draws Flutter behind the system status bar.
            // Keep app content below the clock/battery area while leaving the
            // system bar visible and styled by Oma's theme.
            child: ColoredBox(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: SafeArea(
                top: true,
                bottom: false,
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          );
        },
        home: FutureBuilder<void>(
          future: widget.initialization,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Scaffold(
                body: Center(child: BrandLoader()),
              );
            }

            if (snapshot.hasError) {
              return Scaffold(
                body: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const BrandLoader(size: 72, label: null),
                        const SizedBox(height: 20),
                        const Text(
                          'Unable to start OmaSales.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          snapshot.error.toString(),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }

            return const SessionGate();
          },
        ),
      ),
    );
  }
}

class SessionGate extends ConsumerStatefulWidget {
  const SessionGate({super.key});

  @override
  ConsumerState<SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends ConsumerState<SessionGate> {
  late final ApiClient api;

  @override
  void initState() {
    super.initState();
    api = ref.read(apiClientProvider);
    BiometricGuard.passwordVerifier = (password) async {
      try {
        final result = await api.verifyPassword(password);
        return result['verified'] == true;
      } catch (_) {
        return false;
      }
    };
  }

  @override
  void dispose() {
    if (BiometricGuard.passwordVerifier != null) {
      BiometricGuard.passwordVerifier = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionControllerProvider);

    return session.when(
      // Session restoration can involve a sleeping or unreachable server.
      // Keep the native offline calculator available immediately while that
      // check runs; opening it never waits for or calls the server.
      loading: () => const _SessionRestorePage(),
      error: (_, __) => LoginPage(api: api),
      data: (state) => state.authenticated
          ? _AuthenticatedShell(api: api)
          : LoginPage(api: api),
    );
  }
}

class _AuthenticatedShell extends StatefulWidget {
  const _AuthenticatedShell({required this.api});
  final ApiClient api;

  @override
  State<_AuthenticatedShell> createState() => _AuthenticatedShellState();
}

class _AuthenticatedShellState extends State<_AuthenticatedShell> {
  @override
  Widget build(BuildContext context) => AppShell(api: widget.api);
}


class _SessionRestorePage extends StatelessWidget {
  const _SessionRestorePage();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const BrandLoader(size: 76, label: null),
                  const SizedBox(height: 20),
                  const Text(
                    'Restoring your OmaSales session',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    'You can use the offline calculator while this check completes.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                  ),
                  if (!kIsWeb) ...[
                    const SizedBox(height: 22),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                        side: BorderSide(color: scheme.primary.withValues(alpha: .45)),
                      ),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const ShippingCostCalculatorPage(),
                        ),
                      ),
                      icon: const Icon(Icons.calculate_outlined),
                      label: const Text('Open offline shipping calculator'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

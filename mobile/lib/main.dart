import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory;
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';
import 'brand_loader.dart';
import 'login_background.dart';
import 'data/api_client.dart';
import 'core/network_errors.dart';
import 'data/app_session.dart';
import 'data/background_sync.dart';
import 'data/local_database.dart';
import 'data/sync_repository.dart';
import 'core/theme_controller.dart';
import 'core/biometric_guard.dart';
import 'core/push_notifications.dart';
import 'features/inventory/products_tab.dart';
import 'features/sales/sales_tab.dart';
import 'features/inventory/stock_tab.dart';
import 'features/more/more_page.dart';
import 'features/home/dashboard_page.dart';
import 'chat_page.dart';
import 'features/chat/global_chat_launcher.dart';
import 'features/shell/app_shell.dart';
import 'presentation/controllers/session_controller.dart';
import 'presentation/providers/app_providers.dart';

@pragma('vm:entry-point')
Future<void> omaFirebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await OmaPushNotifications.handleBackgroundMessage(message);
}

Future<void> _initializeOma() async {
  if (kIsWeb) {
    // Plain sqflite has no browser implementation — this swaps in the
    // IndexedDB-backed factory so the exact same LocalDatabase/SyncRepository
    // code (queries, transactions, the offline sync queue) works unmodified
    // on the web build too, instead of needing a separate web-only data layer.
    databaseFactory = databaseFactoryFfiWeb;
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
              statusBarColor: dark
                  ? const Color(0xFF101714)
                  : const Color(0xFFF7F9F7),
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
            child: SafeArea(
              top: true,
              bottom: false,
              child: child ?? const SizedBox.shrink(),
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

// The Omabuy brand: the orange and green are sampled straight from the logo.
const brandOrange = Color(0xFFFC4300);
const brandGreen = Color(0xFF039664);

/// One theme for the whole app: white surfaces and green primary actions;
/// orange is reserved for attention/warning accents.
ThemeData brandTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: brandGreen,
    brightness: brightness,
  ).copyWith(
    primary: dark ? const Color(0xFF72D9B0) : const Color(0xFF087B56),
    onPrimary: dark ? const Color(0xFF003824) : Colors.white,
    secondary: brandOrange,
    onSecondary: Colors.white,
    tertiary: dark ? const Color(0xFFFFB68F) : const Color(0xFFB5471C),
    surface: dark ? const Color(0xFF101714) : const Color(0xFFF7F9F7),
    surfaceContainerLowest: dark ? const Color(0xFF0B100D) : Colors.white,
    surfaceContainerLow: dark ? const Color(0xFF151D18) : const Color(0xFFF1F5F2),
    surfaceContainer: dark ? const Color(0xFF1A241E) : const Color(0xFFEBF1ED),
    surfaceContainerHigh: dark ? const Color(0xFF222D26) : const Color(0xFFE4ECE7),
    surfaceContainerHighest: dark ? const Color(0xFF2B3730) : const Color(0xFFDDE7E1),
    onSurface: dark ? const Color(0xFFE7F0EA) : const Color(0xFF17231C),
    onSurfaceVariant: dark ? const Color(0xFFB8C8BE) : const Color(0xFF53645A),
    outline: dark ? const Color(0xFF46564B) : const Color(0xFFD2DED6),
    outlineVariant: dark ? const Color(0xFF344238) : const Color(0xFFE3EAE5),
  );

  final radius = BorderRadius.circular(22);
  final subtleBorder = BorderSide(color: scheme.outlineVariant, width: 1);

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: brightness,
    scaffoldBackgroundColor: scheme.surface,
    visualDensity: VisualDensity.standard,
    splashFactory: InkSparkle.splashFactory,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.macOS: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
      },
    ),
    textTheme: TextTheme(
      headlineLarge: TextStyle(color: scheme.onSurface, fontSize: 30, height: 1.12, fontWeight: FontWeight.w900, letterSpacing: -1.1),
      headlineMedium: TextStyle(color: scheme.onSurface, fontSize: 25, height: 1.16, fontWeight: FontWeight.w800, letterSpacing: -.7),
      headlineSmall: TextStyle(color: scheme.onSurface, fontSize: 21, height: 1.2, fontWeight: FontWeight.w800, letterSpacing: -.45),
      titleLarge: TextStyle(color: scheme.onSurface, fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -.25),
      titleMedium: TextStyle(color: scheme.onSurface, fontSize: 15, fontWeight: FontWeight.w700),
      titleSmall: TextStyle(color: scheme.onSurface, fontSize: 13, fontWeight: FontWeight.w700),
      bodyLarge: TextStyle(color: scheme.onSurface, fontSize: 15, height: 1.45),
      bodyMedium: TextStyle(color: scheme.onSurface, fontSize: 13, height: 1.42),
      bodySmall: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11, height: 1.4),
      labelLarge: TextStyle(color: scheme.onSurface, fontSize: 13, fontWeight: FontWeight.w800),
      labelMedium: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11, fontWeight: FontWeight.w700),
      labelSmall: TextStyle(color: scheme.onSurfaceVariant, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: .35),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      toolbarHeight: 72,
      titleTextStyle: TextStyle(
        color: scheme.onSurface,
        fontSize: 22,
        letterSpacing: -.65,
        fontWeight: FontWeight.w800,
      ),
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      elevation: dark ? 0 : 1.2,
      shadowColor: const Color(0xFF173D2D).withValues(alpha: .07),
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: subtleBorder,
      ),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: 1,
      space: 1,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: scheme.onSurfaceVariant,
      textColor: scheme.onSurface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      minLeadingWidth: 42,
      horizontalTitleGap: 14,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titleTextStyle: TextStyle(
        color: scheme.onSurface,
        fontSize: 14,
        fontWeight: FontWeight.w800,
        letterSpacing: -.15,
      ),
      subtitleTextStyle: TextStyle(
        color: scheme.onSurfaceVariant,
        fontSize: 12,
        height: 1.35,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      elevation: 10,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      textStyle: TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w600),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.primary.withValues(alpha: .12),
      circularTrackColor: scheme.primary.withValues(alpha: .12),
    ),

    navigationBarTheme: NavigationBarThemeData(
      height: 72,
      backgroundColor: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primary.withValues(alpha: dark ? .22 : .12),
      elevation: 0,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 11,
          letterSpacing: -.1,
          fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
        size: 23,
        color: states.contains(WidgetState.selected)
            ? scheme.primary
            : scheme.onSurfaceVariant,
      )),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: scheme.surfaceContainerLowest,
      indicatorColor: scheme.primary.withValues(alpha: dark ? .22 : .12),
      selectedIconTheme: IconThemeData(color: scheme.primary),
      unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
      selectedLabelTextStyle: TextStyle(
        color: scheme.primary,
        fontWeight: FontWeight.w800,
      ),
      unselectedLabelTextStyle: TextStyle(
        color: scheme.onSurfaceVariant,
        fontWeight: FontWeight.w600,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      floatingLabelBehavior: FloatingLabelBehavior.auto,
      labelStyle: TextStyle(
        color: scheme.onSurfaceVariant,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
      hintStyle: TextStyle(color: scheme.onSurfaceVariant.withValues(alpha: .78)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(17),
        borderSide: subtleBorder,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: subtleBorder,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.primary, width: 1.8),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.error, width: 1.8),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        minimumSize: const Size(48, 50),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: scheme.primary,
        minimumSize: const Size(48, 50),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        side: BorderSide(color: scheme.outline),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: scheme.primary,
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: scheme.onSurfaceVariant,
        minimumSize: const Size(44, 44),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surfaceContainer,
      selectedColor: scheme.primary.withValues(alpha: .14),
      side: BorderSide(color: scheme.outlineVariant),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      labelStyle: TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w600),
      secondaryLabelStyle: TextStyle(color: scheme.primary, fontWeight: FontWeight.w700),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: TextStyle(color: scheme.onInverseSurface),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      titleTextStyle: TextStyle(
        color: scheme.onSurface,
        fontSize: 20,
        fontWeight: FontWeight.w900,
        letterSpacing: -.3,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: scheme.surfaceContainerLowest,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      headerBackgroundColor: scheme.primaryContainer,
      headerForegroundColor: scheme.onPrimaryContainer,
    ),
  );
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
      loading: () => const Scaffold(
        body: Center(child: BrandLoader()),
      ),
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

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.api});

  final ApiClient api;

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

import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory;
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';
import 'brand_loader.dart';
import 'invoice_actions.dart';
import 'login_background.dart';
import 'product_photo.dart';
import 'data/api_client.dart';
import 'core/network_errors.dart';
import 'data/app_session.dart';
import 'data/background_sync.dart';
import 'data/local_database.dart';
import 'data/sale_kind.dart';
import 'data/sync_repository.dart';
import 'core/theme_controller.dart';
import 'core/biometric_guard.dart';
import 'core/push_notifications.dart';
import 'theme_settings_page.dart';
import 'full_features.dart';
import 'features/inventory/products_tab.dart';
import 'features/sales/sales_tab.dart';
import 'new_sale_page.dart';
import 'journey_widgets.dart';
import 'chat_page.dart';
import 'profile_page.dart';
import 'widgets/user_identity_badge.dart';
import 'presentation/controllers/dashboard_controller.dart';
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

class GlobalChatLauncher extends StatefulWidget {
  const GlobalChatLauncher({super.key, required this.api});
  final ApiClient api;

  @override
  State<GlobalChatLauncher> createState() => _GlobalChatLauncherState();
}

class _GlobalChatLauncherState extends State<GlobalChatLauncher>
    with SingleTickerProviderStateMixin {
  static const _lastReadKey = 'team_chat_last_read_id';

  bool open = false;
  int unreadCount = 0;
  int? _latestMessageId;
  bool _initialised = false;
  int? _pendingChatMessageId;
  Timer? _poller;
  late final AnimationController _pulseController;
  VoidCallback? _pushListener;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _poller = Timer.periodic(
      const Duration(seconds: 4),
      (_) => _checkForUnreadMessages(),
    );
    _pushListener = () => _handlePushRequest(
          OmaPushNotifications.chatOpenRequest.value,
        );
    OmaPushNotifications.chatOpenRequest.addListener(_pushListener!);
    _checkForUnreadMessages();
    _handlePushRequest(OmaPushNotifications.chatOpenRequest.value);
    if (kIsWeb) {
      final messageId = Uri.base.queryParameters['chat_message_id'];
      if (messageId != null && messageId.isNotEmpty) {
        _pendingChatMessageId = int.tryParse(messageId);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !open) _openChat();
        });
      }
    }
  }

  void _handlePushRequest(Map<String, dynamic>? data) {
    if (!mounted || data == null || data['type'] != 'chat_message') return;
        final messageId = int.tryParse('${data['chat_message_id'] ?? ''}');
    _pendingChatMessageId = messageId;
    OmaPushNotifications.chatOpenRequest.value = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !open) _openChat();
    });
  }

  @override
  void dispose() {
    _poller?.cancel();
    if (_pushListener != null) {
      OmaPushNotifications.chatOpenRequest.removeListener(_pushListener!);
    }
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _checkForUnreadMessages() async {
    if (open) return;

    try {
      final rows = (await widget.api.chatMessages(limit: 100))
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();

      if (!mounted || rows.isEmpty) return;

      rows.sort(
        (a, b) => (int.tryParse('${a['id']}') ?? 0)
            .compareTo(int.tryParse('${b['id']}') ?? 0),
      );

      final latest = int.tryParse('${rows.last['id']}');
      if (latest == null) return;

      final stored = await LocalDatabase.instance.getMeta(_lastReadKey);
      final lastRead = int.tryParse(stored ?? '');

      if (!_initialised && lastRead == null) {
        await LocalDatabase.instance.setMeta(_lastReadKey, '$latest');
        if (!mounted) return;
        setState(() {
          _latestMessageId = latest;
          unreadCount = 0;
          _initialised = true;
        });
        return;
      }

      final effectiveLastRead = lastRead ?? 0;
      final unreadRows = rows.where((message) {
        final id = int.tryParse('${message['id']}') ?? 0;
        final senderId = int.tryParse('${message['sender_user_id']}');
        return id > effectiveLastRead && senderId != AppSession.userId;
      }).toList();

      final nextCount = unreadRows.length;
      final hadNewerMessage = _latestMessageId != null &&
          latest > _latestMessageId!;

      if (!mounted) return;
      setState(() {
        _latestMessageId = latest;
        unreadCount = nextCount;
        _initialised = true;
      });

      if ((hadNewerMessage || nextCount > 0) &&
          !_pulseController.isAnimating) {
        _pulseController.repeat(reverse: true);
      } else if (nextCount == 0) {
        _pulseController.stop();
        _pulseController.value = 0;
      }
    } catch (_) {}
  }

  Future<void> _markChatRead() async {
    try {
      final rows = (await widget.api.chatMessages(limit: 100))
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      if (rows.isEmpty) return;

      rows.sort(
        (a, b) => (int.tryParse('${a['id']}') ?? 0)
            .compareTo(int.tryParse('${b['id']}') ?? 0),
      );

      final latest = int.tryParse('${rows.last['id']}');
      if (latest == null) return;

      await LocalDatabase.instance.setMeta(_lastReadKey, '$latest');
      if (!mounted) return;
      setState(() {
        _latestMessageId = latest;
        unreadCount = 0;
      });
      _pulseController.stop();
      _pulseController.value = 0;
    } catch (_) {}
  }

  Future<void> _openChat() async {
    setState(() => open = true);
    await _markChatRead();

    final targetMessageId = _pendingChatMessageId;
    _pendingChatMessageId = null;

    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close team chat',
      barrierColor: Colors.black.withValues(alpha: .35),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (context, animation, secondaryAnimation) {
        final mobile = MediaQuery.sizeOf(context).width < 700;
        final chat = ChatPage(api: widget.api, initialMessageId: targetMessageId);
        if (mobile) {
          return Material(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: SafeArea(child: chat),
          );
        }
        return SafeArea(
          child: Align(
            alignment: Alignment.bottomRight,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Material(
                color: Colors.transparent,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 560,
                    maxHeight: MediaQuery.sizeOf(context).height * .88,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: chat,
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: .94, end: 1).animate(curved),
            alignment: Alignment.bottomRight,
            child: child,
          ),
        );
      },
    );

    if (mounted) {
      setState(() => open = false);
      await _markChatRead();
      _checkForUnreadMessages();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Positioned(
      right: 18,
      bottom: 94,
      child: AnimatedBuilder(
        animation: _pulseController,
        builder: (context, child) {
          final pulse = _pulseController.value;
          return Transform.scale(
            scale: unreadCount > 0 ? 1 + pulse * .055 : 1,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                boxShadow: unreadCount > 0
                    ? [
                        BoxShadow(
                          color: scheme.primary.withValues(alpha: .28 + pulse * .30),
                          blurRadius: 12 + pulse * 14,
                          spreadRadius: 2 + pulse * 3,
                        ),
                      ]
                    : const [],
              ),
              child: child,
            ),
          );
        },
        child: FloatingActionButton.extended(
          heroTag: 'global-team-chat',
          onPressed: open ? null : _openChat,
          backgroundColor:
              unreadCount > 0 ? scheme.primary : scheme.primaryContainer,
          foregroundColor:
              unreadCount > 0 ? scheme.onPrimary : scheme.onPrimaryContainer,
          icon: Stack(
            clipBehavior: Clip.none,
            children: [
              const Icon(Icons.forum_rounded),
              if (unreadCount > 0)
                Positioned(
                  right: -10,
                  top: -11,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 22),
                    height: 22,
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: scheme.secondary,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: unreadCount > 0
                            ? scheme.primary
                            : scheme.surface,
                        width: 2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: scheme.secondary.withValues(alpha: .35),
                          blurRadius: 8,
                        ),
                      ],
                    ),
                    child: Text(
                      unreadCount > 99 ? '99+' : '$unreadCount',
                      style: TextStyle(
                        color: scheme.onSecondary,
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          label: Text(
            unreadCount > 0
                ? '${unreadCount == 1 ? 'New chat' : 'New chats'}'
                : 'Team chat',
          ),
        ),
      ),
    );
  }
}

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.api});

  final ApiClient api;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  final local = LocalDatabase.instance;

  late final repo = SyncRepository(
    widget.api,
    local,
  );

  StreamSubscription<List<ConnectivityResult>>? connectivity;

  // Home is the center destination in the shared app/web navigation.
  int tab = 2;
  bool syncing = false;
  String syncText = 'Ready';
  int refreshKey = 0;
  Timer? inactivityTimer;
  DateTime _lastActivity = DateTime.now();

  @override
  void initState() {
    super.initState();

    // LoginPage enters AppShell directly, so the SessionGate verifier must
    // also be installed here for biometric-protected settings and actions.
    BiometricGuard.passwordVerifier = (password) async {
      try {
        final result = await widget.api.verifyPassword(password);
        return result['verified'] == true;
      } catch (_) {
        return false;
      }
    };

    // Register push notifications on every authenticated entry path,
    // including a fresh login that bypasses _AuthenticatedShell.
    OmaPushNotifications.initialize(widget.api);

    _lastActivity = DateTime.now();
    inactivityTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => _checkInactivity(),
    );

    _validateServerSession();
    AppSession.refresh(widget.api);

    connectivity = Connectivity()
        .onConnectivityChanged
        .listen((results) {
          if (results.any((result) => result != ConnectivityResult.none)) {
            sync(silent: true);
          }
        });

    sync(silent: true);
  }

  Future<void> _validateServerSession() async {
    try {
      await widget.api.me();
    } on ApiException catch (e) {
      if (e.statusCode != 401 || !mounted) return;
      await widget.api.clearToken();
      AppSession.reset();
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => LoginPage(api: widget.api)),
        (_) => false,
      );
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Your session expired. Sign in again or use biometrics.'),
        ),
      );
    } catch (_) {
      // A temporary network failure is not a logout.
    }
  }

  Future<void> sync({bool silent = false}) async {
    if (syncing) return;

    if (mounted) {
      setState(() => syncing = true);
    }

    try {
      final result = await repo.syncOnce();

      if (mounted) {
        setState(() {
          syncText = result.downloaded > 0 || result.completed > 0
              ? 'Synced • ${result.completed} sent, '
                  '${result.downloaded} received'
              : 'Up to date';

          refreshKey++;
        });
      }
    } catch (e) {
      if (!silent && mounted) {
        showNetworkError(
          context,
          e,
          onRetry: () => sync(silent: false),
        );
      }

      if (mounted) {
        setState(() => syncText = 'Offline • local work is safe');
      }
    } finally {
      if (mounted) {
        setState(() => syncing = false);
      }
    }
  }

  void _touchActivity() {
    _lastActivity = DateTime.now();
  }

  Future<void> _checkInactivity() async {
    if (DateTime.now().difference(_lastActivity) < const Duration(hours: 6)) {
      return;
    }

    await widget.api.clearToken();
    AppSession.reset();

    if (!mounted) return;

    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => LoginPage(api: widget.api)),
      (_) => false,
    );

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('You were logged out after 6 hours of inactivity.')),
    );
  }

  Future<void> logout() async {
    await widget.api.clearToken();
    // Keep the device biometric credential across an explicit sign-out so
    // this previously trusted device can use its OS biometric to sign in
    // again. The server-side credential is invalidated when the password changes.
    AppSession.reset();

    if (!mounted) return;

    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => LoginPage(api: widget.api),
      ),
      (_) => false,
    );
  }

  @override
  void dispose() {
    connectivity?.cancel();
    inactivityTimer?.cancel();
    if (BiometricGuard.passwordVerifier != null) {
      BiometricGuard.passwordVerifier = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Same destination order on Android, iOS and Flutter Web.
    // Home is deliberately the physical center item.
    final pages = [
      SalesPage(
        api: widget.api,
        local: local,
        repo: repo,
        refreshKey: refreshKey,
      ),
      ProductsPage(
        api: widget.api,
        local: local,
        repo: repo,
        refreshKey: refreshKey,
      ),
      DashboardPage(
        api: widget.api,
        local: local,
        repo: repo,
        syncText: syncText,
        syncing: syncing,
        onSync: sync,
        refreshKey: refreshKey,
      ),
      StockPage(
        api: widget.api,
        local: local,
        repo: repo,
        refreshKey: refreshKey,
      ),
      MorePage(
        api: widget.api,
        local: local,
        repo: repo,
        onLogout: logout,
        onSync: sync,
        refreshKey: refreshKey,
      ),
    ];

    final content = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _touchActivity(),
      onPointerMove: (_) => _touchActivity(),
      onPointerSignal: (_) => _touchActivity(),
      child: IndexedStack(
        index: tab,
        children: pages,
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 1100;

        Widget workspace() {
          return Stack(
            children: [
              Positioned.fill(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1480),
                    child: content,
                  ),
                ),
              ),
              GlobalChatLauncher(api: widget.api),
            ],
          );
        }

        if (wide) {
          return Scaffold(
            body: Row(
              children: [
                NavigationRail(
                  selectedIndex: tab,
                  onDestinationSelected: (i) => setState(() => tab = i),
                  labelType: NavigationRailLabelType.all,
                  leading: Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 18),
                    child: InkWell(
                      onTap: () => setState(() => tab = 2),
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Image.asset('assets/images/app_icon.png', width: 38, height: 38),
                      ),
                    ),
                  ),
                  destinations: const [
                    NavigationRailDestination(
                      icon: Icon(Icons.receipt_long_outlined),
                      selectedIcon: Icon(Icons.receipt_long),
                      label: Text('Sales'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.inventory_2_outlined),
                      selectedIcon: Icon(Icons.inventory_2),
                      label: Text('Products'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.dashboard_outlined),
                      selectedIcon: Icon(Icons.dashboard),
                      label: Text('Home'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.warehouse_outlined),
                      selectedIcon: Icon(Icons.warehouse),
                      label: Text('Stock'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.more_horiz),
                      selectedIcon: Icon(Icons.more_horiz),
                      label: Text('More'),
                    ),
                  ],
                ),
                const VerticalDivider(width: 1),
                Expanded(child: workspace()),
              ],
            ),
          );
        }

        return Scaffold(
          body: workspace(),
          bottomNavigationBar: _OmaBottomNavigation(
            selectedIndex: tab,
            onSelected: (i) => setState(() => tab = i),
          ),
        );
      },
    );

  }
}

class _OmaBottomNavigation extends StatelessWidget {
  const _OmaBottomNavigation({
    required this.selectedIndex,
    required this.onSelected,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget destination(int index, IconData icon, String label) {
      final selected = selectedIndex == index;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          label: label,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => onSelected(index),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(
                color: selected
                    ? scheme.primary.withValues(alpha: .10)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(17),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedScale(
                    scale: selected ? 1.12 : 1,
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutBack,
                    child: Icon(icon,
                      size: 22,
                      color: selected ? scheme.primary : scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 4),
                  AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 180),
                    style: TextStyle(
                      color: selected ? scheme.primary : scheme.onSurfaceVariant,
                      fontSize: 10,
                      fontWeight: selected ? FontWeight.w900 : FontWeight.w600,
                      letterSpacing: selected ? .1 : 0,
                    ),
                    child: Text(label),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(13, 5, 13, 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(7, 7, 7, 7),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: scheme.outlineVariant.withValues(alpha: .8)),
          boxShadow: [
            BoxShadow(
              color: scheme.primary.withValues(alpha: .07),
              blurRadius: 30,
              spreadRadius: 1,
              offset: const Offset(0, 9),
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: .045),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            destination(0, Icons.receipt_long_rounded, 'Sales'),
            destination(1, Icons.inventory_2_rounded, 'Products'),
            Expanded(
              child: _OmaHomeNavButton(
                selected: selectedIndex == 2,
                onTap: () => onSelected(2),
              ),
            ),
            destination(3, Icons.warehouse_rounded, 'Stock'),
            destination(4, Icons.grid_view_rounded, 'More'),
          ],
        ),
      ),
    );
  }
}

class _OmaHomeNavButton extends StatefulWidget {
  const _OmaHomeNavButton({required this.selected, required this.onTap});

  final bool selected;
  final VoidCallback onTap;

  @override
  State<_OmaHomeNavButton> createState() => _OmaHomeNavButtonState();
}

class _OmaHomeNavButtonState extends State<_OmaHomeNavButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _breath,
      builder: (context, child) {
        final pulse = _breath.value;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onTap: widget.onTap,
              behavior: HitTestBehavior.opaque,
              child: AnimatedScale(
                scale: widget.selected ? 1.06 : 1,
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutBack,
                child: Container(
                  width: 58,
                  height: 58,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        brandOrange.withValues(alpha: .92),
                        scheme.primary.withValues(alpha: .96),
                        scheme.primary,
                      ],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: scheme.primary.withValues(
                          alpha: widget.selected ? .25 + pulse * .10 : .12,
                        ),
                        blurRadius: widget.selected ? 17 + pulse * 5 : 12,
                        spreadRadius: widget.selected ? 1 + pulse : 0,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: scheme.surfaceContainerLowest,
                    ),
                    child: Container(
                      margin: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            scheme.primary,
                            const Color(0xFF07563F),
                          ],
                        ),
                      ),
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        transitionBuilder: (child, animation) => ScaleTransition(
                          scale: animation,
                          child: FadeTransition(opacity: animation, child: child),
                        ),
                        child: Icon(
                          widget.selected
                              ? Icons.space_dashboard_rounded
                              : Icons.home_rounded,
                          key: ValueKey(widget.selected),
                          color: Colors.white,
                          size: 25,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 2),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 180),
              style: TextStyle(
                color: widget.selected ? scheme.primary : scheme.onSurfaceVariant,
                fontSize: 10,
                fontWeight: FontWeight.w900,
                letterSpacing: .35,
              ),
              child: const Text('HOME'),
            ),
          ],
        );
      },
    );
  }
}

class DashboardPage extends ConsumerStatefulWidget {
  const DashboardPage({
    super.key,
    required this.api,
    required this.local,
    required this.repo,
    required this.syncText,
    required this.syncing,
    required this.onSync,
    required this.refreshKey,
  });

  final ApiClient api;
  final LocalDatabase local;
  final SyncRepository repo;
  final String syncText;
  final bool syncing;
  final Future<void> Function({bool silent}) onSync;
  final int refreshKey;

  @override
  ConsumerState<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends ConsumerState<DashboardPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) load();
    });
  }

  @override
  void didUpdateWidget(covariant DashboardPage oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.refreshKey != widget.refreshKey) {
      load();
    }
  }

  Future<void> load() async {
    await ref.read(dashboardControllerProvider.notifier).refresh();
  }
  @override
  Widget build(BuildContext context) {
    final dashboard = ref.watch(dashboardControllerProvider);
    final data = dashboard.valueOrNull?.data ?? <String, dynamic>{};
    final pending = dashboard.valueOrNull?.pendingOperations ?? 0;
    final scheme = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 760;

    void open(Widget page) => Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => page),
    );

    Widget metric({
      required String label,
      required String value,
      required IconData icon,
      Color? accent,
      VoidCallback? onTap,
    }) {
      final color = accent ?? scheme.primary;
      return Material(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Container(
            constraints: const BoxConstraints(minHeight: 112),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(children: [
                  Container(
                    width: 34, height: 34,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(icon, color: color, size: 19),
                  ),
                  const Spacer(),
                  if (onTap != null)
                    Icon(Icons.arrow_outward_rounded,
                      size: 16, color: scheme.onSurfaceVariant),
                ]),
                const SizedBox(height: 14),
                Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w900, letterSpacing: -.6)),
                const SizedBox(height: 3),
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ),
      );
    }

    Widget shortcut(IconData icon, String title, VoidCallback action) {
      return Material(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(17),
        child: InkWell(
          onTap: action,
          borderRadius: BorderRadius.circular(17),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 15),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(17),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: Row(children: [
              Container(
                width: 38, height: 38,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: scheme.onPrimaryContainer, size: 20),
              ),
              const SizedBox(width: 11),
              Expanded(child: Text(title,
                maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
              Icon(Icons.chevron_right_rounded,
                color: scheme.onSurfaceVariant, size: 20),
            ]),
          ),
        ),
      );
    }

    Widget sectionTitle(String title, {String? trailing}) => Padding(
      padding: const EdgeInsets.only(bottom: 12, top: 25),
      child: Row(children: [
        Expanded(child: Text(title,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w900, letterSpacing: -.25))),
        if (trailing != null)
          Text(trailing, style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600)),
      ]),
    );

    return RefreshIndicator(
      onRefresh: () async {
        await widget.onSync(silent: false);
        await load();
      },
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(wide ? 28 : 18, 16, wide ? 28 : 18, 8),
              child: Container(
                clipBehavior: Clip.antiAlias,
                padding: const EdgeInsets.fromLTRB(21, 20, 17, 21),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF062F24), Color(0xFF087653), Color(0xFF0B5941)],
                    stops: [0, .58, 1],
                  ),
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF07583F).withValues(alpha: .22),
                      blurRadius: 28,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: Stack(
                  children: [
                    Positioned(
                      right: -62,
                      top: -82,
                      child: Container(
                        width: 205,
                        height: 205,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white.withValues(alpha: .08), width: 1.2),
                        ),
                      ),
                    ),
                    Positioned(
                      right: -28,
                      bottom: -108,
                      child: Container(
                        width: 185,
                        height: 185,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: brandOrange.withValues(alpha: .12),
                        ),
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Image.asset(
                              'assets/images/logo.png',
                              width: 174,
                              height: 42,
                              fit: BoxFit.contain,
                              alignment: Alignment.centerLeft,
                              errorBuilder: (_, __, ___) => const Text(
                                'OMA',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 25,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 2.2,
                                ),
                              ),
                            ),
                            const Spacer(),
                            Material(
                              color: Colors.white.withValues(alpha: .13),
                              shape: const CircleBorder(),
                              child: IconButton(
                                tooltip: kIsWeb ? 'Refresh dashboard' : 'Sync workspace',
                                onPressed: widget.syncing ? null : () => widget.onSync(silent: false),
                                icon: widget.syncing
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                      )
                                    : const Icon(Icons.sync_rounded, color: Colors.white, size: 21),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 22),
                        Text(
                          'Good to see you,',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: .76),
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 3),
                        UserIdentityBadge(
                          username: AppSession.username.isEmpty
                              ? 'Your team'
                              : AppSession.username,
                          isAdmin: AppSession.isAdmin,
                          isPrimaryAdmin: AppSession.isPrimaryAdmin,
                          nameStyle: const TextStyle(
                            color: Colors.white,
                            fontSize: 29,
                            height: 1.08,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -1.0,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Your business, beautifully in control.',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: .82),
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 17),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: .12),
                                borderRadius: BorderRadius.circular(30),
                                border: Border.all(color: Colors.white.withValues(alpha: .14)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: const BoxDecoration(color: Color(0xFF7BE0B3), shape: BoxShape.circle),
                                  ),
                                  const SizedBox(width: 7),
                                  Text(
                                    widget.syncing ? 'SYNCING WORKSPACE' : (kIsWeb ? 'LIVE WORKSPACE' : 'WORKSPACE READY'),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 9,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: .8,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Spacer(),
                            Icon(Icons.north_east_rounded, color: brandOrange.withValues(alpha: .95), size: 21),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(wide ? 28 : 18, 14, wide ? 28 : 18, 32),
            sliver: SliverList(delegate: SliverChildListDelegate([
              // Prominent, high-contrast action surface replaces the old
              // stack of generic buttons and keeps the two sale paths obvious.
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft, end: Alignment.bottomRight,
                    colors: [scheme.primary, scheme.primary.withValues(alpha: .82)],
                  ),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const Expanded(child: Text('Ready to make a sale?',
                      style: TextStyle(color: Colors.white, fontSize: 18,
                        fontWeight: FontWeight.w900, letterSpacing: -.3))),
                    Icon(Icons.point_of_sale_rounded,
                      color: Colors.white.withValues(alpha: .9), size: 25),
                  ]),
                  const SizedBox(height: 5),
                  Text('Create a preorder or sell from available stock.',
                    style: TextStyle(color: Colors.white.withValues(alpha: .82), fontSize: 12)),
                  const SizedBox(height: 16),
                  Wrap(spacing: 9, runSpacing: 9, children: [
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white, foregroundColor: scheme.primary,
                        minimumSize: const Size(0, 46),
                      ),
                      onPressed: () => open(const NewSalePage()),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Preorder sale'),
                    ),
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white.withValues(alpha: .18),
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 46),
                      ),
                      onPressed: () => open(const NewSalePage(stocked: true)),
                      icon: const Icon(Icons.inventory_2_outlined),
                      label: const Text('Stock sale'),
                    ),
                  ]),
                ]),
              ),
              if (!kIsWeb) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Row(children: [
                    Icon(widget.syncing ? Icons.sync_rounded : Icons.cloud_done_rounded,
                      color: scheme.primary, size: 21),
                    const SizedBox(width: 10),
                    Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.syncing ? 'Syncing your workspace' : widget.syncText,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                        const SizedBox(height: 2),
                        Text(pending == 0 ? 'Everything is up to date' :
                          '$pending item(s) safely waiting to sync',
                          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                      ],
                    )),
                    if (widget.syncing)
                      const SizedBox(width: 18, height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                  ]),
                ),
              ],
              sectionTitle('Today at a glance', trailing: 'LIVE BUSINESS OVERVIEW'),
              if (dashboard.hasValue)
                GridView.count(
                  crossAxisCount: wide ? 4 : 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 11,
                  mainAxisSpacing: 11,
                  childAspectRatio: wide ? 1.42 : 1.34,
                  children: [
                    metric(label: 'Sales today', value: '₦${_money(data['sales_today'])}',
                      icon: Icons.payments_rounded,
                      onTap: () => open(SalesPage(api: widget.api, local: widget.local,
                        repo: widget.repo, refreshKey: widget.refreshKey))),
                    metric(label: 'Profit today', value: '₦${_money(data['profit_today'])}',
                      icon: Icons.trending_up_rounded,
                      accent: const Color(0xFF16865D),
                      onTap: () => open(ReportsPage(api: widget.api))),
                    metric(label: 'Pending shipments', value: '${data['pending_shipments'] ?? 0}',
                      icon: Icons.local_shipping_rounded,
                      onTap: () => open(BatchesPage(api: widget.api, repo: widget.repo,
                        isAdmin: AppSession.isAdmin))),
                    metric(label: 'Low stock items', value: '${data['low_stock_count'] ?? 0}',
                      icon: Icons.warning_amber_rounded,
                      accent: const Color(0xFFCA761C),
                      onTap: () => open(ProductsPage(api: widget.api, local: widget.local,
                        repo: widget.repo, refreshKey: widget.refreshKey))),
                    metric(label: 'Shipping owed', value: '₦${data['shipping_owed'] ?? 0}',
                      icon: Icons.account_balance_wallet_rounded,
                      onTap: () => open(ReportsPage(api: widget.api))),
                    metric(label: 'Batches in transit', value: '${data['batches_in_transit'] ?? 0}',
                      icon: Icons.flight_takeoff_rounded,
                      onTap: () => open(BatchesPage(api: widget.api, repo: widget.repo,
                        isAdmin: AppSession.isAdmin))),
                    metric(label: 'Sync exceptions', value: '${data['sync_exceptions'] ?? 0}',
                      icon: Icons.sync_problem_rounded,
                      accent: scheme.error,
                      onTap: () => widget.onSync(silent: false)),
                  ],
                )
              else if (dashboard.hasError)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: scheme.errorContainer.withValues(alpha: .42),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: scheme.error.withValues(alpha: .22),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.cloud_off_rounded,
                            color: scheme.error,
                            size: 22,
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              'Dashboard could not load',
                              style: TextStyle(
                                color: scheme.onSurface,
                                fontWeight: FontWeight.w900,
                                fontSize: 15,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        userFacingError(dashboard.error!),
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          height: 1.45,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 14),
                      OutlinedButton.icon(
                        onPressed: load,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('Try again'),
                      ),
                    ],
                  ),
                )
              else
                const SizedBox(
                  height: 150,
                  child: Center(child: BrandLoader(size: 52)),
                ),
              sectionTitle('Shortcuts', trailing: 'COMMON TASKS'),
              GridView.count(
                crossAxisCount: wide ? 3 : 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: wide ? 3.1 : 2.65,
                children: [
                  shortcut(Icons.receipt_long_rounded, 'Sales & orders',
                    () => open(SalesPage(api: widget.api, local: widget.local,
                      repo: widget.repo, refreshKey: widget.refreshKey))),
                  shortcut(Icons.inventory_2_rounded, 'Products',
                    () => open(ProductsPage(api: widget.api, local: widget.local,
                      repo: widget.repo, refreshKey: widget.refreshKey))),
                  shortcut(Icons.hub_rounded, 'Fulfilment Centre',
                    () => open(FulfilmentCentrePage(api: widget.api, repo: widget.repo,
                      isAdmin: AppSession.isAdmin))),
                  shortcut(Icons.local_shipping_rounded, 'Shipment batches',
                    () => open(BatchesPage(api: widget.api, repo: widget.repo,
                      isAdmin: AppSession.isAdmin))),
                  shortcut(Icons.timeline_rounded, 'Order journey',
                    () => open(JourneyPage(api: widget.api, local: widget.local))),
                  shortcut(Icons.delivery_dining_rounded, 'Deliveries',
                    () => open(DeliveriesPage(api: widget.api, repo: widget.repo))),
                  shortcut(Icons.bar_chart_rounded, 'Reports',
                    () => open(ReportsPage(api: widget.api))),
                  shortcut(Icons.add_box_rounded, 'Adjust stock',
                    () => open(StockPage(api: widget.api, local: widget.local,
                      repo: widget.repo, refreshKey: widget.refreshKey))),
                ],
              ),
              if ((data['low_stock_products'] as List?)?.isNotEmpty == true) ...[
                sectionTitle('Needs attention', trailing: 'LOW STOCK'),
                Container(
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Column(children: [
                    ...List<dynamic>.from(data['low_stock_products']).take(8).toList()
                      .asMap().entries.map((entry) {
                        final item = entry.value;
                        return Column(children: [
                          ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 3),
                            leading: Container(width: 38, height: 38,
                              decoration: BoxDecoration(
                                color: scheme.tertiaryContainer,
                                borderRadius: BorderRadius.circular(12)),
                              child: Icon(Icons.inventory_2_outlined,
                                color: scheme.onTertiaryContainer, size: 19)),
                            title: Text('${item['name']}',
                              style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text(item['sku']?.toString() ?? 'No SKU'),
                            trailing: Text('${item['stock']} left',
                              style: TextStyle(color: scheme.error,
                                fontWeight: FontWeight.w800, fontSize: 12)),
                          ),
                          if (entry.key < List<dynamic>.from(data['low_stock_products']).take(8).length - 1)
                            Divider(height: 1, indent: 15, endIndent: 15,
                              color: scheme.outlineVariant),
                        ]);
                      }),
                  ]),
                ),
              ],
            ])),
          ),
        ],
      ),
    );
  }
}

class StockPage extends StatefulWidget {
  const StockPage({
    super.key,
    required this.api,
    required this.local,
    required this.repo,
    required this.refreshKey,
  });

  final ApiClient api;
  final LocalDatabase local;
  final SyncRepository repo;
  final int refreshKey;

  @override
  State<StockPage> createState() => _StockPageState();
}

class _StockPageState extends State<StockPage> {
  int? selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Stock'),
        actions: [
          IconButton(
            tooltip: 'Stock history',
            onPressed: () => _history(context),
            icon: const Icon(Icons.history_rounded),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: widget.local.db.then((db) => db.query(
          'products', orderBy: 'stock ASC, name ASC')),
        builder: (_, s) {
          if (!s.hasData) return const Center(child: BrandLoader());
          final rows = s.data!;
          final totalUnits = rows.fold<int>(0, (sum, p) =>
            sum + (int.tryParse('${p['stock'] ?? 0}') ?? 0));
          final lowCount = rows.where((p) =>
            (int.tryParse('${p['stock'] ?? 0}') ?? 0) <= 5).length;
          return RefreshIndicator(
            onRefresh: () async {
              await widget.repo.syncOnce().catchError((_) => SyncResult(
                completed: 0, downloaded: 0, cursor: 0));
              if (mounted) setState(() {});
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(18, 17, 18, 18),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF202D28), Color(0xFF354A40)],
                    ),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('LIVE INVENTORY',
                              style: TextStyle(color: Color(0xFFB9D8C9), fontSize: 9,
                                fontWeight: FontWeight.w900, letterSpacing: 1.25)),
                            const SizedBox(height: 7),
                            const Text('Inventory health',
                              style: TextStyle(color: Colors.white, fontSize: 22,
                                fontWeight: FontWeight.w900, letterSpacing: -.65)),
                            const SizedBox(height: 4),
                            Text('Know what is ready, moving or running low.',
                              style: TextStyle(color: Colors.white.withValues(alpha: .75),
                                fontSize: 11)),
                          ],
                        ),
                      ),
                      const Icon(Icons.stacked_bar_chart_rounded,
                        color: Color(0xFFFF9A70), size: 42),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Row(children: [
                  Expanded(child: _StockSummaryCard(
                    label: 'Products', value: '${rows.length}',
                    icon: Icons.inventory_2_rounded, color: scheme.primary)),
                  const SizedBox(width: 10),
                  Expanded(child: _StockSummaryCard(
                    label: 'Total units', value: '$totalUnits',
                    icon: Icons.warehouse_rounded, color: const Color(0xFF16865D))),
                  const SizedBox(width: 10),
                  Expanded(child: _StockSummaryCard(
                    label: 'Low stock', value: '$lowCount',
                    icon: Icons.warning_amber_rounded, color: scheme.error)),
                ]),
                const SizedBox(height: 22),
                Row(children: [
                  Expanded(child: Text('Stock levels',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w900))),
                  Text('${rows.length} items',
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11)),
                ]),
                const SizedBox(height: 10),
                if (rows.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(child: Text('No inventory items yet.')),
                  )
                else
                  ...rows.map((p) {
                    final quantity = int.tryParse('${p['stock'] ?? 0}') ?? 0;
                    final low = quantity <= 5;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 9),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                        child: Row(children: [
                          Container(
                            width: 42, height: 42,
                            decoration: BoxDecoration(
                              color: (low ? scheme.error : scheme.primary).withValues(alpha: .10),
                              borderRadius: BorderRadius.circular(13)),
                            child: Icon(Icons.inventory_2_outlined,
                              color: low ? scheme.error : scheme.primary),
                          ),
                          const SizedBox(width: 11),
                          Expanded(child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${p['name']}',
                                maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w800)),
                              const SizedBox(height: 3),
                              Text('${p['sku'] ?? 'No SKU'}',
                                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                            ],
                          )),
                          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                            Text('$quantity',
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900,
                                color: low ? scheme.error : scheme.onSurface)),
                            Text(low ? 'LOW STOCK' : 'IN STOCK',
                              style: TextStyle(fontSize: 9, letterSpacing: .5,
                                fontWeight: FontWeight.w900,
                                color: low ? scheme.error : const Color(0xFF16865D))),
                          ]),
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: 'Adjust stock',
                            onPressed: () => _adjust(context, p),
                            icon: const Icon(Icons.tune_rounded),
                          ),
                        ]),
                      ),
                    );
                  }),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _adjust(
    BuildContext context,
    Map<String, dynamic> p,
  ) async {
    final q = TextEditingController();
    final reason = TextEditingController(
      text: 'Mobile stock adjustment',
    );

    final result = await showDialog<List<String>>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Adjust ${p['name']}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Current stock: ${p['stock']}',
            ),
            const SizedBox(height: 14),
            TextField(
              controller: q,
              keyboardType:
                  const TextInputType.numberWithOptions(
                signed: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Change quantity',
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: reason,
              decoration: const InputDecoration(
                labelText: 'Reason',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(c, [q.text, reason.text]),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (result == null) return;

    final change = int.tryParse(result[0]);

    if (change == null || change == 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Enter a non-zero whole number.',
            ),
          ),
        );
      }

      return;
    }

    try {
      await widget.repo.saveStockAdjustment(
        productId: p['id'] as int,
        changeQty: change,
        reason: result[1],
      );

      if (mounted) {
        setState(() {});

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Stock updated locally and queued.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(userFacingError(e)),
          ),
        );
      }
    }
  }

  Future<void> _history(BuildContext context) async {
    final logs =
        await widget.api.stockLog().catchError((_) => []);

    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => SizedBox(
        height: MediaQuery.sizeOf(context).height * .8,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Stock history',
              style: Theme.of(context)
                  .textTheme
                  .headlineSmall,
            ),
            ...logs.map(
              (x) => ListTile(
                title: Text(
                  '${x['change_qty'] > 0 ? '+' : ''}'
                  '${x['change_qty']}',
                ),
                subtitle: Text(
                  '${x['reason'] ?? ''} • '
                  '${x['created_at'] ?? ''}',
                ),
                trailing: Text(
                  'Product #${x['product_id']}',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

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
class SyncQueuePage extends StatefulWidget {
  const SyncQueuePage({
    super.key,
    required this.repo,
    required this.local,
  });

  final SyncRepository repo;
  final LocalDatabase local;

  @override
  State<SyncQueuePage> createState() =>
      _SyncQueuePageState();
}

class _SyncQueuePageState
    extends State<SyncQueuePage> {
  Future<List<Map<String, dynamic>>> load() async =>
      (await widget.local.db).query(
        'sync_queue',
        orderBy: 'local_id DESC',
        limit: 100,
      );

  Future<void> retry() async {
    await widget.repo.retryFailed();

    if (mounted) setState(() {});
  }

  Future<void> discardFailedSale(Map<String, dynamic> row) async {
    final localSaleId = row['local_sale_id'] as int?;
    final operationId = row['operation_id']?.toString();
    if (localSaleId == null || operationId == null || operationId.isEmpty) {
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Discard failed sale?'),
        content: const Text(
          'This removes the unsynced sale from this device. If it was a stocked sale, the locally reserved stock will be restored. The server was not able to accept this sale.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    await widget.local.removeLocalSaleAndRestoreStock(localSaleId);
    await widget.local.deleteSyncOperation(operationId);

    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Failed sale discarded and local stock restored where applicable.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Sync queue'),
          actions: [
            IconButton(
              onPressed: retry,
              icon: const Icon(Icons.replay),
            ),
          ],
        ),
        body: FutureBuilder<
            List<Map<String, dynamic>>>(
          future: load(),
          builder: (_, s) {
            if (!s.hasData) {
              return const Center(
                child: BrandLoader(),
              );
            }

            final rows = s.data!;

            if (rows.isEmpty) {
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                children: [
                  _syncQueueHero(context, 0),
                  const SizedBox(height: 18),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 18),
                      child: Column(children: [
                        Icon(Icons.cloud_done_rounded,
                          size: 38, color: Theme.of(context).colorScheme.primary),
                        const SizedBox(height: 10),
                        const Text('Everything is up to date',
                          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                        const SizedBox(height: 4),
                        Text('There are no local operations waiting to sync.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant,
                            fontSize: 12)),
                      ]),
                    ),
                  ),
                ],
              );
            }

            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
              itemCount: rows.length + 1,
              itemBuilder: (_, i) {
                if (i == 0) return _syncQueueHero(context, rows.length);
                final x = rows[i - 1];
                final status =
                    x['status']?.toString() ?? '';

                return Card(
                  margin: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  child: ListTile(
                    leading: Icon(
                      status == 'failed'
                          ? Icons.error_outline
                          : status == 'synced'
                              ? Icons.cloud_done
                              : Icons.cloud_upload,
                    ),
                    title: Text(
                      x['operation_type']
                              ?.toString() ??
                          'Operation',
                    ),
                    subtitle: Text(
                      [
                        status,
                        'attempts: ${x['attempts']}',
                        if ('${x['last_error'] ?? ''}'
                            .isNotEmpty)
                          x['last_error'],
                      ].join(' • '),
                    ),
                    trailing: status == 'failed' &&
                            x['operation_type'] == 'create_sale' &&
                            x['local_sale_id'] != null
                        ? IconButton(
                            tooltip: 'Discard failed sale',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => discardFailedSale(x),
                          )
                        : null,
                  ),
                );
              },
            );
          },
        ),
      );
}

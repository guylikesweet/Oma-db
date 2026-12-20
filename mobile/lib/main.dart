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

String _money(dynamic x) {
  final n = double.tryParse('$x') ?? 0;

  return n
      .toStringAsFixed(2)
      .replaceAllMapped(
        RegExp(r'(?<=\d)(?=(\d{3})+(?!\d))'),
        (_) => ',',
      );
}

class ProductsPage extends StatefulWidget {
  const ProductsPage({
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
  State<ProductsPage> createState() => _ProductsPageState();
}

class _ProductsPageState extends State<ProductsPage> {
  final search = TextEditingController();
  String q = '';
  Future<List<Map<String, dynamic>>>? _catalogueFuture;

  @override
  void initState() {
    super.initState();
    // Refresh photo flags and product details directly from the live API.
    // Photo uploads do not necessarily create a stock/catalogue sync event.
    _catalogueFuture = _fetchCatalogue();
    widget.repo.syncOnce().then((_) {
      if (!mounted) return;
      setState(() => _catalogueFuture = _fetchCatalogue());
    }).catchError((_) {
      // The direct catalogue fetch and local cache remain available offline.
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Products'),
        actions: [
          IconButton(
            tooltip: 'Add product',
            onPressed: () => _editProduct(context, null),
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(18, 17, 18, 18),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF073B2C), Color(0xFF087653)],
                    ),
                    borderRadius: BorderRadius.circular(22),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF07583F).withValues(alpha: .13),
                        blurRadius: 20,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('PRODUCT INTELLIGENCE',
                              style: TextStyle(color: Color(0xFFB8E8D2), fontSize: 9,
                                fontWeight: FontWeight.w900, letterSpacing: 1.25)),
                            const SizedBox(height: 8),
                            const Text('Your catalogue',
                              style: TextStyle(color: Colors.white, fontSize: 22,
                                fontWeight: FontWeight.w900, letterSpacing: -.65)),
                            const SizedBox(height: 4),
                            Text('Every product. Every detail. In one place.',
                              style: TextStyle(color: Colors.white.withValues(alpha: .78),
                                fontSize: 11, fontWeight: FontWeight.w500)),
                          ],
                        ),
                      ),
                      Container(
                        width: 54,
                        height: 54,
                        decoration: BoxDecoration(
                          color: brandOrange.withValues(alpha: .17),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: brandOrange.withValues(alpha: .32)),
                        ),
                        child: const Icon(Icons.widgets_rounded, color: Color(0xFFFFA47F), size: 27),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: search,
                  onChanged: (v) => setState(() => q = v.trim()),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: 'Search name or SKU',
                    filled: true,
                    fillColor: scheme.surfaceContainerLowest,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(color: scheme.outlineVariant)),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(color: scheme.outlineVariant)),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _load(),
              builder: (_, s) {
                if (!s.hasData) {
                  return const Center(child: BrandLoader());
                }
                final rows = s.data!;
                if (rows.isEmpty) {
                  return Center(child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.inventory_2_outlined, size: 44,
                        color: scheme.onSurfaceVariant),
                      const SizedBox(height: 10),
                      const Text('No products found.',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 5),
                      Text('Add a product or change your search.',
                        style: TextStyle(color: scheme.onSurfaceVariant)),
                    ],
                  ));
                }
                return RefreshIndicator(
                  onRefresh: () async {
                    await widget.repo.syncOnce().catchError((_) => SyncResult(
                      completed: 0, downloaded: 0, cursor: 0));
                    if (!mounted) return;
                    setState(() => _catalogueFuture = _fetchCatalogue());
                    await _catalogueFuture;
                  },
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 24),
                    itemCount: rows.length,
                    itemBuilder: (_, i) {
                      final p = rows[i];
                      final stock = int.tryParse('${p['stock'] ?? 0}') ?? 0;
                      final low = stock <= 5;
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => _editProduct(context, p),
                          child: Padding(
                            padding: const EdgeInsets.all(13),
                            child: Row(children: [
                              ProductPhoto(
                                api: widget.api,
                                productId: p['id'] as int,
                                hasImage: p['has_image'] == true ||
                                    p['has_image'] == 1 ||
                                    '${p['has_image']}'.toLowerCase() == 'true',
                                size: 68,
                                borderRadius: 17,
                              ),
                              const SizedBox(width: 12),
                              Expanded(child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${p['name']}',
                                    maxLines: 1, overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.w800)),
                                  const SizedBox(height: 3),
                                  Text('${p['sku'] ?? 'No SKU'}',
                                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11)),
                                  const SizedBox(height: 7),
                                  Wrap(spacing: 6, children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: (low ? scheme.error : const Color(0xFF16865D)).withValues(alpha: .10),
                                        borderRadius: BorderRadius.circular(8)),
                                      child: Text('$stock in stock',
                                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800,
                                          color: low ? scheme.error : const Color(0xFF16865D))),
                                    ),
                                  ]),
                                ],
                              )),
                              const SizedBox(width: 8),
                              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                                Text('₦${_money(p['selling_price'] ?? p['cost'])}',
                                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
                                const SizedBox(height: 5),
                                Icon(Icons.edit_outlined, size: 17,
                                  color: scheme.onSurfaceVariant),
                              ]),
                            ]),
                          ),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _editProduct(context, null),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add product'),
      ),
    );
  }

  Future<List<Map<String, dynamic>>> _fetchCatalogue() async {
    try {
      final remote = (await widget.api.products())
          .whereType<Map>()
          .map((raw) => Map<String, dynamic>.from(raw))
          .toList()
        ..sort((a, b) => '${a['name'] ?? ''}'.compareTo('${b['name'] ?? ''}'));
      await widget.local.applyChanges([
        for (final product in remote)
          {
            'entity_type': 'product',
            'entity_id': product['id']?.toString() ?? '',
            'operation': 'upsert',
            'payload': product,
          },
      ]);
      // Use the fresh server representation for the visible catalogue so
      // image flags/URLs are never masked by stale SQLite cache values.
      return remote;
    } catch (_) {
      // Use the most recent local catalogue when offline or temporarily
      // unable to reach the server.
      final db = await widget.local.db;
      return db.query('products', orderBy: 'name ASC');
    }
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final rows = await (_catalogueFuture ??= _fetchCatalogue());

    if (q.isEmpty) return rows;

    final l = q.toLowerCase();

    return rows
        .where(
          (x) =>
              '${x['name']}'.toLowerCase().contains(l) ||
              '${x['sku'] ?? ''}'.toLowerCase().contains(l),
        )
        .toList();
  }

  Future<void> _editProduct(
    BuildContext context,
    Map<String, dynamic>? product,
  ) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => ProductDialog(
        api: widget.api,
        repo: widget.repo,
        product: product,
      ),
    );

    if (result == true && mounted) {
      setState(() => _catalogueFuture = _fetchCatalogue());
    }
  }
}

class ProductDialog extends StatefulWidget {
  const ProductDialog({
    super.key,
    required this.api,
    required this.repo,
    this.product,
  });

  final ApiClient api;
  final SyncRepository repo;
  final Map<String, dynamic>? product;

  @override
  State<ProductDialog> createState() => _ProductDialogState();
}

class _ProductDialogState extends State<ProductDialog> {
  late final name = TextEditingController(
    text: widget.product?['name']?.toString() ?? '',
  );

  late final sku = TextEditingController(
    text: widget.product?['sku']?.toString() ?? '',
  );

  late final supplierCost = TextEditingController(
    text: widget.product?['supplier_cost']?.toString() ??
            widget.product?['cost']?.toString() ?? '',
  );

  late final landedCost = TextEditingController(
    text: widget.product?['cost']?.toString() ?? '',
  );

  late final markup = TextEditingController(
    text: widget.product?['markup_percent']?.toString() ?? '0',
  );

  late final sellingPrice = TextEditingController(
    text: widget.product?['selling_price']?.toString() ?? '',
  );

  late final shippingCost = TextEditingController(
    text: widget.product?['inbound_shipping_cost']?.toString() ?? '0',
  );

  String shippingMode = 'sea';
  bool calculating = false;
  Map<String, dynamic>? costResult;

  late final l = TextEditingController(
    text: widget.product?['length_cm']?.toString() ?? '',
  );

  late final w = TextEditingController(
    text: widget.product?['width_cm']?.toString() ?? '',
  );

  late final h = TextEditingController(
    text: widget.product?['height_cm']?.toString() ?? '',
  );

  late final weight = TextEditingController(
    text: widget.product?['actual_weight_kg']?.toString() ?? '',
  );

  late final stock = TextEditingController(
    text: widget.product?['stock']?.toString() ?? '0',
  );

  bool busy = false;
  String? error;
  final ImagePicker imagePicker = ImagePicker();
  XFile? pickedImage;
  Uint8List? pickedImageBytes;
  bool removeImage = false;

  @override
  void dispose() {
    for (final c in [
      name,
      sku,
      supplierCost,
      landedCost,
      markup,
      sellingPrice,
      shippingCost,
      l,
      w,
      h,
      weight,
      stock,
    ]) {
      c.dispose();
    }

    super.dispose();
  }

  Future<void> save() async {
    if (name.text.trim().isEmpty) {
      setState(() => error = 'Product name is required.');
      return;
    }

    if (landedCost.text.trim().isEmpty) {
      setState(() => error = 'Calculate the true landed cost before saving.');
      return;
    }

    setState(() => busy = true);

    try {
      Map<String, dynamic> saved;
      if (widget.product == null) {
        saved = await widget.repo.createProductOnline(
          name: name.text,
          sku: sku.text,
          cost: landedCost.text,
          supplierCost: supplierCost.text,
          inboundShippingCost: shippingCost.text,
          markupPercent: markup.text,
          sellingPrice: sellingPrice.text,
          lengthCm: l.text,
          widthCm: w.text,
          heightCm: h.text,
          actualWeightKg: weight.text,
          stock: int.tryParse(stock.text) ?? 0,
        );
      } else {
        saved = await widget.repo.updateProductOnline(
          widget.product!['id'] as int,
          {
            'name': name.text,
            'sku': sku.text,
            'cost': landedCost.text,
            'supplier_cost': supplierCost.text,
            'inbound_shipping_cost': shippingCost.text,
            'markup_percent': markup.text,
            'selling_price': sellingPrice.text,
            'length_cm': l.text,
            'width_cm': w.text,
            'height_cm': h.text,
            'actual_weight_kg': weight.text,
          },
        );
      }

      final savedId = saved['id'] as int?;
      if (savedId != null) {
        Map<String, dynamic>? mediaResult;
        if (removeImage && widget.product?['has_image'] == true) {
          mediaResult = await widget.api.deleteProductImage(savedId);
        } else if (pickedImageBytes != null && pickedImage != null) {
          final filename = pickedImage!.name.toLowerCase();
          final mimetype = filename.endsWith('.png')
              ? 'image/png'
              : filename.endsWith('.webp')
                  ? 'image/webp'
                  : 'image/jpeg';
          mediaResult = await widget.api.uploadProductImage(
            savedId,
            pickedImageBytes!,
            mimetype: mimetype,
            filename: pickedImage!.name,
          );
        }

        // Keep the local catalogue consistent immediately; otherwise the
        // photo would exist on the server but the active page would still
        // report has_image=false until the next full sync.
        if (mediaResult != null) {
          ProductPhoto.invalidate(savedId);
          await widget.repo.local.applyChanges([
            {
              'entity_type': 'product',
              'entity_id': savedId.toString(),
              'operation': 'upsert',
              'payload': mediaResult,
            },
          ]);
        }
      }

      if (mounted) {
        Navigator.pop(context, true);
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

  Future<void> calculateTrueCost() async {
    setState(() {
      calculating = true;
      error = null;
    });
    try {
      final result = await widget.api.calculateProductCost(
        cost: supplierCost.text,
        lengthCm: l.text,
        widthCm: w.text,
        heightCm: h.text,
        actualWeightKg: weight.text,
        markupPercent: markup.text,
        mode: shippingMode,
      );
      landedCost.text = (result['landed_cost'] ?? 0).toString();
      shippingCost.text = (result['shipping_cost'] ?? 0).toString();
      sellingPrice.text = (result['selling_price'] ?? 0).toString();
      costResult = result;
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) setState(() => error = 'Could not calculate cost: $e');
    } finally {
      if (mounted) setState(() => calculating = false);
    }
  }

  Widget _financeRow(String label, dynamic value, {bool bold = false}) {
    final display = value is num ? value.toStringAsFixed(2) : '$value';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          const SizedBox(width: 12),
          Text(display, style: TextStyle(fontWeight: bold ? FontWeight.w900 : FontWeight.w600)),
        ],
      ),
    );
  }
  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(
          widget.product == null
              ? 'Add product'
              : 'Edit product',
        ),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  decoration:
                      const InputDecoration(labelText: 'Name'),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: sku,
                  decoration:
                      const InputDecoration(labelText: 'SKU'),
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (pickedImageBytes != null)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.memory(
                          pickedImageBytes!,
                          width: 64,
                          height: 64,
                          fit: BoxFit.cover,
                        ),
                      )
                    else if (widget.product?['has_image'] == true && !removeImage)
                      FutureBuilder<Uint8List>(
                        future: widget.api.productImage(widget.product!['id'] as int),
                        builder: (context, snapshot) {
                          if (!snapshot.hasData) {
                            return const SizedBox(
                              width: 64,
                              height: 64,
                              child: Center(child: Icon(Icons.image_outlined)),
                            );
                          }
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.memory(
                              snapshot.data!,
                              width: 64,
                              height: 64,
                              fit: BoxFit.cover,
                            ),
                          );
                        },
                      )
                    else
                      const SizedBox(
                        width: 64,
                        height: 64,
                        child: Icon(Icons.image_outlined),
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            onPressed: busy || calculating
                                ? null
                                : () async {
                                    try {
                                      final file = await imagePicker.pickImage(
                                        source: ImageSource.gallery,
                                        imageQuality: 90,
                                      );
                                      if (file == null) return;
                                      final bytes = await file.readAsBytes();
                                      if (bytes.length > 2 * 1024 * 1024) {
                                        if (mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            const SnackBar(
                                              content: Text('Choose a photo under 2 MB.'),
                                            ),
                                          );
                                        }
                                        return;
                                      }
                                      if (!mounted) return;
                                      setState(() {
                                        pickedImage = file;
                                        pickedImageBytes = bytes;
                                        removeImage = false;
                                      });
                                    } catch (e) {
                                      if (mounted) {
                                        setState(() => error = userFacingError(e));
                                      }
                                    }
                                  },
                            icon: const Icon(Icons.photo_library_outlined),
                            label: Text(
                              pickedImageBytes == null
                                  ? (widget.product?['has_image'] == true
                                      ? 'Change photo'
                                      : 'Add photo')
                                  : 'Change photo',
                            ),
                          ),
                          if ((widget.product?['has_image'] == true || pickedImageBytes != null) &&
                              !removeImage)
                            OutlinedButton.icon(
                              onPressed: busy || calculating
                                  ? null
                                  : () => setState(() {
                                        pickedImage = null;
                                        pickedImageBytes = null;
                                        removeImage = true;
                                      }),
                              icon: const Icon(Icons.delete_outline),
                              label: const Text('Remove'),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: supplierCost,
                  keyboardType:
                      const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Supplier cost',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: markup,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Markup %',
                    helperText: 'Example: 30 means 30% above true cost',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: shippingMode,
                  decoration: const InputDecoration(labelText: 'Inbound shipping mode'),
                  items: const [
                    DropdownMenuItem(value: 'sea', child: Text('Sea')),
                    DropdownMenuItem(value: 'air', child: Text('Air')),
                  ],
                  onChanged: calculating ? null : (v) {
                    if (v != null) setState(() => shippingMode = v);
                  },
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: calculating ? null : calculateTrueCost,
                  icon: calculating
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.calculate_rounded),
                  label: Text(calculating ? 'Calculating…' : 'Calculate true cost'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: landedCost,
                  readOnly: true,
                  decoration: const InputDecoration(
                    labelText: 'True landed cost / unit',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: shippingCost,
                  readOnly: true,
                  decoration: const InputDecoration(
                    labelText: 'Inbound shipping / unit',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: sellingPrice,
                  readOnly: true,
                  decoration: const InputDecoration(
                    labelText: 'Suggested selling price / unit',
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: l,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Length cm',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: w,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Width cm',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: h,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Height cm',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: weight,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Actual weight kg',
                  ),
                ),
                if (costResult != null) ...[
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Financial breakdown', style: TextStyle(fontWeight: FontWeight.w900)),
                          const SizedBox(height: 10),
                          _financeRow('Product / supplier cost', costResult!['supplier_cost']),
                          _financeRow('Volume shipping', costResult!['volume_shipping_cost']),
                          _financeRow('Weight + packaging', costResult!['weight_shipping_cost']),
                          const Divider(),
                          _financeRow('True landed cost', costResult!['landed_cost'], bold: true),
                          _financeRow('Break-even price', costResult!['break_even_price'], bold: true),
                          _financeRow('Markup', '${costResult!['markup_percent'] ?? 0}%'),
                          _financeRow('Selling price', costResult!['selling_price'], bold: true),
                          _financeRow('Gross profit / unit', costResult!['gross_profit'], bold: true),
                          _financeRow('Gross margin', '${(costResult!['gross_margin_percent'] ?? 0).toStringAsFixed(2)}%', bold: true),
                          _financeRow('Shipping mode', '${costResult!['mode']}'.toUpperCase()),
                          _financeRow('Volume rate', costResult!['volume_rate']),
                          _financeRow('Packing rate / kg', costResult!['packing_rate_per_kg']),
                        ],
                      ),
                    ),
                  ),
                ],
                if (widget.product == null) const SizedBox(height: 14),
                if (widget.product == null)
                  TextField(
                    controller: stock,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Opening stock',
                    ),
                  ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      error!,
                      style: TextStyle(
                        color:
                            Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed:
                busy ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: busy ? null : save,
            child: Text(busy ? 'Saving...' : 'Save'),
          ),
        ],
      );
}

class SalesPage extends StatefulWidget {
  const SalesPage({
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
  State<SalesPage> createState() => _SalesPageState();
}

class _SalesPageState extends State<SalesPage> {
  final search = TextEditingController();
  String q = '';
  String status = 'All';
  String payment = 'All';
  String saleKind = 'All'; // All, Preorder, Stocked
  DateTimeRange? range;

  // Cache the server snapshot so search/filter edits never trigger repeated
  // requests. On mobile the snapshot is also written into SQLite, repairing
  // a stale or empty local sales table without discarding offline-only sales.
  List<Map<String, dynamic>>? _serverRowsCache;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) {
      // Opening this tab is also a good moment to pull anything that
      // happened server-side since the last sync (a deletion via "clear
      // test data", a status change from another device, etc.) — rather
      // than waiting for a connectivity-change event or a manual pull-to-
      // refresh that the person may not think to do.
      widget.repo.syncOnce().then((_) {
        if (mounted) setState(() {});
      }).catchError((_) {});
    }
  }

  bool get _filtered =>
      saleKind != 'All' ||
      status != 'All' ||
      payment != 'All' ||
      range != null ||
      q.isNotEmpty;

  String _d(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1),
      initialDateRange: range,
    );
    if (picked != null) setState(() => range = picked);
  }

  @override
  void didUpdateWidget(covariant SalesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshKey != widget.refreshKey) {
      _serverRowsCache = null;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Sales'),
          actions: [
            IconButton(
              tooltip: 'New stock sale (OMBSTK-)',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => NewSalePage(
                    stocked: true,
                  ),
                ),
              ).then((_) => setState(() {})),
              icon: const Icon(Icons.inventory_2_outlined),
            ),
            IconButton(
              tooltip: 'New preorder sale',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => NewSalePage(
                  ),
                ),
              ).then((_) => setState(() {})),
              icon: const Icon(Icons.add_shopping_cart),
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 7),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(18, 17, 18, 18),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF163E2C).withValues(alpha: .055),
                        blurRadius: 20,
                        offset: const Offset(0, 7),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('TRADE PERFORMANCE',
                              style: TextStyle(color: Theme.of(context).colorScheme.primary,
                                fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
                            const SizedBox(height: 7),
                            Text('Orders & sales',
                              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w900, letterSpacing: -.7)),
                            const SizedBox(height: 4),
                            Text('Find orders, review payments and track fulfilment.',
                              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant,
                                fontSize: 11)),
                          ],
                        ),
                      ),
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          color: brandOrange.withValues(alpha: .10),
                          borderRadius: BorderRadius.circular(17),
                        ),
                        child: const Icon(Icons.query_stats_rounded, color: brandOrange, size: 26),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 13),
                Row(children: [
                  Expanded(child: TextField(
                    controller: search,
                    onChanged: (v) => setState(() => q = v.trim()),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: 'Order, customer, phone or state',
                      filled: true,
                      fillColor: Theme.of(context).colorScheme.surfaceContainerLowest,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(15),
                        borderSide: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15),
                        borderSide: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
                    ),
                  )),
                  const SizedBox(width: 9),
                  Container(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerLowest,
                      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                      borderRadius: BorderRadius.circular(14)),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        borderRadius: BorderRadius.circular(14),
                        value: status,
                        items: const ['All','New','Packed','Shipped','Delivered','Cancelled']
                          .map((x) => DropdownMenuItem(value: x, child: Text(x))).toList(),
                        onChanged: (v) => setState(() => status = v ?? 'All'),
                      ),
                    ),
                  ),
                ]),
                const SizedBox(height: 9),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    _SalesFilterDropdown<String>(
                      label: 'Type', value: saleKind,
                      values: const ['All','Preorder','Stocked'],
                      onChanged: (v) => setState(() => saleKind = v)),
                    const SizedBox(width: 8),
                    _SalesFilterDropdown<String>(
                      label: 'Payment', value: payment,
                      values: const ['All','Paid','Pending','Refunded'],
                      onChanged: (v) => setState(() => payment = v)),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                      onPressed: _pickRange,
                      icon: const Icon(Icons.calendar_month_rounded, size: 17),
                      label: Text(range == null ? 'Any date' :
                        '${_d(range!.start)} – ${_d(range!.end)}'),
                    ),
                    if (_filtered) ...[
                      const SizedBox(width: 5),
                      TextButton.icon(
                        onPressed: () => setState(() {
                          search.clear(); q = ''; status = 'All';
                          payment = 'All'; saleKind = 'All'; range = null;
                        }),
                        icon: const Icon(Icons.close_rounded, size: 16),
                        label: const Text('Clear'),
                      ),
                    ],
                  ]),
                ),
              ]),
            ),
            Expanded(
              child:
                  FutureBuilder<List<Map<String, dynamic>>>(
                future: _load(),
                builder: (_, s) {
                  if (!s.hasData) {
                    return const Center(
                      child: BrandLoader(),
                    );
                  }

                  final rows = s.data!;

                  if (rows.isEmpty) {
                    return const Center(
                      child: Text('No sales found.'),
                    );
                  }

                  return RefreshIndicator(
                    onRefresh: () async {
                      // Force the next _load() to hit the network again on
                      // web (see _webRowsCache) instead of reusing the
                      // cached fetch — that's the whole point of a manual
                      // refresh.
                      _serverRowsCache = null;

                      await widget.repo
                          .syncOnce()
                          .catchError(
                            (_) => SyncResult(
                              completed: 0,
                              downloaded: 0,
                              cursor: 0,
                            ),
                          );

                      if (mounted) setState(() {});
                    },
                    child: ListView.separated(
                      itemCount: rows.length,
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final x = rows[i];

                        final localOnly = x['local_only'] == 1;
                        final paymentLabel = '${x['payment_status'] ?? 'Pending'}';
                        final statusLabel = '${x['order_status'] ?? 'New'}';
                        final paid = paymentLabel.toLowerCase() == 'paid';
                        return Card(
                          margin: const EdgeInsets.fromLTRB(14, 5, 14, 7),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => SaleDetailPage(
                                  api: widget.api,
                                  local: widget.local,
                                  repo: widget.repo,
                                  saleId: x['id'] as int,
                                ),
                              ),
                            ).then((_) => setState(() {})),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Row(
                                children: [
                                  Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      color: Theme.of(context).colorScheme.primaryContainer,
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Icon(
                                      localOnly ? Icons.cloud_upload_outlined : Icons.receipt_long_rounded,
                                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${x['order_id'] ?? 'Offline sale'}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          '${x['customer_name'] ?? 'Customer'}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                                            fontSize: 12,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Wrap(spacing: 6, runSpacing: 5, children: [
                                          _SaleStatusPill(label: statusLabel),
                                          _SaleStatusPill(label: paymentLabel, positive: paid),
                                          if (localOnly) const _SaleStatusPill(label: 'Waiting to sync'),
                                        ]),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text('₦${_money(x['total_amount'])}',
                                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
                                      const SizedBox(height: 5),
                                      Icon(Icons.chevron_right_rounded,
                                        color: Theme.of(context).colorScheme.onSurfaceVariant, size: 19),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      );

  Future<List<Map<String, dynamic>>> _load() async {
    List<Map<String, dynamic>> rows;

    {
      // Fetch the live server history on every platform. Cache the response
      // for this page lifetime so filtering does not trigger another request.
      if (_serverRowsCache == null) {
        try {
          final remote = await widget.api.sales();
          final fetched = remote
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList();
          fetched.sort(
            (a, b) => (b['id'] as int? ?? 0).compareTo(a['id'] as int? ?? 0),
          );
          _serverRowsCache = fetched;

          // The server is authoritative for completed sales. Hydrate every
          // returned sale into SQLite so the detail screen and offline
          // history work even if the previous sync cursor/local cache was
          // stale or the app's local database had been recreated.
          if (!kIsWeb) {
            for (final sale in fetched) {
              await widget.local.upsertSaleFromResponse(sale);
            }
          }
        } catch (_) {
          // If the network is unavailable, the local history remains usable.
        }
      }

      if (_serverRowsCache != null) {
        rows = List<Map<String, dynamic>>.from(_serverRowsCache!);
        if (!kIsWeb) {
          // Keep unsynced offline sales visible, but prefer the complete
          // server history for every sale that has reached the backend.
          final db = await widget.local.db;
          final offline = await db.query(
            'sales',
            where: 'local_only = 1',
            orderBy: 'id DESC',
          );
          rows.addAll(offline);
        }
        rows.sort((a, b) {
          final ai = int.tryParse('${a['id']}') ?? 0;
          final bi = int.tryParse('${b['id']}') ?? 0;
          return bi.compareTo(ai);
        });
      } else {
        final db = await widget.local.db;
        rows = await db.query('sales', orderBy: 'id DESC');
      }
    }

    if (status != 'All') {
      rows = rows
          .where(
            (x) => x['order_status'] == status,
          )
          .toList();
    }

    if (payment != 'All') {
      rows = rows
          .where((x) => x['payment_status'] == payment)
          .toList();
    }

    if (saleKind != 'All') {
      final wantStocked = saleKind == 'Stocked';
      rows = rows
          .where((x) => isStockSale(x) == wantStocked)
          .toList();
    }

    if (range != null) {
      final start = DateTime(
        range!.start.year,
        range!.start.month,
        range!.start.day,
      );
      final end = DateTime(
        range!.end.year,
        range!.end.month,
        range!.end.day,
        23,
        59,
        59,
      );
      rows = rows.where((x) {
        final d = DateTime.tryParse('${x['sale_date'] ?? ''}');
        // A sale saved offline has no sale_date until it syncs — keep it
        // visible rather than silently hiding a sale you just made.
        if (d == null) return true;
        return !d.isBefore(start) && !d.isAfter(end);
      }).toList();
    }

    if (q.isNotEmpty) {
      final l = q.toLowerCase();

      rows = rows
          .where(
            (x) =>
                '${x['order_id'] ?? ''}'
                    .toLowerCase()
                    .contains(l) ||
                '${x['customer_name'] ?? ''}'
                    .toLowerCase()
                    .contains(l) ||
                '${x['customer_phone'] ?? ''}'
                    .toLowerCase()
                    .contains(l) ||
                '${x['customer_state'] ?? ''}'
                    .toLowerCase()
                    .contains(l),
          )
          .toList();
    }

    return rows;
  }
}

class SaleDetailPage extends StatefulWidget {
  const SaleDetailPage({
    super.key,
    required this.api,
    required this.local,
    required this.repo,
    required this.saleId,
  });

  final ApiClient api;
  final LocalDatabase local;
  final SyncRepository repo;
  final int saleId;

  @override
  State<SaleDetailPage> createState() => _SaleDetailPageState();
}

class _SaleDetailPageState extends State<SaleDetailPage> {
  Map<String, dynamic>? sale;
  List<Map<String, dynamic>> items = [];
  List<Map<String, dynamic>> paymentRows = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final db = await widget.local.db;
      var rows = await db.query(
        'sales',
        where: 'id=?',
        whereArgs: [widget.saleId],
        limit: 1,
      );
      if (rows.isEmpty) {
        // A sale may be present in the live server history before the local
        // cache has been hydrated (for example after an app reinstall).
        try {
          final remote = await widget.api.saleDetail(widget.saleId);
          if (remote['id'] != null) {
            await widget.local.upsertSaleFromResponse(
              Map<String, dynamic>.from(remote),
            );
            rows = await db.query(
              'sales',
              where: 'id=?',
              whereArgs: [widget.saleId],
              limit: 1,
            );
          }
        } catch (_) {
          // Continue to the normal unavailable state when offline.
        }
      }
      if (rows.isEmpty) {
        if (mounted) setState(() => loading = false);
        return;
      }

      var its = await db.query(
        'sale_items',
        where: 'sale_id=?',
        whereArgs: [widget.saleId],
      );

      // Older web/local databases can contain the sale header without its
      // line items. If that happens, hydrate this sale from the server once
      // and cache the complete response locally. This keeps the detail page
      // useful without forcing a full database reset.
      if (its.isEmpty) {
        try {
          final remote = await widget.api.saleDetail(widget.saleId);
          if (remote['id'] != null) {
            await widget.local.upsertSaleFromResponse(
              Map<String, dynamic>.from(remote),
            );
            its = await db.query(
              'sale_items',
              where: 'sale_id=?',
              whereArgs: [widget.saleId],
            );
          }
        } catch (_) {
          // Stay local-first when offline. The empty state below is only
          // shown if the cached sale genuinely has no recoverable items.
        }
      }

      var remotePayments = <Map<String, dynamic>>[];
      try {
        final paymentData = await widget.api.salePayments(widget.saleId);
        remotePayments = (paymentData['payments'] as List? ?? const [])
            .whereType<Map>()
            .map((p) => Map<String, dynamic>.from(p))
            .toList();
      } catch (_) {
        // Payment references remain available when the device reconnects.
      }

      if (mounted) {
        setState(() {
          sale = rows.first;
          items = its;
          paymentRows = remotePayments;
          loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> shareInvoice() => showInvoiceDialog(
        context,
        widget.api,
        widget.saleId,
        label: '${sale?['order_id'] ?? widget.saleId}',
      );

  Future<void> printInvoice() => showInvoiceDialog(
        context,
        widget.api,
        widget.saleId,
        label: '${sale?['order_id'] ?? widget.saleId}',
      );

  Future<void> status(String value) async {
    try {
      await widget.repo.queueSaleStatus(widget.saleId, value);
      await widget.repo.syncOnce();
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Status updated: $value')),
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

  Future<void> _voidPayment(Map<String, dynamic> payment) async {
    if (!AppSession.isAdmin) return;
    final paymentId = int.tryParse('${payment['id'] ?? ''}');
    if (paymentId == null) return;
    final reasonController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Correct a payment record?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This preserves the original record for audit but excludes it from the amount paid. Only use this when the payment was recorded in error and the bank transaction was not actually received.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Reason for correction',
                hintText: 'Explain why this payment is a duplicate or incorrect record',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              dialogContext,
              reasonController.text.trim().length >= 10,
            ),
            child: const Text('Void record'),
          ),
        ],
      ),
    );
    final reason = reasonController.text.trim();
    reasonController.dispose();
    if (confirmed != true || reason.length < 10) {
      if (confirmed == true && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter a reason of at least 10 characters.')),
        );
      }
      return;
    }
    try {
      await widget.api.voidSalePayment(widget.saleId, paymentId, reason: reason);
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Payment record corrected. The original remains in the audit history.')),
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

  Future<void> payment(String value) async {
    try {
      if (kIsWeb) {
        await widget.api.updateSaleStatus(
          widget.saleId,
          {'payment_status': value},
        );
      } else {
        await widget.repo.queuePaymentStatus(widget.saleId, value);
        await widget.repo.syncOnce();
      }
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Payment marked: $value')),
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

  Color _statusColor(BuildContext context, String value) {
    final lower = value.toLowerCase();
    if (lower == 'paid' || lower == 'delivered') return Colors.green;
    if (lower == 'cancelled' || lower == 'refunded') return Colors.red;
    if (lower == 'shipped' || lower == 'packed') return Colors.orange;
    return Theme.of(context).colorScheme.primary;
  }

  Future<void> _copySaleValue(String label, String value) async {
    final text = value.trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$label copied'),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  String _allSaleDetails(Map<String, dynamic> s) {
    final values = <String, String>{
      'Order ID': '${s['order_id'] ?? widget.saleId}',
      'Date': '${s['sale_date'] ?? ''}',
      'Customer': '${s['customer_name'] ?? ''}',
      'Phone': '${s['customer_phone'] ?? ''}',
      'Address': [
        '${s['customer_address'] ?? ''}',
        '${s['customer_city'] ?? ''}',
        '${s['customer_state'] ?? ''}',
      ].where((v) => v.trim().isNotEmpty).join(', '),
      'Order status': '${s['order_status'] ?? ''}',
      'Payment status': '${s['payment_status'] ?? ''}',
      'Order total': '₦${_money(s['total_amount'] ?? s['subtotal_amount'])}',
      'Estimated shipping': s['estimated_shipping_cost'] == null
          ? ''
          : '₦${_money(s['estimated_shipping_cost'])}',
      'Tracking number': '${s['tracking_number'] ?? ''}',
      'Notes': '${s['notes'] ?? ''}',
    };
    for (var index = 0; index < paymentRows.length; index++) {
      final payment = paymentRows[index];
      final prefix = 'Payment ${index + 1}';
      values['$prefix amount'] = '₦${_money(payment['amount'])}';
      values['$prefix transaction reference'] = '${payment['transaction_reference'] ?? ''}';
      values['$prefix session ID'] = '${payment['session_id'] ?? ''}';
      values['$prefix verified at'] = '${payment['verified_at'] ?? ''}';
      if (payment['voided_at'] != null) {
        values['$prefix correction'] = 'VOIDED: ${payment['void_reason'] ?? ''}';
      }
    }
    return values.entries
        .where((e) => e.value.trim().isNotEmpty)
        .map((e) => '${e.key}: ${e.value}')
        .join('\n');
  }

  Widget _copyButton(String label, String value) {
    if (value.trim().isEmpty) return const SizedBox.shrink();
    return IconButton(
      tooltip: 'Copy $label',
      visualDensity: VisualDensity.compact,
      iconSize: 18,
      onPressed: () => _copySaleValue(label, value),
      icon: const Icon(Icons.copy_rounded),
    );
  }

  Widget _pill(BuildContext context, String value, {IconData? icon}) {
    final color = _statusColor(context, value);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: color.withValues(alpha: .22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 5),
          ],
          Text(
            value,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title, {String? action}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
            ),
          ),
          if (action != null)
            Text(
              action,
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }

  Widget _customerCard(BuildContext context, Map<String, dynamic> s) {
    final name = '${s['customer_name'] ?? 'Customer'}';
    final phone = '${s['customer_phone'] ?? ''}'.trim();
    final address = '${s['customer_address'] ?? ''}'.trim();
    final state = '${s['customer_state'] ?? ''}'.trim();
    final city = '${s['customer_city'] ?? ''}'.trim();

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 24,
                  child: Text(
                    name.isEmpty ? '?' : name.substring(0, 1).toUpperCase(),
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                      ),
                      if (phone.isNotEmpty)
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                phone,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                            _copyButton('phone number', phone),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (address.isNotEmpty || city.isNotEmpty || state.isNotEmpty) ...[
              const Divider(height: 24),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.location_on_outlined, size: 19),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      [address, city, state]
                          .where((x) => x.isNotEmpty)
                          .join(', '),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                  _copyButton(
                    'delivery address',
                    [address, city, state].where((x) => x.isNotEmpty).join(', '),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                _pill(
                  context,
                  '${s['order_status'] ?? 'New'}',
                  icon: Icons.local_shipping_outlined,
                ),
                _pill(
                  context,
                  '${s['payment_status'] ?? 'Pending'}',
                  icon: Icons.payments_outlined,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _itemCard(BuildContext context, Map<String, dynamic> item) {
    final qty = int.tryParse('${item['qty'] ?? 0}') ?? 0;
    final price = double.tryParse('${item['unit_price'] ?? 0}') ?? 0;
    final total = qty * price;
    final variant = '${item['variant_note'] ?? ''}'.trim();

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: .45),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
              color: Theme.of(context).colorScheme.primary.withValues(alpha: .09),
            ),
            child: Icon(
              Icons.inventory_2_outlined,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${item['product_name'] ?? 'Product #${item['product_id']}'}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Text(
                  'Qty $qty × ₦${_money(price)}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (variant.isNotEmpty)
                  Text(
                    variant,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontStyle: FontStyle.italic,
                        ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '₦${_money(total)}',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }

  Widget _paymentHistoryCard(BuildContext context) {
    if (paymentRows.isEmpty) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionTitle(context, 'Payment history', action: '${paymentRows.length} record${paymentRows.length == 1 ? '' : 's'}'),
            for (var index = 0; index < paymentRows.length; index++) ...[
              if (index > 0) const Divider(height: 18),
              Builder(builder: (context) {
                final payment = paymentRows[index];
                final reference = '${payment['transaction_reference'] ?? ''}';
                final session = '${payment['session_id'] ?? ''}';
                final voided = payment['voided_at'] != null;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '₦${_money(payment['amount'])}',
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              color: voided ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ),
                        if (voided)
                          const Chip(
                            label: Text('VOIDED'),
                            visualDensity: VisualDensity.compact,
                          )
                        else
                          const Chip(
                            label: Text('VERIFIED'),
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                    if (reference.isNotEmpty)
                      Row(
                        children: [
                          Expanded(child: Text('Reference: $reference', softWrap: true)),
                          _copyButton('transaction reference', reference),
                        ],
                      ),
                    if (session.isNotEmpty)
                      Row(
                        children: [
                          Expanded(child: Text('Session ID: $session', softWrap: true)),
                          _copyButton('session ID', session),
                        ],
                      ),
                    if (payment['verified_at'] != null)
                      Text('Verified: ${payment['verified_at']}', style: Theme.of(context).textTheme.bodySmall),
                    if (voided && '${payment['void_reason'] ?? ''}'.isNotEmpty)
                      Text('Correction: ${payment['void_reason']}', style: Theme.of(context).textTheme.bodySmall),
                    if (AppSession.isAdmin && !voided)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () => _voidPayment(payment),
                          icon: const Icon(Icons.undo_rounded, size: 16),
                          label: const Text('Correct record'),
                          style: TextButton.styleFrom(
                            foregroundColor: Theme.of(context).colorScheme.error,
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                      ),
                  ],
                );
              }),
            ],
          ],
        ),
      ),
    );
  }

  Widget _totalCard(BuildContext context, Map<String, dynamic> s) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Order total',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Text(
                  '₦${_money(s['total_amount'])}',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                ),
              ],
            ),
            if (s['estimated_shipping_cost'] != null) ...[
              const SizedBox(height: 7),
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  'Est. shipping: ₦${_money(s['estimated_shipping_cost'])}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _actionSection(BuildContext context, Map<String, dynamic> s) {
    final currentOrder = '${s['order_status'] ?? 'New'}';
    final currentPayment = '${s['payment_status'] ?? 'Pending'}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, 'Order actions'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final x in const ['Packed', 'Shipped', 'Delivered', 'Cancelled'])
              OutlinedButton(
                onPressed: currentOrder == 'Cancelled' || currentOrder == x
                    ? null
                    : () => status(x),
                child: Text(x),
              ),
          ],
        ),
        const SizedBox(height: 14),
        _sectionTitle(context, 'Payment'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final x in const ['Paid', 'Pending', 'Refunded'])
              OutlinedButton.icon(
                onPressed: currentPayment == x ? null : () => payment(x),
                icon: Icon(
                  x == 'Paid'
                      ? Icons.check_circle_outline
                      : x == 'Refunded'
                          ? Icons.undo_outlined
                          : Icons.schedule_outlined,
                  size: 17,
                ),
                label: Text(x),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Scaffold(
        body: Center(child: BrandLoader()),
      );
    }

    if (sale == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Sale')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.receipt_long_outlined, size: 48),
              const SizedBox(height: 12),
              const Text('Sale not found on this device.'),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: load,
                child: const Text('Try Again'),
              ),
            ],
          ),
        ),
      );
    }

    final s = sale!;
    final orderId = '${s['order_id'] ?? 'Sale #${widget.saleId}'}';
    final saleDate = '${s['sale_date'] ?? ''}'.split('T').first;

    return Scaffold(
      appBar: AppBar(
        title: Text(orderId),
        actions: [
          IconButton(
            tooltip: 'Print receipt',
            onPressed: printInvoice,
            icon: const Icon(Icons.print_rounded),
          ),
          IconButton(
            tooltip: 'Share receipt',
            onPressed: shareInvoice,
            icon: const Icon(Icons.share_rounded),
          ),
          PopupMenuButton<String>(
            tooltip: 'More sale actions',
            onSelected: (action) {
              if (action == 'copy_details') {
                _copySaleValue('sale details', _allSaleDetails(s));
              } else if (action == 'copy_order') {
                _copySaleValue('order ID', orderId);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'copy_details',
                child: ListTile(
                  dense: true,
                  leading: Icon(Icons.copy_all_rounded),
                  title: Text('Copy all sale details'),
                ),
              ),
              PopupMenuItem(
                value: 'copy_order',
                child: ListTile(
                  dense: true,
                  leading: Icon(Icons.copy_rounded),
                  title: Text('Copy order ID'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 28),
          children: [
            Card(
              clipBehavior: Clip.antiAlias,
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF062F24), Color(0xFF087653), Color(0xFF0B5941)],
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(19, 19, 17, 19),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'ORDER SUMMARY  /  OMA',
                            style: TextStyle(
                              color: Color(0xFFBCE8D5),
                              fontSize: 9,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.25,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            orderId,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 23,
                              height: 1.1,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -.65,
                            ),
                          ),
                          if (saleDate.isNotEmpty) ...[
                            const SizedBox(height: 5),
                            Text(
                              saleDate,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFC4300).withValues(alpha: .18),
                        borderRadius: BorderRadius.circular(17),
                        border: Border.all(color: const Color(0xFFFC4300).withValues(alpha: .3)),
                      ),
                      child: const Icon(
                        Icons.receipt_long_rounded,
                        size: 27,
                        color: Color(0xFFFFA17B),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            _customerCard(context, s),
            const SizedBox(height: 12),
            JourneyCard(
              api: widget.api,
              saleId: widget.saleId,
            ),
            const SizedBox(height: 16),
            _sectionTitle(context, 'Items', action: '${items.length} line${items.length == 1 ? '' : 's'}'),
            if (items.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(
                    'No items found for this sale.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              )
            else
              ...items.map((item) => _itemCard(context, item)),
            const SizedBox(height: 8),
            _totalCard(context, s),
            if (paymentRows.isNotEmpty) ...[
              const SizedBox(height: 12),
              _paymentHistoryCard(context),
            ],
            if ('${s['notes'] ?? ''}'.trim().isNotEmpty) ...[
              const SizedBox(height: 16),
              _sectionTitle(context, 'Order note'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(15),
                  child: Text('${s['notes']}'),
                ),
              ),
            ],
            const SizedBox(height: 18),
            _actionSection(context, s),
          ],
        ),
      ),
    );
  }
}

class _SaleStatusPill extends StatelessWidget {
  const _SaleStatusPill({required this.label, this.positive = false});
  final String label;
  final bool positive;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = positive ? const Color(0xFF16865D) : scheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(label, style: TextStyle(
        color: color, fontSize: 10, fontWeight: FontWeight.w800)),
    );
  }
}


class _StockSummaryCard extends StatelessWidget {
  const _StockSummaryCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: color, size: 19),
        const SizedBox(height: 10),
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
        const SizedBox(height: 2),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 10,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w600)),
      ]),
    );
}


class _SalesFilterDropdown<T> extends StatelessWidget {
  const _SalesFilterDropdown({
    required this.label,
    required this.value,
    required this.values,
    required this.onChanged,
  });
  final String label;
  final T value;
  final List<T> values;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(12)),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          borderRadius: BorderRadius.circular(12),
          items: values.map((v) => DropdownMenuItem<T>(
            value: v, child: Text('${v.toString()}'))).toList(),
          onChanged: (v) { if (v != null) onChanged(v); },
        ),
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

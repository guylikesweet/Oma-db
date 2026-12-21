import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';

import '../../core/push_notifications.dart';
import '../../core/biometric_guard.dart';
import '../../core/network_errors.dart';
import '../../core/brand_theme.dart';
import '../../data/api_client.dart';
import '../../data/app_session.dart';
import '../../data/local_database.dart';
import '../../data/sync_repository.dart';
import '../chat/global_chat_launcher.dart';
import '../auth/login_page.dart';
import '../home/dashboard_page.dart';
import '../inventory/products_tab.dart';
import '../inventory/stock_tab.dart';
import '../more/more_page.dart';
import '../sales/sales_tab.dart';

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
              GlobalChatLauncher(api: widget.api, repo: repo),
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

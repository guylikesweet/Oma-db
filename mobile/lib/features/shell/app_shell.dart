import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../core/push_notifications.dart';
import '../../brand_loader.dart';
import '../../core/biometric_guard.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/app_session.dart';
import '../../data/local_database.dart';
import '../../data/sync_repository.dart';
import '../chat/global_chat_launcher.dart';
import '../auth/login_page.dart';
import '../home/dashboard_page.dart';
import '../finance/finance_hub_page.dart';
import '../shipping/fulfilment_centre_page.dart';
import '../tools/tools_hub_page.dart';
import '../inventory/products_tab.dart';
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
  final ValueNotifier<bool> _chatFabCollapsed = ValueNotifier<bool>(false);

  late final repo = SyncRepository(
    widget.api,
    local,
  );

  StreamSubscription<List<ConnectivityResult>>? connectivity;

  // Phase 2 uses one consistent seven-area workspace on mobile and web.
  int tab = 0;
  bool syncing = false;
  bool _accountScopeReady = false;
  bool _accountScopeBlocked = false;
  String syncText = 'Ready';
  int refreshKey = 0;
  Timer? inactivityTimer;
  DateTime _lastActivity = DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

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
    AppSession.refresh(widget.api).then((_) {
      if (mounted) setState(() {});
    });
    _prepareAccountScope();

    connectivity = Connectivity()
        .onConnectivityChanged
        .listen((results) {
          if (results.any((result) => result != ConnectivityResult.none)) {
            sync(silent: true);
          }
        });

    sync(silent: true);
  }

  Future<void> _prepareAccountScope() async {
    // Always obtain the account identity from the current bearer token. A
    // cached AppSession id is not sufficient evidence for assigning queue
    // ownership after an account change.
    int? accountId;
    try {
      final identity = await widget.api.me();
      accountId = int.tryParse('${identity['id'] ?? ''}');
      if (accountId == null || accountId <= 0) {
        throw StateError('The authenticated staff account could not be identified.');
      }
      AppSession.userId = accountId;
      AppSession.username = '${identity['username'] ?? ''}';
      AppSession.role = '${identity['role'] ?? 'staff'}';
      AppSession.isPrimaryAdmin = identity['is_primary_admin'] == true;
    } catch (_) {
      // Preserve same-account offline access, but never switch or adopt queue
      // ownership without a fresh server-verified identity.
      final cachedAccountId = AppSession.userId ??
          int.tryParse(await local.getMeta('sync_account_id') ?? '');
      final storedAccountId =
          int.tryParse(await local.getMeta('sync_account_id') ?? '');
      if (mounted) {
        setState(() {
          _accountScopeReady = true;
          _accountScopeBlocked = cachedAccountId != null &&
              storedAccountId != cachedAccountId;
        });
      }
      return;
    }

    // Recover only operations the server's idempotency ledger proves were
    // committed by this exact account. Any remaining unowned work stays
    // protected by ensureAccountScope.
    try {
      await repo.recoverServerConfirmedUnownedOperations(accountId);
    } catch (_) {
      // A temporary API failure must never cause local queue reassignment.
    }

    final ready = await local.ensureAccountScope(accountId);
    if (ready) {
      await AppSession.persistCachedIdentity();
    }
    if (mounted) {
      setState(() {
        _accountScopeReady = true;
        _accountScopeBlocked = !ready;
      });
    }
  }

  Future<void> _validateServerSession() async {
    try {
      await widget.api.me();
    } on ApiException catch (e) {
      if (e.statusCode != 401 || !mounted) return;
      await widget.api.clearToken();
      AppSession.reset();
      await AppSession.clearCachedIdentity();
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

  bool _onWorkspaceScroll(ScrollNotification notification) {
    if (notification is UserScrollNotification &&
        notification.metrics.axis == Axis.vertical) {
      if (notification.direction == ScrollDirection.reverse) {
        _chatFabCollapsed.value = true;
      } else if (notification.direction == ScrollDirection.forward) {
        _chatFabCollapsed.value = false;
      }
    }
    return false;
  }

  Future<void> _checkInactivity() async {
    if (DateTime.now().difference(_lastActivity) < const Duration(hours: 6)) {
      return;
    }

    await widget.api.clearToken();
    AppSession.reset();
    await AppSession.clearCachedIdentity();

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
    await AppSession.clearCachedIdentity();

    if (!mounted) return;

    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => LoginPage(api: widget.api),
      ),
      (_) => false,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // A device may regain connectivity while OmaSales is suspended; always
      // reconcile the durable queue when the user returns to the app.
      sync(silent: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    connectivity?.cancel();
    inactivityTimer?.cancel();
    _chatFabCollapsed.dispose();
    if (BiometricGuard.passwordVerifier != null) {
      BiometricGuard.passwordVerifier = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_accountScopeReady) {
      return const Scaffold(body: Center(child: BrandLoader(label: 'Securing offline workspace')));
    }
    if (_accountScopeBlocked) {
      return Scaffold(
        appBar: AppBar(title: const Text('Offline data protection')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_clock_rounded, size: 48),
                const SizedBox(height: 14),
                const Text(
                  'This device has unsynced work that cannot be safely attributed to the signed-in staff account.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Sign in with the original account to sync it. If ownership is unknown, contact the administrator for recovery. Do not clear app data while this warning is present.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: logout,
                  icon: const Icon(Icons.logout_rounded),
                  label: const Text('Return to sign in'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    // One destination per operational area. Existing feature pages remain
    // the source of truth; the shell only consolidates access and navigation.
    final pages = [
      DashboardPage(
        api: widget.api,
        local: local,
        repo: repo,
        syncText: syncText,
        syncing: syncing,
        onSync: sync,
        refreshKey: refreshKey,
      ),
      SalesPage(
        api: widget.api,
        local: local,
        repo: repo,
        refreshKey: refreshKey,
      ),
      FinanceHubPage(api: widget.api, isAdmin: AppSession.isAdmin),
      FulfilmentCentrePage(api: widget.api, repo: repo, isAdmin: AppSession.isAdmin),
      ProductsPage(
        api: widget.api,
        local: local,
        repo: repo,
        refreshKey: refreshKey,
      ),
      ToolsHubPage(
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
                    child: NotificationListener<ScrollNotification>(
                      onNotification: _onWorkspaceScroll,
                      child: content,
                    ),
                  ),
                ),
              ),
              GlobalChatLauncher(
                api: widget.api,
                repo: repo,
                collapsed: _chatFabCollapsed,
                onReveal: () => _chatFabCollapsed.value = false,
              ),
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
                      onTap: () => setState(() => tab = 0),
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Image.asset('assets/images/app_icon.png', width: 38, height: 38),
                      ),
                    ),
                  ),
                  destinations: const [
                    NavigationRailDestination(
                      icon: Icon(Icons.home_outlined),
                      selectedIcon: Icon(Icons.home_rounded),
                      label: Text('Home'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.point_of_sale_outlined),
                      selectedIcon: Icon(Icons.point_of_sale_rounded),
                      label: Text('Sales'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.account_balance_wallet_outlined),
                      selectedIcon: Icon(Icons.account_balance_wallet_rounded),
                      label: Text('Finance'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.local_shipping_outlined),
                      selectedIcon: Icon(Icons.local_shipping_rounded),
                      label: Text('Fulfilment'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.inventory_2_outlined),
                      selectedIcon: Icon(Icons.inventory_2_rounded),
                      label: Text('Products'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.build_outlined),
                      selectedIcon: Icon(Icons.build_rounded),
                      label: Text('Tools'),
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
    const destinations = <(IconData, String)>[
      (Icons.home_rounded, 'Home'),
      (Icons.point_of_sale_rounded, 'Sales'),
      (Icons.account_balance_wallet_rounded, 'Finance'),
      (Icons.local_shipping_rounded, 'Fulfilment'),
      (Icons.inventory_2_rounded, 'Products'),
      (Icons.build_rounded, 'Tools'),
      (Icons.more_horiz_rounded, 'More'),
    ];

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(5, 4, 5, 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest,
          border: Border(top: BorderSide(color: scheme.outlineVariant)),
          boxShadow: [
            BoxShadow(
              color: scheme.primary.withValues(alpha: .06),
              blurRadius: 18,
              offset: const Offset(0, -4),
            ),
          ],
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: List.generate(destinations.length, (index) {
              final selected = selectedIndex == index;
              final (icon, label) = destinations[index];
              return SizedBox(
                width: 68,
                child: Semantics(
                  button: true,
                  selected: selected,
                  label: label,
                  child: InkWell(
                    onTap: () => onSelected(index),
                    borderRadius: BorderRadius.circular(12),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOut,
                      padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 1),
                      decoration: BoxDecoration(
                        color: selected
                            ? scheme.primary.withValues(alpha: .10)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            icon,
                            size: 19,
                            color: selected ? scheme.primary : scheme.onSurfaceVariant,
                          ),
                          const SizedBox(height: 3),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              label,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: selected ? FontWeight.w900 : FontWeight.w600,
                                color: selected ? scheme.primary : scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}

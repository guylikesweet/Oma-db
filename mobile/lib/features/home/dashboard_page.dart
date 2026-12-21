import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../core/brand_theme.dart';
import '../../data/api_client.dart';
import '../../data/app_session.dart';
import '../../data/local_database.dart';
import '../../data/sync_repository.dart';
import '../../journey_widgets.dart';
import '../../new_sale_page.dart';
import '../../widgets/user_identity_badge.dart';
import '../../presentation/providers/app_providers.dart';
import '../../presentation/controllers/dashboard_controller.dart';
import '../reports/reports_home_page.dart';
import '../shipping/batches_page.dart';
import '../shipping/deliveries_page.dart';
import '../shipping/fulfilment_centre_page.dart';
import '../inventory/products_tab.dart';
import '../inventory/stock_tab.dart';
import '../sales/sales_tab.dart';

String _money(dynamic x) {
  final n = double.tryParse('$x') ?? 0;
  return n.toStringAsFixed(2).replaceAllMapped(
    RegExp(r'(?<=\d)(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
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

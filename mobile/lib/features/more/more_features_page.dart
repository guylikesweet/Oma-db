import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../data/api_client.dart';
import '../../data/app_session.dart';
import '../../data/local_database.dart';
import '../../data/sync_repository.dart';
import '../shipping/shipping_cost_calculator_page.dart';
import 'download_resources_page.dart';
import '../../journey_widgets.dart';
import '../../chat_page.dart';
import '../../profile_page.dart';
import '../../profit_allocations_page.dart';
import '../sales/sales_management_page.dart';
import '../inventory/products_page.dart';
import '../catalog/catalog_page.dart';
import '../reports/reports_pages.dart';
import '../admin/admin_pages.dart';
import '../shipping/shipping_pages.dart';
import '../shipping/shipping_rates_page.dart';
import '../shipping/logistics_companies_page.dart';

class WebsiteFeaturesPage extends StatefulWidget {
  const WebsiteFeaturesPage({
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
  State<WebsiteFeaturesPage> createState() => _WebsiteFeaturesPageState();
}

class _WebsiteFeaturesPageState extends State<WebsiteFeaturesPage> {
  String? error;

  @override
  void initState() {
    super.initState();
    // Refresh whenever this menu opens, so a role change takes effect
    // without needing to log out and back in.
    AppSession.refresh(widget.api).then((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> open(Widget page) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => page),
    );
  }

  void _adminOnlySnack() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('That page is restricted to admins.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = AppSession.isAdmin;
    return Scaffold(
      appBar: AppBar(
        title: const Text('More Features'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              child: Chip(
                label: Text(isAdmin ? 'Admin' : 'Staff'),
                avatar: Icon(isAdmin ? Icons.shield : Icons.person, size: 18),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Theme.of(context).colorScheme.primary, Theme.of(context).colorScheme.primary.withValues(alpha: .82)],
              ),
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(color: Theme.of(context).colorScheme.primary.withValues(alpha: .16), blurRadius: 22, offset: const Offset(0, 9)),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: .16), borderRadius: BorderRadius.circular(14)),
                    child: const Icon(Icons.grid_view_rounded, color: Colors.white, size: 22),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: .16), borderRadius: BorderRadius.circular(30)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(isAdmin ? Icons.verified_user_rounded : Icons.badge_rounded, color: Colors.white, size: 14),
                      const SizedBox(width: 6),
                      Text(isAdmin ? 'ADMIN ACCESS' : 'STAFF ACCESS', style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: .8)),
                    ]),
                  ),
                ]),
                const SizedBox(height: 18),
                const Text('Everything in one place', style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w900, letterSpacing: -.55)),
                const SizedBox(height: 6),
                Text('Manage daily trading, fulfilment and your team with the tools available to your role.', style: TextStyle(color: Colors.white.withValues(alpha: .86), fontSize: 12, height: 1.45)),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (error != null)
            Card(
              child: ListTile(
                leading: const Icon(Icons.error_outline),
                title: const Text('Request error'),
                subtitle: Text(error!),
                trailing: IconButton(
                  onPressed: () => setState(() => error = null),
                  icon: const Icon(Icons.close),
                ),
              ),
            ),

          _sectionLabel(Icons.bolt, 'Daily operations',
              'Products, sales and stock management'),
          _tile(
            Icons.receipt_long,
            'Manage sales',
            'View and manage customer orders and sales records',
            () => open(WebSalesPage(api: widget.api, repo: widget.repo)),
          ),
          _tile(
            Icons.inventory_2,
            'Manage products',
            'Product details, prices, stock and product photos',
            () => open(WebProductsPage(api: widget.api, repo: widget.repo)),
          ),
          _tile(
            Icons.auto_awesome_mosaic_outlined,
            'Product Catalog',
            'Build and maintain the independent Oma marketing catalog',
            () => open(CatalogPage(api: widget.api)),
          ),
          _tile(
            Icons.inventory,
            'Stock log',
            'Review inventory movement and stock records',
            () => open(
              ReportPage(
                title: 'Inventory Report',
                type: 'inventory',
                load: widget.api.inventoryReport,
              ),
            ),
          ),

          _sectionLabel(Icons.local_shipping_outlined, 'Shipping & fulfilment',
              'Move orders from preparation through delivery'),
          _tile(
            Icons.hub_outlined,
            'Fulfilment Centre',
            'One view of shipment batches, order progress and last-mile deliveries',
            () => open(FulfilmentCentrePage(
              api: widget.api,
              repo: widget.repo,
              isAdmin: isAdmin,
            )),
          ),
          _tile(
            Icons.inventory_2_outlined,
            'Shipment batches',
            'Create and manage batches; arrival changes require biometric verification',
            () => open(BatchesPage(api: widget.api, repo: widget.repo, isAdmin: isAdmin)),
          ),
          _tile(
            Icons.timeline,
            'Order journey',
            'Update order progress through fulfilment, transit and consolidation',
            () => open(JourneyPage(api: widget.api, local: widget.repo.local)),
          ),
          _tile(
            Icons.delivery_dining,
            'Deliveries',
            'Manage ready orders, delivery status and parcel labels',
            () => open(DeliveriesPage(api: widget.api, repo: widget.repo)),
          ),
          _tile(
            Icons.local_shipping_rounded,
            'Logistics companies',
            'Manage courier providers, tracking links and weight/dimension rate cards',
            () => open(LogisticsCompaniesPage(api: widget.api, isAdmin: isAdmin)),
          ),
          _tile(
            Icons.price_change,
            'Rates',
            'Courier and monthly shipping rates; edits require biometric verification',
            () => open(RatesPage(api: widget.api, isAdmin: isAdmin)),
          ),

          _sectionLabel(Icons.insights, 'Reports & insights',
              'Understand sales, shipping and inventory performance'),
          _tile(
            Icons.bar_chart,
            'Reports',
            'Sales, shipping and inventory reports',
            () => open(ReportsPage(api: widget.api)),
          ),

          if (!kIsWeb) ...[
            _sectionLabel(Icons.calculate_outlined, 'Offline business tools',
                'Calculations that work without signing in or connecting to the server'),
            _tile(
              Icons.scale_outlined,
              'Shipping cost calculator',
              'Calculate RMB exchange rate, supplier cost, air freight, box weight, repacking and courier costs offline',
              () => open(const ShippingCostCalculatorPage()),
            ),
          ],

          _sectionLabel(Icons.download_for_offline_outlined, 'Downloads & resources',
              'Manage offline AI and other optional resources'),
          _tile(
            Icons.cloud_download_outlined,
            'Download resources',
            'Download, pause and resume Annie AI and future offline resources',
            () => open(const DownloadResourcesPage()),
          ),

          _sectionLabel(Icons.groups_outlined, 'Team & account',
              'Communicate with colleagues and manage your sign-in'),
          _tile(
            Icons.forum_outlined,
            'Team chat',
            'Team conversations, @mentions, replies and shared attachments',
            () => open(ChatPage(api: widget.api)),
          ),
          _tile(
            Icons.account_circle_outlined,
            'My account',
            'Change your username or password',
            () => open(ProfilePage(api: widget.api)),
          ),

          _sectionLabel(Icons.admin_panel_settings_outlined, 'Administration',
              'Business configuration and protected administrative tools'),
          _tile(
            Icons.settings,
            'Settings',
            isAdmin
                ? 'Business details, branding and label settings'
                : 'Business and label settings — admins only',
            isAdmin
                ? () => open(SettingsPage(api: widget.api))
                : _adminOnlySnack,
            locked: !isAdmin,
          ),
          _tile(
            Icons.people,
            'Users',
            isAdmin
                ? 'Add or remove team members; biometric verification required'
                : 'User management — admins only',
            isAdmin
                ? () => open(UsersPage(api: widget.api))
                : _adminOnlySnack,
            locked: !isAdmin,
          ),
          if (isAdmin)
            _tile(
              Icons.account_balance_wallet_rounded,
              'Profit allocation',
              'Review fully paid profit and record monthly 50/30/20 disbursements',
              () => open(ProfitAllocationsPage(api: widget.api)),
            ),
          if (isAdmin)
            _tile(
              Icons.history,
              'Audit log',
              'Review who changed what across the system',
              () => open(AuditLogPage(api: widget.api)),
            ),
          _tile(
            Icons.delete_sweep,
            'Clear test data',
            isAdmin
                ? 'Remove test records after confirmation and biometric verification'
                : 'Test-data cleanup — admins only',
            isAdmin
                ? () => open(ClearDataPage(api: widget.api, local: widget.local))
                : _adminOnlySnack,
            locked: !isAdmin,
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(IconData icon, String title, String subtitle) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: scheme.primaryContainer.withValues(alpha: .72),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(icon, size: 19, color: scheme.onPrimaryContainer),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                )),
                const SizedBox(height: 2),
                Text(subtitle, style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                )),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tile(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap, {
    bool locked = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [scheme.primaryContainer, scheme.primaryContainer.withValues(alpha: .58)],
                  ),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(icon, size: 22, color: scheme.onPrimaryContainer),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, letterSpacing: -.15)),
                    const SizedBox(height: 4),
                    Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, height: 1.35, color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(locked ? Icons.lock_outline_rounded : Icons.arrow_forward_ios_rounded,
                size: locked ? 18 : 15, color: scheme.onSurfaceVariant.withValues(alpha: .8)),
            ],
          ),
        ),
      ),
    );
  }
}

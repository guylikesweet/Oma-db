import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'brand_loader.dart';
import 'core/biometric_guard.dart';
import 'data/api_client.dart';
import 'core/network_errors.dart';
import 'data/app_session.dart';
import 'data/local_database.dart';
import 'data/sync_repository.dart';
import 'data/sale_kind.dart';
import 'invoice_actions.dart';
import 'journey_widgets.dart';
import 'chat_page.dart';
import 'new_sale_page.dart';
import 'profile_page.dart';
import 'services/annie_local_ai.dart';
import 'profit_allocations_page.dart';
import 'widgets/feature_hero.dart';
import 'features/sales/sales_management_page.dart';
import 'features/sales/arrival_notice.dart';
import 'features/inventory/products_page.dart';
import 'features/reports/reports_pages.dart';
import 'features/admin/admin_pages.dart';
import 'widgets/password_field.dart';
import 'features/shipping/shipping_pages.dart';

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

class RatesPage extends StatelessWidget {
  const RatesPage({super.key, required this.api, this.isAdmin = false});

  final ApiClient api;
  final bool isAdmin;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Shipping rates'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Courier'),
              Tab(text: 'Monthly'),
            ],
          ),
        ),
        body: Column(
          children: [
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              padding: const EdgeInsets.fromLTRB(19, 18, 18, 18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF062F24), Color(0xFF087653), Color(0xFF104D3B)],
                ),
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF07583F).withValues(alpha: .17),
                    blurRadius: 22,
                    offset: const Offset(0, 9),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('LOGISTICS INTELLIGENCE',
                          style: TextStyle(color: Color(0xFFBCE8D5), fontSize: 9,
                            fontWeight: FontWeight.w900, letterSpacing: 1.2)),
                        const SizedBox(height: 7),
                        const Text('Shipping rates',
                          style: TextStyle(color: Colors.white, fontSize: 23,
                            fontWeight: FontWeight.w900, letterSpacing: -.6)),
                        const SizedBox(height: 5),
                        Text(
                          isAdmin
                              ? 'Control the pricing behind every delivery.'
                              : 'View current business shipping prices.',
                          style: const TextStyle(color: Colors.white70, fontSize: 11, height: 1.4),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(17),
                      border: Border.all(color: Colors.white.withValues(alpha: .16)),
                    ),
                    child: const Icon(Icons.route_rounded, color: Color(0xFFFFA17B), size: 28),
                  ),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _RateList(
                    api: api,
                    courier: true,
                    isAdmin: isAdmin,
                  ),
                  _MonthlyRates(api: api, isAdmin: isAdmin),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Monthly rates: Sea (NGN per CBM) and Air (NGN per volumetric kg) are
/// both set here, one list each.
class _MonthlyRates extends StatefulWidget {
  const _MonthlyRates({required this.api, this.isAdmin = false});

  final ApiClient api;
  final bool isAdmin;

  @override
  State<_MonthlyRates> createState() => _MonthlyRatesState();
}

class _MonthlyRatesState extends State<_MonthlyRates> {
  String selectedRate = 'sea';

  @override
  Widget build(BuildContext context) {
    final air = selectedRate != 'sea';
    final rateType = air ? selectedRate : 'normal';
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'sea', label: Text('Sea'), icon: Icon(Icons.directions_boat)),
              ButtonSegment(value: 'normal', label: Text('Normal Air'), icon: Icon(Icons.flight)),
              ButtonSegment(value: 'express', label: Text('Express Air'), icon: Icon(Icons.bolt)),
            ],
            selected: {selectedRate},
            onSelectionChanged: (value) => setState(() => selectedRate = value.first),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            selectedRate == 'sea'
                ? 'Sea freight · ₦ per CBM'
                : (selectedRate == 'express' ? 'Express Air' : 'Normal Air') + ' · ₦ per volumetric kg',
            style: const TextStyle(color: Colors.grey, fontSize: 12),
          ),
        ),
        Expanded(
          child: _RateList(
            key: ValueKey(selectedRate),
            api: widget.api,
            courier: false,
            air: air,
            airType: rateType,
            isAdmin: widget.isAdmin,
          ),
        ),
      ],
    );
  }
}

class _RateList extends StatefulWidget {
  const _RateList({
    super.key,
    required this.api,
    required this.courier,
    this.air = false,
    this.airType = 'normal',
    this.isAdmin = false,
  });

  final ApiClient api;
  final bool courier;

  /// Monthly AIR rates (₦ per volumetric kg). false = courier or monthly SEA (₦ per CBM).
  final bool air;
  final String airType;
  final bool isAdmin;

  @override
  State<_RateList> createState() =>
      _RateListState();
}

class _RateListState extends State<_RateList> {
  List<dynamic> rows = [];
  bool busy = true;
  String? loadError;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (mounted) {
      setState(() {
        busy = true;
        loadError = null;
      });
    }
    try {
      rows = widget.courier
          ? await widget.api.courierRates()
          : widget.air
              ? (await widget.api.airRates()).where((row) => (row is Map ? (row['rate_type'] ?? 'normal') : 'normal') == widget.airType).toList()
              : await widget.api.monthlyRates();
    } catch (error) {
      loadError = userFacingError(error);
    }

    if (mounted) {
      setState(() => busy = false);
    }
  }

  Future<void> add() async {
    final first = TextEditingController();
    final rate = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(
            widget.courier
                ? 'Courier rate'
                : widget.air
                    ? 'Monthly Air rate'
                    : 'Monthly Sea rate',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.courier)
                TextField(controller: first, decoration: const InputDecoration(labelText: 'State')),
              if (!widget.courier)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Effective month: ' + DateTime.now().year.toString() + '-' +
                        DateTime.now().month.toString().padLeft(2, '0') +
                        ' (assigned automatically)',
                    style: Theme.of(dialogContext).textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 14),
              TextField(
                controller: rate,
                keyboardType:
                    const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration:
                    InputDecoration(
                  labelText: widget.air
                      ? 'Rate per volumetric kg'
                      : 'Rate per CBM',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, true),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    if (ok != true) return;

    final parsedRate =
        double.tryParse(rate.text.trim());

    if (parsedRate == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Enter a valid rate.',
            ),
          ),
        );
      }
      return;
    }

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before changing shipping rates.',
    )) return;

    try {
      if (widget.courier) {
        await widget.api.createCourierRate({
          'state': first.text.trim(),
          'rate_per_cbm': parsedRate,
        });
      } else if (widget.air) {
        await widget.api.createAirRate({
          'rate_type': widget.airType,
          'rate_per_kg': parsedRate,
        });
      } else {
        await widget.api.createMonthlyRate({
          'rate_per_cbm': parsedRate,
        });
      }

      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> editRate(
    Map<String, dynamic> row,
  ) async {
    final first = TextEditingController(
      text: widget.courier
          ? '${row['state'] ?? ''}'
          : '${row['month'] ?? ''}',
    );

    final rate = TextEditingController(
      text: widget.air
          ? '${row['rate_per_kg'] ?? ''}'
          : '${row['rate_per_cbm'] ?? ''}',
    );

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Edit rate'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.courier)
                TextField(controller: first, decoration: const InputDecoration(labelText: 'State')),
              if (!widget.courier)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Effective month: ' + (row['month']?.toString() ?? '') + ' · system-managed',
                    style: Theme.of(dialogContext).textTheme.bodySmall),
                ),
              const SizedBox(height: 14),
              TextField(
                controller: rate,
                keyboardType:
                    const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration:
                    InputDecoration(
                  labelText: widget.air
                      ? 'Rate per volumetric kg'
                      : 'Rate per CBM',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, true),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    if (ok != true) return;

    final parsedRate =
        double.tryParse(rate.text.trim());

    if (parsedRate == null) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before changing shipping rates.',
    )) return;

    try {
      final id = row['id'] as int;

      if (widget.courier) {
        await widget.api.updateCourierRate(
          id,
          {
            'state': first.text.trim(),
            'rate_per_cbm': parsedRate,
          },
        );
      } else if (widget.air) {
        await widget.api.updateAirRate(
          id,
          {
            'rate_type': widget.airType,
            'rate_per_kg': parsedRate,
          },
        );
      } else {
        await widget.api.updateMonthlyRate(
          id,
          {
            'rate_per_cbm': parsedRate,
          },
        );
      }

      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> deleteRate(
    Map<String, dynamic> row,
  ) async {
    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before deleting this shipping rate.',
    )) return;

    try {
      final id = row['id'] as int;

      if (widget.courier) {
        await widget.api.deleteCourierRate(id);
      } else if (widget.air) {
        await widget.api.deleteAirRate(id);
      } else {
        await widget.api.deleteMonthlyRate(id);
      }

      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          children: [
            ListTile(
              title: Text(
                widget.courier
                    ? 'Courier rates'
                    : widget.air
                        ? 'Monthly Air rates'
                        : 'Monthly Sea rates',
              ),
              subtitle: widget.isAdmin
                  ? null
                  : const Text('Editing this rate is admin-only'),
              trailing: widget.isAdmin
                  ? IconButton(
                      onPressed: add,
                      icon: const Icon(Icons.add),
                    )
                  : const Icon(Icons.lock_outline),
            ),
            if (busy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: BrandLoader()),
              )
            else if (loadError != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Icon(
                      Icons.cloud_off_rounded,
                      color: Theme.of(context).colorScheme.error,
                      size: 30,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      loadError!,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: load,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Try again'),
                    ),
                  ],
                ),
              )
            else if (rows.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 30, horizontal: 16),
                child: Center(child: Text('No rates have been added yet.')),
              )
            else
            ...rows.map(
              (raw) {
                final row =
                    Map<String, dynamic>.from(
                  raw as Map,
                );

                return ListTile(
                  title: Text(
                    widget.courier
                        ? '${row['state'] ?? ''}'
                        : '${row['month'] ?? ''}',
                  ),
                  subtitle: Text(
                    '${(widget.air ? row['rate_per_kg'] : row['rate_per_cbm']) ?? 0}',
                  ),
                  onTap: widget.isAdmin ? () => editRate(row) : null,
                  trailing: widget.isAdmin
                      ? IconButton(
                          icon: const Icon(
                            Icons.delete_outline,
                          ),
                          onPressed: () => deleteRate(row),
                        )
                      : null,
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class ClearDataPage extends StatefulWidget {
  const ClearDataPage({
    super.key,
    required this.api,
    required this.local,
  });

  final ApiClient api;
  final LocalDatabase local;

  @override
  State<ClearDataPage> createState() =>
      _ClearDataPageState();
}

class _ClearDataPageState
    extends State<ClearDataPage> {
  Future<void> clear() async {
    final confirmation =
        TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text(
            'Delete all test data',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'This permanently clears the '
                'test transaction data on the server. '
                'Type the exact confirmation phrase.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: confirmation,
                decoration:
                    const InputDecoration(
                  labelText:
                      'Confirmation phrase',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (ok != true) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before permanently clearing test data.',
    )) return;

    try {
      await widget.api.clearTestData(
        confirmation: confirmation.text,
      );
      // The server has no way to tell an already-cached phone that these
      // rows are gone (see clearTestDataLocally's doc comment), so wipe the
      // local copies directly — otherwise the Sales tab and the dashboard
      // counts keep showing the deleted data until who-knows-when.
      await widget.local.clearTestDataLocally();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Test data cleared.',
            ),
          ),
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Clear test data',
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 30),
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(19, 20, 19, 20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF3A211D), Color(0xFF742F25), Color(0xFF4C2420)],
              ),
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF742F25).withValues(alpha: .18),
                  blurRadius: 22,
                  offset: const Offset(0, 9),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Icon(Icons.admin_panel_settings_rounded,
                    color: Color(0xFFFFB49A), size: 27),
                ),
                const SizedBox(width: 13),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('ADMINISTRATIVE CONTROL',
                        style: TextStyle(color: Color(0xFFFFC6B3), fontSize: 9,
                          fontWeight: FontWeight.w900, letterSpacing: 1.1)),
                      SizedBox(height: 6),
                      Text('Test data cleanup',
                        style: TextStyle(color: Colors.white, fontSize: 21,
                          fontWeight: FontWeight.w900, letterSpacing: -.5)),
                      SizedBox(height: 4),
                      Text('A protected maintenance action for non-production records.',
                        style: TextStyle(color: Colors.white70, fontSize: 11, height: 1.4)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(17),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Icon(Icons.warning_amber_rounded,
                      color: Theme.of(context).colorScheme.error, size: 22),
                    const SizedBox(width: 9),
                    const Expanded(child: Text('Before you continue',
                      style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15))),
                  ]),
                  const SizedBox(height: 9),
                  Text(
                    'Use this only when you intentionally want to remove test transaction data. '
                    'Do not use it for routine cleanup or live business records.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      height: 1.5,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
              minimumSize: const Size.fromHeight(54),
            ),
            onPressed: clear,
            icon: const Icon(Icons.delete_forever_rounded),
            label: const Text('Clear test data'),
          ),
        ],
      ),
    );
  }
}

class AuditLogPage extends StatefulWidget {
  const AuditLogPage({super.key, required this.api});
  final ApiClient api;
  @override
  State<AuditLogPage> createState() => _AuditLogPageState();
}

class _AuditLogPageState extends State<AuditLogPage> {
  final TextEditingController search = TextEditingController();
  List<dynamic> rows = [];
  DateTimeRange? range;
  bool busy = true;
  String? error;

  String _iso(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (mounted) setState(() => busy = true);
    try {
      final result = await widget.api.auditLog(
        limit: 200,
        search: search.text,
        since: range == null ? null : _iso(range!.start),
        until: range == null ? null : _iso(range!.end),
      );
      if (mounted) setState(() { rows = result; error = null; });
    } catch (e) {
      if (mounted) setState(() => error = userFacingError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pickRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1),
      initialDateRange: range,
    );
    if (picked != null && mounted) {
      setState(() => range = picked);
      await load();
    }
  }

  Future<void> clearFilters() async {
    search.clear();
    setState(() => range = null);
    await load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Audit log'),
        actions: [
          IconButton(
            onPressed: pickRange,
            icon: const Icon(Icons.date_range_rounded),
            tooltip: 'Filter by date',
          ),
          IconButton(onPressed: load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
            child: Column(
              children: [
                TextField(
                  controller: search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => load(),
                  decoration: InputDecoration(
                    hintText: 'Search actor, action, record or details',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: IconButton(
                      onPressed: load,
                      icon: const Icon(Icons.arrow_forward_rounded),
                      tooltip: 'Search audit history',
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(15),
                    ),
                    isDense: true,
                  ),
                ),
                if (range != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${_iso(range!.start)} — ${_iso(range!.end)}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: clearFilters,
                          icon: const Icon(Icons.close, size: 16),
                          label: const Text('Clear filters'),
                        ),
                      ],
                    ),
                  )
                else if (search.text.isNotEmpty)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: clearFilters,
                      child: const Text('Clear search'),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: busy
                ? const Center(child: BrandLoader())
                : error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(error!, textAlign: TextAlign.center),
                              const SizedBox(height: 12),
                              FilledButton.icon(
                                onPressed: load,
                                icon: const Icon(Icons.refresh),
                                label: const Text('Try again'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : rows.isEmpty
                        ? RefreshIndicator(
                            onRefresh: load,
                            child: ListView(
                              children: const [
                                SizedBox(height: 120),
                                Center(child: Text('No matching audit entries.')),
                              ],
                            ),
                          )
                        : RefreshIndicator(
                            onRefresh: load,
                            child: ListView.separated(
                              padding: const EdgeInsets.fromLTRB(14, 12, 14, 26),
                              itemCount: rows.length + 1,
                              separatorBuilder: (_, index) => index == 0
                                  ? const SizedBox(height: 12)
                                  : const Divider(height: 1),
                              itemBuilder: (_, index) {
                                if (index == 0) {
                                  return Container(
                                    padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [Color(0xFF102B23), Color(0xFF17654B), Color(0xFF214B3A)],
                                      ),
                                      borderRadius: BorderRadius.circular(23),
                                    ),
                                    child: Row(children: [
                                      Expanded(child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('OPERATIONAL TRANSPARENCY',
                                            style: TextStyle(color: Color(0xFFBCE8D5),
                                              fontSize: 9, fontWeight: FontWeight.w900,
                                              letterSpacing: 1.15)),
                                          const SizedBox(height: 7),
                                          const Text('Activity history',
                                            style: TextStyle(color: Colors.white, fontSize: 22,
                                              fontWeight: FontWeight.w900, letterSpacing: -.5)),
                                          const SizedBox(height: 4),
                                          Text(
                                            '${rows.length} matching recorded ${rows.length == 1 ? 'event' : 'events'}.',
                                            style: const TextStyle(color: Colors.white70,
                                              fontSize: 11, height: 1.4),
                                          ),
                                        ],
                                      )),
                                      const SizedBox(width: 10),
                                      const Icon(Icons.manage_search_rounded,
                                        color: Color(0xFFFFA17B), size: 37),
                                    ]),
                                  );
                                }
                                final row = Map<String, dynamic>.from(rows[index - 1] as Map);
                                final detail = row['details'];
                                final subtitle = [
                                  AppSession.formatUsername((row['username'] ?? 'System').toString()),
                                  (row['target_type']?.toString() ?? '') +
                                      ' #' +
                                      (row['target_id']?.toString() ?? ''),
                                  (row['created_at'] ?? '').toString(),
                                  if (detail != null) detail.toString(),
                                ].join(' • ');
                                return ListTile(
                                  leading: Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      color: Theme.of(context).colorScheme.primaryContainer,
                                      borderRadius: BorderRadius.circular(13),
                                    ),
                                    child: Icon(Icons.history_rounded,
                                      color: Theme.of(context).colorScheme.onPrimaryContainer),
                                  ),
                                  title: Text(row['action']?.toString() ?? 'Action',
                                    style: const TextStyle(fontWeight: FontWeight.w800)),
                                  subtitle: Text(subtitle),
                                );
                              },
                            ),
                          ),
          ),
        ],
      ),
    );
  }
}


/// Central manager for optional, on-device resources. Partial model bytes are
/// kept in app-private storage so a later visit can resume without restarting.
class DownloadResourcesPage extends StatefulWidget {
  const DownloadResourcesPage({super.key});

  @override
  State<DownloadResourcesPage> createState() => _DownloadResourcesPageState();
}

class _DownloadResourcesPageState extends State<DownloadResourcesPage> {
  final AnnieLocalAi _annie = AnnieLocalAi.instance;
  bool _installed = false;
  bool _running = false;
  double _progress = 0;
  int _partialBytes = 0;
  String _status = 'Checking this device…';

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      _status = 'Annie’s downloadable model is available in the Android app.';
    } else {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    final installed = await _annie.isModelDownloaded();
    final partial = installed ? 0 : await _annie.partialDownloadBytes();
    if (!mounted) return;
    setState(() {
      _installed = installed;
      _partialBytes = partial;
      _progress = installed
          ? 1
          : (partial / AnnieLocalAi.expectedModelBytes).clamp(0.0, 1.0);
      _status = installed
          ? 'Installed and ready for on-device use'
          : partial > 0
              ? 'Paused — saved progress is ready to resume'
              : 'Not downloaded yet';
    });
  }

  String _size(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  Future<void> _startOrResume() async {
    if (kIsWeb || _running || _installed) return;
    setState(() {
      _running = true;
      _status = 'Connecting to Hugging Face…';
    });
    try {
      await _annie.downloadModel(
        onProgress: (value) {
          if (!mounted) return;
          setState(() {
            _progress = value;
            _partialBytes = (value * AnnieLocalAi.expectedModelBytes).round();
          });
        },
        onStatus: (value) {
          if (!mounted) return;
          setState(() => _status = value);
        },
      );
      await _refresh();
    } catch (error) {
      if (mounted) {
        setState(() => _status = 'Download needs attention: $error');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Annie download: $error')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
        });
        await _refresh();
      }
    }
  }

  Future<void> _pause() async {
    await _annie.pauseDownload();
    if (!mounted) return;
    setState(() {
      _running = false;
      _status = 'Paused — downloaded data is saved on this phone';
    });
    await _refresh();
  }

  Future<void> _openModelSource() async {
    final uri = Uri.parse(
      'https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/tree/9217f5d',
    );
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final percent = (_progress * 100).clamp(0, 100).toStringAsFixed(0);
    return Scaffold(
      appBar: AppBar(title: const Text('Download Resources')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  scheme.primary,
                  scheme.primary.withValues(alpha: .82),
                ],
              ),
              borderRadius: BorderRadius.circular(22),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.cloud_download_rounded, color: Colors.white, size: 30),
                SizedBox(height: 12),
                Text('Your offline resources',
                  style: TextStyle(color: Colors.white, fontSize: 21,
                    fontWeight: FontWeight.w900)),
                SizedBox(height: 5),
                Text('Download large resources once. Interrupted downloads keep their progress so you can resume later.',
                  style: TextStyle(color: Colors.white70, height: 1.45)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (kIsWeb)
            const Card(child: ListTile(
              leading: Icon(Icons.phone_android_rounded),
              title: Text('Available in the Android app'),
              subtitle: Text('Download Annie AI on your Android device from More → Download resources.'),
            ))
          else
          Card(
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Container(
                      width: 48, height: 48,
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Icon(Icons.psychology_alt_rounded,
                        color: scheme.onPrimaryContainer, size: 27),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Annie AI',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                        SizedBox(height: 2),
                        Text('Qwen2.5 0.5B Instruct · GGUF Q4_K_M',
                          style: TextStyle(fontSize: 11)),
                      ],
                    )),
                    if (_installed)
                      Icon(Icons.check_circle_rounded, color: scheme.primary),
                  ]),
                  const SizedBox(height: 16),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    const Text('Download progress',
                      style: TextStyle(fontWeight: FontWeight.w800)),
                    Text('$percent%',
                      style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w900)),
                  ]),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: LinearProgressIndicator(
                      value: _running && _progress == 0 ? null : _progress,
                      minHeight: 9,
                    ),
                  ),
                  const SizedBox(height: 9),
                  Text(
                    _running && _status.startsWith('Waiting')
                        ? _status
                        : '$_status',
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${_size(_partialBytes)} of about 491 MB saved on this phone',
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11),
                  ),
                  const SizedBox(height: 14),
                  if (_installed)
                    SizedBox(width: double.infinity, child: FilledButton.icon(
                      onPressed: null,
                      icon: const Icon(Icons.check_rounded),
                      label: const Text('Installed and ready'),
                    ))
                  else if (_running)
                    SizedBox(width: double.infinity, child: OutlinedButton.icon(
                      onPressed: _pause,
                      icon: const Icon(Icons.pause_rounded),
                      label: const Text('Pause download'),
                    ))
                  else
                    SizedBox(width: double.infinity, child: FilledButton.icon(
                      onPressed: _startOrResume,
                      icon: Icon(_partialBytes > 0
                          ? Icons.play_arrow_rounded
                          : Icons.download_rounded),
                      label: Text(_partialBytes > 0
                          ? 'Resume download'
                          : 'Download Annie AI'),
                    )),
                  const SizedBox(height: 8),
                  Center(child: TextButton.icon(
                    onPressed: _openModelSource,
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: const Text('Model source: Hugging Face'),
                  )),
                  const Divider(height: 22),
                  const Text(
                    'The model runs locally on compatible 64-bit ARM Android devices. Oma business data is not sent to Hugging Face. Live business updates and posting Annie replies still require internet.',
                    style: TextStyle(fontSize: 11, height: 1.45),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(child: ListTile(
            leading: Icon(Icons.library_add_outlined, color: scheme.primary),
            title: const Text('More resources coming'),
            subtitle: const Text(
              'Future offline guides, help packs and optional AI resources will be listed here with their sizes and download status.',
            ),
          )),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Refresh resource status'),
          ),
        ],
      ),
    );
  }
}

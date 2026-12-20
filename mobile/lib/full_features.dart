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
import 'features/shipping/shipping_rates_page.dart';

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

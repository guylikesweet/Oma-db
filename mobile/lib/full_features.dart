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

Widget _webProductsHero(BuildContext context, int count) {
  final scheme = Theme.of(context).colorScheme;
  return Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
    decoration: const BoxDecoration(
      gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
        colors: [Color(0xFF062F24), Color(0xFF087653)]),
      borderRadius: BorderRadius.all(Radius.circular(22)),
    ),
    child: Row(children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('PRODUCT INTELLIGENCE',
          style: TextStyle(color: Color(0xFFBCE8D5), fontSize: 9,
            fontWeight: FontWeight.w900, letterSpacing: 1.2)),
        const SizedBox(height: 7),
        const Text('Your catalogue',
          style: TextStyle(color: Colors.white, fontSize: 22,
            fontWeight: FontWeight.w900, letterSpacing: -.6)),
        const SizedBox(height: 4),
        Text('${count} product${count == 1 ? '' : 's'} in your catalogue',
          style: TextStyle(color: Colors.white.withValues(alpha: .78), fontSize: 11)),
      ])),
      Container(width: 50, height: 50,
        decoration: BoxDecoration(color: scheme.secondary.withValues(alpha: .18),
          borderRadius: BorderRadius.circular(16)),
        child: const Icon(Icons.inventory_2_rounded,
          color: Color(0xFFFFA17B), size: 27)),
    ]),
  );
}
class WebProductsPage extends StatefulWidget {
  const WebProductsPage({
    super.key,
    required this.api,
    required this.repo,
  });

  final ApiClient api;
  final SyncRepository repo;

  @override
  State<WebProductsPage> createState() => _WebProductsPageState();
}

class _WebProductsPageState extends State<WebProductsPage> {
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
      // Always refresh the catalogue from the server first. The local
      // database is an offline fallback, not the authority for image metadata:
      // a product photo may have been uploaded or replaced since the last sync.
      try {
        final remote = await widget.api.products();
        rows = remote;
        if (!kIsWeb) {
          await LocalDatabase.instance.applyChanges([
            for (final raw in remote)
              if (raw is Map)
                {
                  'entity_type': 'product',
                  'entity_id': '${raw['id']}',
                  'operation': 'upsert',
                  'payload': Map<String, dynamic>.from(raw),
                },
          ]);
        }
      } catch (error) {
        if (!kIsWeb) {
          loadError = userFacingError(error);
          final db = await LocalDatabase.instance.db;
          rows = await db.query('products', orderBy: 'name ASC');
        } else {
          rethrow;
        }
      }
    } catch (error) {
      loadError = userFacingError(error);
    }

    if (mounted) {
      setState(() => busy = false);
    }
  }
  Future<void> form([Map<String, dynamic>? old]) async {
    final name = TextEditingController(text: '${old?['name'] ?? ''}');
    final sku = TextEditingController(text: '${old?['sku'] ?? ''}');
    final supplierCost = TextEditingController(
      text: '${old?['supplier_cost'] ?? old?['cost'] ?? ''}',
    );
    final landedCost = TextEditingController(
      text: '${old?['cost'] ?? ''}',
    );
    final markup = TextEditingController(
      text: '${old?['markup_percent'] ?? 0}',
    );
    final sellingPrice = TextEditingController(
      text: '${old?['selling_price'] ?? ''}',
    );
    final shippingCost = TextEditingController(
      text: '${old?['inbound_shipping_cost'] ?? 0}',
    );
    final length = TextEditingController(text: '${old?['length_cm'] ?? ''}');
    final width = TextEditingController(text: '${old?['width_cm'] ?? ''}');
    final height = TextEditingController(text: '${old?['height_cm'] ?? ''}');
    final weight = TextEditingController(text: '${old?['actual_weight_kg'] ?? ''}');
    final stock = TextEditingController(text: '${old?['stock'] ?? 0}');
    final imagePicker = ImagePicker();
    XFile? pickedImage;
    Uint8List? pickedImageBytes;
    bool removeImage = false;

    String shippingMode = 'sea';
    bool calculating = false;
    Map<String, dynamic>? costResult;

    try {
      final ok = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) {
          return StatefulBuilder(
            builder: (context, setDialogState) {
              Future<void> calculate() async {
                setDialogState(() => calculating = true);
                try {
                  final result = await widget.api.calculateProductCost(
                    cost: supplierCost.text,
                    lengthCm: length.text,
                    widthCm: width.text,
                    heightCm: height.text,
                    actualWeightKg: weight.text,
                    markupPercent: markup.text,
                    mode: shippingMode,
                  );
                  landedCost.text = '${result['landed_cost'] ?? 0}';
                  shippingCost.text = '${result['shipping_cost'] ?? 0}';
                  sellingPrice.text = '${result['selling_price'] ?? 0}';
                  costResult = result;
                  setDialogState(() {});
                } catch (e) {
                  if (dialogContext.mounted) {
                    ScaffoldMessenger.of(dialogContext).showSnackBar(
                      SnackBar(content: Text(userFacingError(e))),
                    );
                  }
                } finally {
                  if (dialogContext.mounted) {
                    setDialogState(() => calculating = false);
                  }
                }
              }

              Widget row(String label, dynamic value, {bool bold = false}) {
                final display = value is num ? value.toStringAsFixed(2) : '${value}';
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Expanded(child: Text(label)),
                      const SizedBox(width: 12),
                      Text(display, style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w600)),
                    ],
                  ),
                );
              }

              return AlertDialog(
                title: Text(old == null ? 'New product' : 'Edit product'),
                content: SizedBox(
                  width: 480,
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        if (old != null && (old['has_image'] == true || old['has_image'] == 1) && pickedImageBytes == null && !removeImage)
                          FutureBuilder<Uint8List>(future: widget.api.productImage(old['id'] as int), builder: (context, snapshot) {
                            if (!snapshot.hasData) return const SizedBox(height: 100, child: Center(child: Icon(Icons.image_outlined, size: 42)));
                            return ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.memory(snapshot.data!, height: 150, width: double.infinity, fit: BoxFit.cover));
                          })
                        else if (pickedImageBytes != null)
                          ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.memory(pickedImageBytes!, height: 150, width: double.infinity, fit: BoxFit.cover))
                        else
                          const SizedBox(height: 100, child: Center(child: Icon(Icons.add_photo_alternate_outlined, size: 42))),
                        const SizedBox(height: 8),
                        Row(children: [
                          Expanded(child: OutlinedButton.icon(
                            onPressed: calculating ? null : () async {
                              final file = await imagePicker.pickImage(source: ImageSource.gallery, maxWidth: 1600, maxHeight: 1600, imageQuality: 85);
                              if (file == null) return;
                              final bytes = await file.readAsBytes();
                              if (bytes.length > 2 * 1024 * 1024) { if (dialogContext.mounted) ScaffoldMessenger.of(dialogContext).showSnackBar(const SnackBar(content: Text('Choose a photo under 2 MB.'))); return; }
                              setDialogState(() { pickedImage = file; pickedImageBytes = bytes; removeImage = false; });
                            },
                            icon: const Icon(Icons.photo_library_outlined), label: Text(pickedImage == null ? 'Add photo' : 'Change photo'),
                          )),
                          if ((old?['has_image'] == true || old?['has_image'] == 1 || pickedImageBytes != null) && !removeImage)
                            IconButton(tooltip: 'Remove photo', onPressed: calculating ? null : () => setDialogState(() { pickedImage = null; pickedImageBytes = null; removeImage = true; }), icon: const Icon(Icons.delete_outline)),
                        ]),
                        const SizedBox(height: 12),
                        TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
                        const SizedBox(height: 12),
                        TextField(controller: sku, decoration: const InputDecoration(labelText: 'SKU')),
                        const SizedBox(height: 12),
                        TextField(
                          controller: supplierCost,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Supplier cost'),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: markup,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Markup %'),
                        ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          initialValue: shippingMode,
                          decoration: const InputDecoration(labelText: 'Inbound shipping mode'),
                          items: const [
                            DropdownMenuItem(value: 'sea', child: Text('Sea')),
                            DropdownMenuItem(value: 'air', child: Text('Air')),
                          ],
                          onChanged: calculating
                              ? null
                              : (value) {
                                  if (value != null) {
                                    setDialogState(() => shippingMode = value);
                                  }
                                },
                        ),
                        const SizedBox(height: 10),
                        FilledButton.icon(
                          onPressed: calculating ? null : calculate,
                          icon: calculating
                              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.calculate_rounded),
                          label: Text(calculating ? 'Calculating...' : 'Calculate true cost'),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: landedCost,
                          readOnly: true,
                          decoration: const InputDecoration(labelText: 'True landed cost / unit'),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: shippingCost,
                          readOnly: true,
                          decoration: const InputDecoration(labelText: 'Inbound shipping / unit'),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: sellingPrice,
                          readOnly: true,
                          decoration: const InputDecoration(labelText: 'Suggested selling price / unit'),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(child: TextField(controller: length, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Length cm'))),
                            const SizedBox(width: 8),
                            Expanded(child: TextField(controller: width, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Width cm'))),
                            const SizedBox(width: 8),
                            Expanded(child: TextField(controller: height, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Height cm'))),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: weight,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Actual weight kg'),
                        ),
                        if (costResult != null) ...[
                          const SizedBox(height: 12),
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Financial breakdown', style: TextStyle(fontWeight: FontWeight.w800)),
                                  const SizedBox(height: 8),
                                  row('Product / supplier cost', costResult!['supplier_cost']),
                                  row('Volume shipping', costResult!['volume_shipping_cost']),
                                  row('Weight + packaging', costResult!['weight_shipping_cost']),
                                  const Divider(),
                                  row('True landed cost', costResult!['landed_cost'], bold: true),
                                  row('Break-even price', costResult!['break_even_price'], bold: true),
                                  row('Markup', '${costResult!['markup_percent'] ?? 0}%'),
                                  row('Selling price', costResult!['selling_price'], bold: true),
                                  row('Gross profit / unit', costResult!['gross_profit'], bold: true),
                                  row('Gross margin', '${(costResult!['gross_margin_percent'] ?? 0).toStringAsFixed(2)}%', bold: true),
                                  row('Shipping mode', '${costResult!['mode']}'.toUpperCase()),
                                ],
                              ),
                            ),
                          ),
                        ],
                        if (old == null) ...[
                          const SizedBox(height: 12),
                          TextField(
                            controller: stock,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'Opening stock'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(onPressed: calculating ? null : () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
                  FilledButton(onPressed: calculating ? null : () => Navigator.pop(dialogContext, true), child: const Text('Save')),
                ],
              );
            },
          );
        },
      );

      if (ok != true) return;

      if (name.text.trim().isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Product name is required.')),
          );
        }
        return;
      }

      if (landedCost.text.trim().isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Calculate the true landed cost before saving.'),
            ),
          );
        }
        return;
      }

      if (!await BiometricGuard.require(
        context,
        reason: old == null
            ? 'Verify your identity before creating a product.'
            : 'Verify your identity before changing product details.',
      )) {
        return;
      }

      final data = <String, dynamic>{
        'name': name.text.trim(),
        'sku': sku.text.trim().isEmpty ? null : sku.text.trim(),
        'cost': double.tryParse(landedCost.text.trim()) ?? 0,
        'supplier_cost': double.tryParse(supplierCost.text.trim()),
        'inbound_shipping_cost': double.tryParse(shippingCost.text.trim()),
        'markup_percent': double.tryParse(markup.text.trim()),
        'selling_price': double.tryParse(sellingPrice.text.trim()),
        'length_cm': double.tryParse(length.text.trim()),
        'width_cm': double.tryParse(width.text.trim()),
        'height_cm': double.tryParse(height.text.trim()),
        'actual_weight_kg': double.tryParse(weight.text.trim()),
      };

      Map<String, dynamic> saved;
      if (old == null) {
        data['stock'] = int.tryParse(stock.text.trim()) ?? 0;
        saved = await widget.api.createProduct(data);
      } else {
        saved = await widget.api.updateProduct(old['id'] as int, data);
      }
      final savedId = (saved['id'] ?? old?['id']) as int?;
      if (savedId != null) {
        if (removeImage && old?['has_image'] == true) {
          await widget.api.deleteProductImage(savedId);
        } else if (pickedImageBytes != null && pickedImage != null) {
          final filename = pickedImage!.name.toLowerCase();
          final mimetype = filename.endsWith('.png') ? 'image/png' : filename.endsWith('.webp') ? 'image/webp' : 'image/jpeg';
          await widget.api.uploadProductImage(savedId, pickedImageBytes!, mimetype: mimetype, filename: pickedImage!.name);
        }
      }

      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
      }
    } finally {
      for (final controller in [
        name, sku, supplierCost, landedCost, markup, sellingPrice,
        shippingCost, length, width, height, weight, stock,
      ]) {
        controller.dispose();
      }
    }
  }

  Future<void> adjustStock(
    Map<String, dynamic> product,
  ) async {
    final quantity = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(
            'Adjust ${product['name']}',
          ),
          content: TextField(
            controller: quantity,
            keyboardType: const TextInputType.numberWithOptions(
              signed: true,
            ),
            decoration: const InputDecoration(
              labelText: 'Change quantity',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    if (ok != true) return;

    final change = int.tryParse(quantity.text.trim());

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
      if (kIsWeb) {
        await widget.api.stockAdjust({
          'product_id': product['id'],
          'change_qty': change,
          'reason': 'Mobile stock adjustment',
        });
      } else {
        await widget.repo.saveStockAdjustment(
          productId: product['id'] as int,
          changeQty: change,
          reason: 'Mobile stock adjustment',
        );
        await widget.repo.syncOnce();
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

  Future<void> deleteProduct(
    Map<String, dynamic> product,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete product'),
          content: Text(
            'Delete "${product['name']}"?',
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

    if (confirmed != true) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before deleting this product.',
    )) return;

    try {
      await widget.api.deleteProduct(
        product['id'] as int,
      );
      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> openProductDetails(Map<String, dynamic> product) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProductDetailsPage(
          api: widget.api,
          product: product,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Products'),
        actions: [
          IconButton(
            onPressed: () => form(),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: busy
          ? const Center(
              child: BrandLoader(),
            )
          : RefreshIndicator(
              onRefresh: load,
              child: rows.isEmpty
                  ? ListView(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                      children: [
                        _webProductsHero(context, 0),
                        const SizedBox(height: 16),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 18),
                            child: Column(children: [
                              Icon(
                                loadError == null
                                    ? Icons.inventory_2_outlined
                                    : Icons.cloud_off_rounded,
                                size: 38,
                                color: loadError == null
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).colorScheme.error,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                loadError == null
                                    ? 'Your catalogue is ready'
                                    : 'Catalogue could not be loaded',
                                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                loadError ??
                                    'Add products to manage pricing, photos and stock in one place.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant,
                                  fontSize: 12),
                              ),
                              if (loadError != null) ...[
                                const SizedBox(height: 12),
                                OutlinedButton.icon(
                                  onPressed: load,
                                  icon: const Icon(Icons.refresh_rounded),
                                  label: const Text('Try again'),
                                ),
                              ],
                            ]),
                          ),
                        ),
                      ],
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
                      itemCount: rows.length + 1 + (loadError == null ? 0 : 1),
                      itemBuilder: (_, index) {
                        if (index == 0) return _webProductsHero(context, rows.length);
                        if (loadError != null && index == 1) {
                          return Card(
                            child: ListTile(
                              leading: Icon(
                                Icons.cloud_off_rounded,
                                color: Theme.of(context).colorScheme.error,
                              ),
                              title: const Text('Showing saved catalogue'),
                              subtitle: Text(loadError!),
                              trailing: IconButton(
                                tooltip: 'Retry loading products',
                                onPressed: load,
                                icon: const Icon(Icons.refresh_rounded),
                              ),
                            ),
                          );
                        }
                        final product =
                            Map<String, dynamic>.from(
                          rows[index - 1 - (loadError == null ? 0 : 1)] as Map,
                        );

                        return Card(
                          child: ListTile(
                            onTap: () => openProductDetails(product),
                            leading: _ProductThumb(api: widget.api, product: product),
                            title: Text(
                              '${product['name'] ?? ''}',
                            ),
                            subtitle: Text(
                              '${product['sku'] ?? 'No SKU'} • '
                              'Stock ${product['stock'] ?? 0}',
                            ),
                            trailing:
                                PopupMenuButton<String>(
                              onSelected: (value) async {
                                if (value == 'edit') {
                                  await form(product);
                                }

                                if (value == 'stock') {
                                  await adjustStock(product);
                                }

                                if (value == 'delete') {
                                  await deleteProduct(product);
                                }
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: 'edit',
                                  child: Text('Edit'),
                                ),
                                PopupMenuItem(
                                  value: 'stock',
                                  child: Text(
                                    'Adjust stock',
                                  ),
                                ),
                                PopupMenuItem(
                                  value: 'delete',
                                  child: Text('Delete'),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
    );
  }
}

class ProductDetailsPage extends StatelessWidget {
  const ProductDetailsPage({
    super.key,
    required this.api,
    required this.product,
  });

  final ApiClient api;
  final Map<String, dynamic> product;

  Widget _value(BuildContext context, String label, dynamic value) {
    final text = value == null || '$value'.trim().isEmpty ? 'N/A' : '$value';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Always ask the authenticated server for the photo. The local has_image flag
    // can be stale on devices that synced before an image was added or replaced.
    final imageId = product['id'] as int?;
    return Scaffold(
      appBar: AppBar(
        title: Text('${product['name'] ?? 'Product'}'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.fromLTRB(18, 17, 18, 17),
            decoration: const BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                colors: [Color(0xFF172A22), Color(0xFF365244)]),
              borderRadius: BorderRadius.all(Radius.circular(22)),
            ),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('CATALOGUE / PRODUCT PROFILE',
                  style: TextStyle(color: Color(0xFFBCE8D5), fontSize: 9,
                    fontWeight: FontWeight.w900, letterSpacing: 1.1)),
                const SizedBox(height: 7),
                Text('${product['name'] ?? 'Product details'}',
                  maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 20,
                    fontWeight: FontWeight.w900, letterSpacing: -.5)),
                const SizedBox(height: 4),
                Text('Product information, imagery and commercial details.',
                  style: TextStyle(color: Colors.white.withValues(alpha: .78), fontSize: 11)),
              ])),
              const SizedBox(width: 10),
              const Icon(Icons.inventory_2_rounded, color: Color(0xFFFFA17B), size: 34),
            ]),
          ),
          Card(
            clipBehavior: Clip.antiAlias,
            child: imageId != null
                ? FutureBuilder<Uint8List>(
                    future: api.productImage(imageId),
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return const SizedBox(
                          height: 260,
                          child: Center(
                            child: Icon(Icons.broken_image_outlined, size: 64),
                          ),
                        );
                      }
                      if (!snapshot.hasData) {
                        return const SizedBox(
                          height: 260,
                          child: Center(child: BrandLoader()),
                        );
                      }
                      return GestureDetector(
                        onTap: () => showDialog<void>(
                          context: context,
                          builder: (_) => Dialog(
                            child: InteractiveViewer(
                              minScale: 0.8,
                              maxScale: 4,
                              child: Image.memory(
                                snapshot.data!,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        ),
                        child: SizedBox(
                          height: 300,
                          width: double.infinity,
                          child: Image.memory(
                            snapshot.data!,
                            fit: BoxFit.contain,
                          ),
                        ),
                      );
                    },
                  )
                : const SizedBox(
                    height: 220,
                    child: Center(
                      child: Icon(Icons.inventory_2_outlined, size: 72),
                    ),
                  ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${product['name'] ?? 'Unnamed product'}',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                  const SizedBox(height: 6),
                  if ('${product['sku'] ?? ''}'.trim().isNotEmpty)
                    Text('SKU: ${product['sku']}'),
                  const SizedBox(height: 14),
                  _value(context, 'Selling price', product['selling_price']),
                  _value(context, 'Supplier cost', product['supplier_cost']),
                  _value(context, 'Landed cost', product['landed_cost'] ?? product['cost']),
                  _value(context, 'Markup', product['markup_percent']),
                  _value(context, 'Gross profit', product['gross_profit']),
                  _value(context, 'Stock', product['stock']),
                  _value(context, 'Length', product['length_cm'] == null ? null : '${product['length_cm']} cm'),
                  _value(context, 'Width', product['width_cm'] == null ? null : '${product['width_cm']} cm'),
                  _value(context, 'Height', product['height_cm'] == null ? null : '${product['height_cm']} cm'),
                  _value(context, 'Actual weight', product['actual_weight_kg'] == null ? null : '${product['actual_weight_kg']} kg'),
                  _value(context, 'CBM', product['cbm']),
                  _value(context, 'Volumetric weight', product['volumetric_kg'] == null ? null : '${product['volumetric_kg']} kg'),
                  _value(context, 'Inbound shipping', product['inbound_shipping_cost']),
                  _value(context, 'Estimated shipping', product['estimated_shipping_cost']),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductThumb extends StatelessWidget {
  const _ProductThumb({required this.api, required this.product});
  final ApiClient api;
  final Map<String, dynamic> product;
  @override
  Widget build(BuildContext context) {
    // Do not gate the request on SQLite's has_image flag: it is only metadata and
    // can be stale. A 404 from the image endpoint is handled as the placeholder.
    return FutureBuilder<Uint8List>(future: api.productImage(product['id'] as int), builder: (context, snapshot) {
      if (snapshot.hasError || (snapshot.connectionState == ConnectionState.done && !snapshot.hasData)) return const CircleAvatar(child: Icon(Icons.inventory_2_outlined));
      if (!snapshot.hasData) return const CircleAvatar(child: Icon(Icons.image_outlined));
      return ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.memory(snapshot.data!, width: 52, height: 52, fit: BoxFit.cover));
    });
  }
}

/// Opens a WhatsApp chat with the sale's customer (their sale phone number),
/// pre-filled with the "your goods have arrived" message. The message is
/// built on the server from the sale and the bank details in Settings, so
/// an account change never needs an app update.
Future<void> openArrivalNotice(
  BuildContext context,
  ApiClient api,
  int saleId,
) async {
  void say(String text) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(text)),
      );
    }
  }

  try {
    final notice = await api.arrivalNotice(saleId);
    final url = '${notice['whatsapp_url'] ?? ''}';

    if (url.isEmpty) {
      throw Exception('No WhatsApp link was returned.');
    }

    final opened = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );

    if (!opened) {
      say('Could not open WhatsApp on this device.');
    }
  } catch (e) {
    say(userFacingError(e));
  }
}

Widget _webSalesHero(BuildContext context, int count) {
  final scheme = Theme.of(context).colorScheme;
  return Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft, end: Alignment.bottomRight,
        colors: [Color(0xFF062F24), Color(0xFF087653)],
      ),
      borderRadius: BorderRadius.circular(22),
    ),
    child: Row(children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('TRADE PERFORMANCE',
          style: TextStyle(color: Color(0xFFBCE8D5), fontSize: 9,
            fontWeight: FontWeight.w900, letterSpacing: 1.2)),
        const SizedBox(height: 7),
        const Text('Orders & sales',
          style: TextStyle(color: Colors.white, fontSize: 22,
            fontWeight: FontWeight.w900, letterSpacing: -.6)),
        const SizedBox(height: 4),
        Text('${count} order${count == 1 ? '' : 's'} in your workspace',
          style: TextStyle(color: Colors.white.withValues(alpha: .78), fontSize: 11)),
      ])),
      Container(width: 50, height: 50,
        decoration: BoxDecoration(color: scheme.secondary.withValues(alpha: .18),
          borderRadius: BorderRadius.circular(16)),
        child: const Icon(Icons.receipt_long_rounded,
          color: Color(0xFFFFA17B), size: 27)),
    ]),
  );
}
class WebSalesPage extends StatefulWidget {
  const WebSalesPage({super.key, required this.api, required this.repo});

  final ApiClient api;
  final SyncRepository repo;

  @override
  State<WebSalesPage> createState() => _WebSalesPageState();
}

class _WebSalesPageState extends State<WebSalesPage> {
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
      if (kIsWeb) {
        rows = await widget.api.sales();
      } else {
        // Sync first for normal operation, but do not let an empty/stale
        // SQLite snapshot hide server sales when bootstrap or delta sync fails.
        try {
          await widget.repo.syncOnce();
        } catch (_) {
          // The authenticated full-history endpoint below is the recovery path.
        }
        final db = await LocalDatabase.instance.db;
        rows = await db.query('sales', orderBy: 'id DESC');
        if (rows.isEmpty) {
          final remote = await widget.api.sales();
          for (final raw in remote) {
            if (raw is Map) {
              await LocalDatabase.instance.upsertSaleFromResponse(
                Map<String, dynamic>.from(raw),
              );
            }
          }
          rows = await db.query('sales', orderBy: 'id DESC');
          if (rows.isEmpty) rows = remote;
        }
      }
    } catch (error) {
      loadError = userFacingError(error);
    }

    if (mounted) {
      setState(() => busy = false);
    }
  }

  Future<void> changeStatus(int id, String current) async {
    String selected = const ['New', 'Packed', 'Shipped', 'Delivered', 'Cancelled'].contains(current)
        ? current
        : 'New';

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Update status'),
              content: DropdownButtonFormField<String>(
                initialValue: selected,
                items: const [
                  'New',
                  'Packed',
                  'Shipped',
                  'Delivered',
                  'Cancelled',
                ]
                    .map(
                      (value) => DropdownMenuItem(
                        value: value,
                        child: Text(value),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    setDialogState(
                      () => selected = value,
                    );
                  }
                },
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
      },
    );

    if (ok != true) return;

    try {
      if (kIsWeb) {
        await widget.api.updateSaleStatus(id, {'status': selected});
      } else {
        await widget.repo.queueSaleStatus(id, selected);
        await widget.repo.syncOnce();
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

  Future<void> changePaymentStatus(int id, String current) async {
    String selected =
        ['Paid', 'Pending', 'Refunded'].contains(current) ? current : 'Pending';

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Update payment status'),
              content: DropdownButtonFormField<String>(
                initialValue: selected,
                items: const [
                  'Paid',
                  'Pending',
                  'Refunded',
                ]
                    .map(
                      (value) => DropdownMenuItem(
                        value: value,
                        child: Text(value),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    setDialogState(
                      () => selected = value,
                    );
                  }
                },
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
      },
    );

    if (ok != true) return;

    try {
      if (kIsWeb) {
        await widget.api.updateSaleStatus(id, {'payment_status': selected});
      } else {
        await widget.repo.queuePaymentStatus(id, selected);
        await widget.repo.syncOnce();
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

  Future<void> settleShipping(int id) async {
    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before settling shipping for this sale.',
    )) return;

    try {
      if (kIsWeb) {
        await widget.api.settleShipping(id, {});
      } else {
        await widget.repo.queueSettleShipping(id);
        await widget.repo.syncOnce();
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

  // Share and print both go through one popup so each is a fresh tap
  // (see invoice_actions.dart for why that matters).
  Future<void> shareInvoice(int id) =>
      showInvoiceDialog(context, widget.api, id);

  Future<void> printInvoice(int id) =>
      showInvoiceDialog(context, widget.api, id);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sales'),
        actions: [
          IconButton(
            tooltip: 'New stock sale',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => NewSalePage(
                  stocked: true,
                ),
              ),
            ).then((_) => load()),
            icon: const Icon(Icons.inventory_2_outlined),
          ),
          IconButton(
            tooltip: 'New preorder sale',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const NewSalePage(),
              ),
            ).then((_) => load()),
            icon: const Icon(Icons.add_shopping_cart),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: busy
            ? ListView(
                children: const [
                  SizedBox(height: 160),
                  Center(child: BrandLoader()),
                ],
              )
: rows.isEmpty
            ? ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                children: [
                  _webSalesHero(context, 0),
                  const SizedBox(height: 16),
                  if (loadError != null)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          children: [
                            Icon(
                              Icons.cloud_off_rounded,
                              size: 38,
                              color: Theme.of(context).colorScheme.error,
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'Sales could not be loaded',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 15,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              loadError!,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: load,
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('Try again'),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 18),
                        child: Column(children: [
                          Icon(Icons.receipt_long_outlined, size: 38,
                            color: Theme.of(context).colorScheme.primary),
                          const SizedBox(height: 10),
                          const Text('No sales yet',
                            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                          const SizedBox(height: 4),
                          Text('Create a preorder or stock sale to start tracking orders.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant,
                              fontSize: 12)),
                        ]),
                      ),
                    ),
                ],
              )
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
                itemCount: rows.length + 1 + (loadError == null ? 0 : 1),
                itemBuilder: (_, index) {
                  if (index == 0) return _webSalesHero(context, rows.length);
                  if (loadError != null && index == 1) {
                    return Card(
                      child: ListTile(
                        leading: Icon(
                          Icons.cloud_off_rounded,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        title: const Text('Showing saved sales'),
                        subtitle: Text(loadError!),
                        trailing: IconButton(
                          tooltip: 'Retry loading sales',
                          onPressed: load,
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ),
                    );
                  }
                  final sale =
                      Map<String, dynamic>.from(
                    rows[index - 1 - (loadError == null ? 0 : 1)] as Map,
                  );

                  return Card(
                    child: ListTile(
                      title: Text(
                        '${sale['order_id'] ?? '#${sale['id']}'}'
                        ' • ${sale['customer_name'] ?? ''}',
                      ),
                      subtitle: Text(
                        '${sale['journey_label'] ?? sale['order_status'] ?? ''}'
                        ' • ${sale['payment_status'] ?? ''}'
                        ' • Paid ₦${sale['amount_paid'] ?? 0}'
                        ' • Balance ₦${sale['product_balance'] ?? sale['subtotal_amount'] ?? 0}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Generate receipt',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => shareInvoice(sale['id'] as int),
                            icon: const Icon(Icons.receipt_long_outlined),
                          ),
                          PopupMenuButton<String>(
                            onSelected: (value) async {
                              if (value == 'status') {
                                await changeStatus(
                                  sale['id'] as int,
                                  '${sale['order_status'] ?? ''}',
                                );
                              }
                              if (value == 'payments') {
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => SalePaymentsPage(
                                      api: widget.api,
                                      saleId: sale['id'] as int,
                                      isAdmin: AppSession.isAdmin,
                                    ),
                                  ),
                                );
                                await load();
                              }
                              if (value == 'settle') {
                                await settleShipping(sale['id'] as int);
                              }
                              if (value == 'notify') {
                                await openArrivalNotice(
                                  context,
                                  widget.api,
                                  sale['id'] as int,
                                );
                              }
                            },
                            itemBuilder: (_) => [
                              const PopupMenuItem(
                                value: 'status',
                                child: Text('Update status'),
                              ),
                              if ((sale['sale_type'] ?? 'preorder') != 'stock')
                                const PopupMenuItem(
                                  value: 'payments',
                                  child: Text('Pay Small Small / Payment history'),
                                ),
                              if (sale['batch_id'] != null &&
                                  sale['shipping_payment_settled'] != true)
                                const PopupMenuItem(
                                  value: 'settle',
                                  child: Text('Settle shipping'),
                                ),
                              // actual_shipping_cost is filled after batch arrival.
                              if (sale['batch_id'] != null &&
                                  sale['shipping_payment_settled'] != true)
                                const PopupMenuItem(
                                  value: 'notify',
                                  child: Text('Notify customer on WhatsApp'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}


class SalePaymentsPage extends StatefulWidget {
  const SalePaymentsPage({super.key, required this.api, required this.saleId, required this.isAdmin});
  final ApiClient api;
  final int saleId;
  final bool isAdmin;
  @override
  State<SalePaymentsPage> createState() => _SalePaymentsPageState();
}

class _SalePaymentsPageState extends State<SalePaymentsPage> {
  Map<String, dynamic>? data;
  bool busy = true;
  String? error;

  @override
  void initState() { super.initState(); load(); }

  Future<void> load() async {
    try {
      final value = await widget.api.salePayments(widget.saleId);
      if (mounted) setState(() { data = value; error = null; });
    } catch (e) {
      if (mounted) setState(() => error = userFacingError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> addPayment() async {
    final amount = TextEditingController();
    final reference = TextEditingController();
    final session = TextEditingController();
    bool verified = false;
    final minimum = (data?['minimum_first_payment'] as num?)?.toDouble() ?? 0;
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(builder: (context, setDialogState) => AlertDialog(
        title: const Text('Record verified bank transfer'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('First payment minimum: NGN ${minimum.toStringAsFixed(0)}. Later payments can be any amount up to the outstanding product balance.'),
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Amount received (NGN)')),
          TextField(controller: reference, decoration: const InputDecoration(labelText: 'Bank transaction reference')),
          TextField(controller: session, decoration: const InputDecoration(labelText: 'Session ID (optional)')),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: verified,
            onChanged: (v) => setDialogState(() => verified = v == true),
            title: const Text('I have checked the bank account and verified this transfer.'),
            controlAffinity: ListTileControlAffinity.leading,
          ),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Record payment')),
        ],
      )),
    );
    if (result != true) return;
    final parsed = double.tryParse(amount.text.replaceAll(',', '').trim());
    if (parsed == null || parsed <= 0 || reference.text.trim().isEmpty || !verified) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a valid amount and reference, then confirm the transfer was verified.')));
      return;
    }
    try {
      await widget.api.recordSalePayment(widget.saleId, amount: parsed, transactionReference: reference.text.trim(), sessionId: session.text.trim(), verificationConfirmed: verified);
      await load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Verified payment recorded.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    }
  }

  Future<void> voidPayment(Map<String, dynamic> payment) async {
    if (!widget.isAdmin || payment['voided_at'] != null) return;
    final reason = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Void this payment?'),
        content: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('NGN ${payment['amount']} • Ref: ${payment['transaction_reference'] ?? '—'}'),
            const SizedBox(height: 8),
            const Text('Only continue if this payment was recorded by mistake and the money was not received. The original record remains in the audit history.'),
            const SizedBox(height: 12),
            TextField(controller: reason, minLines: 2, maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Correction reason',
                hintText: 'Duplicate entry; only one transfer was received.',
                border: OutlineInputBorder(),
              )),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(dialogContext).colorScheme.error),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Void payment'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (reason.text.trim().length < 10) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a reason of at least 10 characters.')),
      );
      return;
    }
    try {
      await widget.api.voidSalePayment(widget.saleId, payment['id'] as int, reason: reason.text.trim());
      await load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Payment voided. The balance has been recalculated.')),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(userFacingError(e))),
      );
    }
  }

  Future<void> shareReceipt(Map<String, dynamic> payment) async {
    try {
      final id = payment['id'] as int;
      final bytes = await widget.api.paymentReceipt(widget.saleId, id);
      await Share.shareXFiles([XFile.fromData(bytes, mimeType: 'image/png', name: 'payment-receipt-$id.png')],
        text: 'Oma payment receipt • Order ${data?['order_id'] ?? widget.saleId} • NGN ${payment['amount']}');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final payments = (data?['payments'] as List?) ?? const [];
    final activePaymentCount = payments.where((raw) {
      final payment = Map<String, dynamic>.from(raw as Map);
      return payment['voided_at'] == null;
    }).length;
    final totalAmount = (data?['total'] as num?)?.toDouble() ?? 0;
    final paidAmount = (data?['amount_paid'] as num?)?.toDouble() ?? 0;
    final paymentProgress = totalAmount <= 0 ? 0.0 : (paidAmount / totalAmount).clamp(0.0, 1.0).toDouble();
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Pay Small Small'), actions: [IconButton(onPressed: load, icon: const Icon(Icons.refresh))]),
      floatingActionButton: data != null &&
              (data!['outstanding'] as num? ?? 0) > 0 &&
              activePaymentCount < 3
          ? FloatingActionButton.extended(onPressed: addPayment, icon: const Icon(Icons.add), label: const Text('Record payment'))
          : null,
      body: busy ? const Center(child: BrandLoader()) : error != null ? Center(child: Text(error!)) : RefreshIndicator(
        onRefresh: load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 90), children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [scheme.primary, scheme.primary.withValues(alpha: .84)],
              ),
              borderRadius: BorderRadius.circular(23),
              boxShadow: [BoxShadow(color: scheme.primary.withValues(alpha: .15), blurRadius: 20, offset: const Offset(0, 8))],
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.account_balance_wallet_rounded, color: Colors.white, size: 22),
                const SizedBox(width: 9),
                const Expanded(child: Text('PAY SMALL SMALL', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.1))),
                Text('Order ${data?['order_id'] ?? widget.saleId}', style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: 18),
              const Text('Outstanding balance', style: TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(_money(data?['outstanding']), style: const TextStyle(color: Colors.white, fontSize: 29, fontWeight: FontWeight.w900, letterSpacing: -.8)),
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: LinearProgressIndicator(value: paymentProgress, minHeight: 7, backgroundColor: Colors.white.withValues(alpha: .2), color: Colors.white),
              ),
              const SizedBox(height: 8),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text('${(paymentProgress * 100).round()}% paid', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
                Text('${_money(data?['amount_paid'])} of ${_money(data?['total'])}', style: const TextStyle(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.w600)),
              ]),
              const SizedBox(height: 17),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: scheme.surfaceContainerLowest, borderRadius: BorderRadius.circular(15)),
                child: Column(children: [
                  _summary('Product total', data?['total']),
                  _summary('Payments received', data?['amount_paid']),
                  _summary('Outstanding product balance', data?['outstanding']),
                  Text('Shipping is separate and is not included in this balance.', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 10)),
                  if (data?['minimum_first_payment'] != null)
                    _summary('Minimum first payment', data?['minimum_first_payment']),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          Text('Payment history', style: Theme.of(context).textTheme.titleMedium),
          if (payments.isEmpty) const Padding(padding: EdgeInsets.all(18), child: Text('No payments recorded yet.')),
          ...payments.map((raw) {
            final p = Map<String, dynamic>.from(raw as Map);
            final isVoided = p['voided_at'] != null;
            return Card(
              child: ListTile(
                leading: Icon(isVoided ? Icons.block_rounded : Icons.verified_outlined,
                  color: isVoided ? scheme.error : scheme.primary),
                title: Text(
                  'NGN ${(p['amount'] as num?)?.toStringAsFixed(2) ?? p['amount']}',
                  style: TextStyle(decoration: isVoided ? TextDecoration.lineThrough : null),
                ),
                subtitle: Text(
                  'Ref: ${p['transaction_reference'] ?? '—'}'
                  '\n${p['received_at']} • Verified by ${p['verified_by'] ?? 'system'}'
                  '${p['session_id'] == null ? '' : '\nSession: ${p['session_id']}'}'
                  '${isVoided ? '\nVOIDED: ${p['void_reason'] ?? 'Admin correction'}' : ''}',
                ),
                isThreeLine: true,
                trailing: Wrap(
                  spacing: 0,
                  children: [
                    if (!isVoided)
                      IconButton(tooltip: 'Share payment receipt',
                        onPressed: () => shareReceipt(p), icon: const Icon(Icons.share_outlined)),
                    if (widget.isAdmin && !isVoided)
                      IconButton(tooltip: 'Void duplicate payment',
                        onPressed: () => voidPayment(p),
                        icon: Icon(Icons.remove_circle_outline, color: scheme.error)),
                  ],
                ),
              ),
            );
          }),
        ]),
      ),
    );
  }

  Widget _summary(String label, dynamic value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Expanded(child: Text(label)),
      Text('NGN ${(value as num?)?.toStringAsFixed(2) ?? value ?? '0.00'}', style: const TextStyle(fontWeight: FontWeight.w700)),
    ]),
  );
}



class FulfilmentCentrePage extends StatefulWidget {
  const FulfilmentCentrePage({
    super.key, required this.api, required this.repo, this.isAdmin = false,
  });
  final ApiClient api;
  final SyncRepository repo;
  final bool isAdmin;
  @override
  State<FulfilmentCentrePage> createState() => _FulfilmentCentrePageState();
}

class _FulfilmentCentrePageState extends State<FulfilmentCentrePage> {
  List<dynamic> batches = [];
  List<dynamic> sales = [];
  List<dynamic> deliveries = [];
  List<dynamic> readySales = [];
  bool busy = true;
  String? error;
  String query = '';
  String filter = 'All';
  String statusFilter = 'Any status';

  @override
  void initState() { super.initState(); load(); }

  Future<void> load() async {
    if (mounted) setState(() { busy = true; error = null; });
    try {
      final results = await Future.wait([
        widget.api.batches(), widget.api.sales(),
        widget.api.deliveries(), widget.api.readyDeliveries(),
      ]);
      batches = List<dynamic>.from(results[0]);
      sales = List<dynamic>.from(results[1]);
      deliveries = List<dynamic>.from(results[2]);
      readySales = List<dynamic>.from(results[3]);
      await widget.repo.local.cacheFulfilmentSnapshots(batches: batches, deliveries: deliveries);
      await widget.repo.local.cacheSalesSnapshot(sales);
    } catch (e) {
      batches = await widget.repo.local.cachedBatches();
      deliveries = await widget.repo.local.cachedDeliveries();
      sales = await widget.repo.local.cachedSales();
      readySales = sales.where((sale) =>
        (sale['shipping_payment_settled'] == true || sale['sale_type'] == 'stock') &&
        sale['delivery_id'] == null && sale['order_status'] != 'Cancelled'
      ).toList();
      error = batches.isNotEmpty || sales.isNotEmpty || deliveries.isNotEmpty
          ? 'Offline view — showing the last saved fulfilment snapshot.'
          : userFacingError(e);
    }
    if (mounted) setState(() => busy = false);
  }

  void open(Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  bool matches(dynamic row, List<String> fields) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return fields.any((field) => (row[field]?.toString() ?? '').toLowerCase().contains(q));
  }

  bool matchesStatus(dynamic row, String kind) {
    switch (statusFilter) {
      case 'In transit':
        return kind == 'batch' && row['status'] == 'In Transit';
      case 'Awaiting payment':
        return kind == 'batch' && row['status'] == 'Arrived - Awaiting Shipping Payment';
      case 'Ready to dispatch':
        return kind == 'order' &&
            (row['shipping_payment_settled'] == true || row['sale_type'] == 'stock') &&
            row['delivery_id'] == null && row['order_status'] != 'Cancelled';
      case 'Out for delivery':
        return kind == 'delivery' && row['status'] == 'Out for Delivery';
      case 'Delivered':
        return kind == 'delivery' && row['status'] == 'Delivered';
      case 'Returned':
        return kind == 'delivery' && row['status'] == 'Returned';
      default:
        return true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final inTransit = batches.where((b) => b['status'] == 'In Transit').length;
    final awaitingPayment = batches.where((b) => b['status'] == 'Arrived - Awaiting Shipping Payment').length;
    final outForDelivery = deliveries.where((d) => d['status'] == 'Out for Delivery').length;
    final delivered = deliveries.where((d) => d['status'] == 'Delivered').length;
    final filteredBatches = batches.where((b) =>
      (filter == 'All' || filter == 'Batches') && matchesStatus(b, 'batch') && matches(b, ['name', 'status', 'transport_mode'])).toList();
    final filteredSales = sales.where((s) =>
      (filter == 'All' || filter == 'Orders') && matchesStatus(s, 'order') && matches(s, ['order_id', 'customer_name', 'customer_phone', 'journey_label', 'order_status'])).toList();
    final filteredDeliveries = deliveries.where((d) =>
      (filter == 'All' || filter == 'Deliveries') && matchesStatus(d, 'delivery') && matches(d, ['method', 'status', 'courier_name', 'courier_phone', 'delivery_address'])).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Fulfilment Centre'),
        actions: [IconButton(onPressed: load, icon: const Icon(Icons.refresh_rounded))]),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
          children: [
            Container(
              padding: const EdgeInsets.all(19),
              decoration: BoxDecoration(
                gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                  colors: [Color(0xFF102B23), Color(0xFF17654B), Color(0xFF214B3A)]),
                borderRadius: BorderRadius.circular(23)),
              child: const Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('FULFILMENT OPERATIONS', style: TextStyle(color: Color(0xFFBCE8D5),
                    fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
                  SizedBox(height: 7),
                  Text('Every order, one view', style: TextStyle(color: Colors.white,
                    fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: -.5)),
                  SizedBox(height: 5),
                  Text('Track inbound shipments, order progress and customer deliveries.',
                    style: TextStyle(color: Colors.white70, fontSize: 11, height: 1.4)),
                ])),
                Icon(Icons.hub_rounded, color: Color(0xFFFFA17B), size: 38),
              ]),
            ),
            if (error != null) Padding(padding: const EdgeInsets.only(top: 10),
              child: Text(error!, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11))),
            if (busy && batches.isEmpty && sales.isEmpty && deliveries.isEmpty)
              const Padding(padding: EdgeInsets.all(42), child: Center(child: BrandLoader()))
            else ...[
              const SizedBox(height: 13),
              GridView.count(
                crossAxisCount: 2, shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 9, crossAxisSpacing: 9, childAspectRatio: 2.1,
                children: [
                  _fulfilmentMetric(context, 'In transit', inTransit, Icons.flight_takeoff_rounded),
                  _fulfilmentMetric(context, 'Awaiting payment', awaitingPayment, Icons.payments_outlined),
                  _fulfilmentMetric(context, 'Ready to dispatch', readySales.length, Icons.inventory_2_outlined),
                  _fulfilmentMetric(context, 'Out for delivery', outForDelivery, Icons.delivery_dining_rounded),
                ]),
              const SizedBox(height: 14),
              TextField(
                onChanged: (value) => setState(() => query = value),
                decoration: InputDecoration(
                  hintText: 'Search order, customer, batch or courier',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: query.isEmpty ? null : IconButton(
                    onPressed: () => setState(() => query = ''),
                    icon: const Icon(Icons.close_rounded)),
                  filled: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none)),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: ['All', 'Batches', 'Orders', 'Deliveries'].map((tab) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 7),
                      child: ChoiceChip(
                        label: Text(tab),
                        selected: filter == tab,
                        onSelected: (_) => setState(() => filter = tab),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    'Any status', 'In transit', 'Awaiting payment',
                    'Ready to dispatch', 'Out for delivery', 'Delivered', 'Returned',
                  ].map((status) => Padding(
                    padding: const EdgeInsets.only(right: 7),
                    child: ChoiceChip(
                      label: Text(status),
                      selected: statusFilter == status,
                      onSelected: (_) => setState(() => statusFilter = status),
                    ),
                  )).toList(),
                ),
              ),
              const SizedBox(height: 10),
              if (filteredBatches.isNotEmpty) ...[
                _fulfilmentSectionTitle('Shipment batches', filteredBatches.length),
                ...filteredBatches.take(8).map((b) => ListTile(
                  leading: const Icon(Icons.local_shipping_outlined),
                  title: Text(b['name']?.toString() ?? 'Shipment batch',
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text((b['status']?.toString() ?? 'Unknown') + ' • ' +
                    (b['transport_mode']?.toString() ?? 'Transport')),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => open(BatchesPage(api: widget.api, repo: widget.repo, isAdmin: widget.isAdmin)))),
              ],
              if (filteredSales.isNotEmpty) ...[
                _fulfilmentSectionTitle('Order journey', filteredSales.length),
                ...filteredSales.take(8).map((s) => ListTile(
                  leading: const Icon(Icons.timeline_rounded),
                  title: Text((s['order_id']?.toString() ?? 'Order') + ' • ' +
                    (s['customer_name']?.toString() ?? ''),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text(s['journey_label']?.toString() ?? s['order_status']?.toString() ?? 'Confirmed'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => open(JourneyPage(api: widget.api, local: widget.repo.local)))),
              ],
              if (filteredDeliveries.isNotEmpty) ...[
                _fulfilmentSectionTitle('Deliveries', filteredDeliveries.length),
                ...filteredDeliveries.take(8).map((d) => ListTile(
                  leading: const Icon(Icons.delivery_dining_rounded),
                  title: Text('Delivery #' + d['id'].toString() + ' • ' + (d['method']?.toString() ?? ''),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text((d['status']?.toString() ?? 'Pending') + ' • ' +
                    (d['courier_name']?.toString() ?? 'Courier not assigned')),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => open(DeliveriesPage(api: widget.api, repo: widget.repo)))),
              ],
              if (filteredBatches.isEmpty && filteredSales.isEmpty && filteredDeliveries.isEmpty)
                const Padding(padding: EdgeInsets.all(28),
                  child: Center(child: Text('No fulfilment records match this search.'))),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(child: OutlinedButton.icon(
                  onPressed: () => open(BatchesPage(api: widget.api, repo: widget.repo, isAdmin: widget.isAdmin)),
                  icon: const Icon(Icons.inventory_2_outlined), label: const Text('Batches'))),
                const SizedBox(width: 8),
                Expanded(child: OutlinedButton.icon(
                  onPressed: () => open(JourneyPage(api: widget.api, local: widget.repo.local)),
                  icon: const Icon(Icons.timeline_rounded), label: const Text('Journey'))),
                const SizedBox(width: 8),
                Expanded(child: OutlinedButton.icon(
                  onPressed: () => open(DeliveriesPage(api: widget.api, repo: widget.repo)),
                  icon: const Icon(Icons.delivery_dining_rounded), label: const Text('Deliveries'))),
              ]),
              const SizedBox(height: 4),
              Text(delivered.toString() + ' deliveries completed • ' +
                readySales.length.toString() + ' orders waiting for delivery',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11)),
            ],
          ],
        ),
      ),
    );
  }
}

Widget _fulfilmentMetric(BuildContext context, String label, int value, IconData icon) {
  final scheme = Theme.of(context).colorScheme;
  return Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(color: scheme.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(17), border: Border.all(color: scheme.outlineVariant)),
    child: Row(children: [
      Icon(icon, color: scheme.primary, size: 20),
      const SizedBox(width: 9),
      Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value.toString(), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
        ])),
    ]),
  );
}

Widget _fulfilmentSectionTitle(String title, int count) => Padding(
  padding: const EdgeInsets.fromLTRB(3, 14, 3, 4),
  child: Row(children: [
    Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15))),
    Text(count.toString(), style: const TextStyle(fontWeight: FontWeight.w800)),
  ]),
);


class BatchesPage extends StatefulWidget {
  const BatchesPage({
    super.key,
    required this.api,
    required this.repo,
    this.isAdmin = false,
  });

  final ApiClient api;
  final SyncRepository repo;
  final bool isAdmin;

  @override
  State<BatchesPage> createState() => _BatchesPageState();
}

class _BatchesPageState extends State<BatchesPage> {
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
      final result = await widget.api.batches();
      await widget.repo.local.cacheFulfilmentSnapshots(batches: result);
      if (!mounted) return;
      setState(() {
        rows = result;
        busy = false;
        loadError = null;
      });
    } catch (error) {
      final cached = await widget.repo.local.cachedBatches();
      if (!mounted) return;
      setState(() {
        rows = cached;
        busy = false;
        loadError = cached.isNotEmpty
            ? 'Connection unavailable. Showing the last saved shipment-batch snapshot.'
            : userFacingError(error);
      });
    }
  }

  Future<void> create() async {
    List<dynamic> allSales;
    try {
      allSales = await widget.api.sales();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
      return;
    }
    if (!mounted) return;
    final available = allSales.where((sale) =>
      sale['id'] is int && sale['batch_id'] == null &&
      sale['order_status'] != 'Cancelled' && !isStockSale(sale) &&
      sale['shipping_payment_settled'] != true && sale['delivery_id'] == null
    ).toList();
    final name = TextEditingController();
    final notes = TextEditingController();
    final selected = <int>{};
    final discountControllers = <int, TextEditingController>{};
    List<Map<String, dynamic>> selectedEligibleLines() {
      final result = <Map<String, dynamic>>[];
      for (final rawSale in available) {
        final sale = Map<String, dynamic>.from(rawSale as Map);
        if (!selected.contains(sale['id'])) continue;
        for (final rawItem in (sale['items'] as List? ?? const [])) {
          final item = Map<String, dynamic>.from(rawItem as Map);
          if (item['shared_space_eligible'] == true) {
            result.add({
              'id': item['id'] as int,
              'product_name': item['product_name'] ?? 'Product',
              'order_id': sale['order_id'] ?? sale['id'],
            });
          }
        }
      }
      return result;
    }
    bool discountsValid() => selectedEligibleLines().every((item) {
      final controller = discountControllers.putIfAbsent(
        item['id'] as int,
        () => TextEditingController(),
      );
      final value = double.tryParse(controller.text.trim());
      return value != null && value >= 10 && value <= 40;
    });
    String mode = 'sea';

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('New shipment batch'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Creating this batch means it has departed. Select its complete sales manifest now; sales cannot be added or removed afterwards.', style: TextStyle(color: Colors.grey)),
                  const SizedBox(height: 14),
                  TextField(
                    controller: name,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: const InputDecoration(labelText: 'Batch name'),
                  ),
                  const SizedBox(height: 14),
                  const Text('Travels by'),
                  const SizedBox(height: 6),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'sea', label: Text('Sea'), icon: Icon(Icons.directions_boat)),
                      ButtonSegment(value: 'air', label: Text('Normal Air'), icon: Icon(Icons.flight)),
                      ButtonSegment(value: 'air_express', label: Text('Express Air'), icon: Icon(Icons.bolt)),
                    ],
                    selected: {mode},
                    onSelectionChanged: (value) => setDialogState(() => mode = value.first),
                  ),
                  const SizedBox(height: 12),
                  TextField(controller: notes, decoration: const InputDecoration(labelText: 'Notes (optional)')),
                  const SizedBox(height: 18),
                  Text('Select sales (${selected.length} selected)', style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  if (available.isEmpty)
                    const Text('No eligible unassigned preorder sales.', style: TextStyle(color: Colors.grey))
                  else
                    Container(
                      constraints: const BoxConstraints(maxHeight: 280),
                      decoration: BoxDecoration(border: Border.all(color: Theme.of(context).dividerColor), borderRadius: BorderRadius.circular(10)),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: available.length,
                        itemBuilder: (_, index) {
                          final sale = Map<String, dynamic>.from(available[index] as Map);
                          final id = sale['id'] as int;
                          return CheckboxListTile(
                            dense: true,
                            value: selected.contains(id),
                            onChanged: (checked) => setDialogState(() {
                              if (checked == true) { selected.add(id); } else { selected.remove(id); }
                            }),
                            title: Text('${sale['order_id'] ?? id} • ${sale['customer_name'] ?? 'Customer'}'),
                            subtitle: Text('${sale['customer_phone'] ?? 'No phone'} • ${sale['customer_state'] ?? 'No state'}'),
                            controlAffinity: ListTileControlAffinity.leading,
                            contentPadding: EdgeInsets.zero,
                          );
                        },
                      ),
                    ),
                  if (selectedEligibleLines().isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const Text('Shared-space discount per eligible product line',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                    const Text('Enter the approved percentage for each eligible line (10%–40%). Other lines remain undiscounted.',
                      style: TextStyle(color: Colors.grey, fontSize: 12)),
                    const SizedBox(height: 8),
                    ...selectedEligibleLines().map((item) {
                      final itemId = item['id'] as int;
                      final controller = discountControllers.putIfAbsent(
                        itemId, () => TextEditingController(),
                      );
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: TextField(
                          controller: controller,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          onChanged: (_) => setDialogState(() {}),
                          decoration: InputDecoration(
                            labelText: '${item['order_id']} • ${item['product_name']} discount',
                            suffixText: '%',
                            helperText: 'Allowed range: 10% to 40%',
                          ),
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: name.text.trim().isNotEmpty && selected.isNotEmpty && discountsValid()
                  ? () => Navigator.pop(dialogContext, true)
                  : null,
              child: Text('Create & lock manifest (${selected.length})'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) {
      for (final controller in discountControllers.values) {
        controller.dispose();
      }
      return;
    }

    final sharedSpaceDiscounts = <String, String>{
      for (final item in selectedEligibleLines())
        '${item['id']}': discountControllers[item['id']]!.text.trim(),
    };
    for (final controller in discountControllers.values) {
      controller.dispose();
    }

    try {
      // A shipment is a server-side departure event: validate and lock the
      // complete manifest online in one transaction rather than queueing
      // separate, race-prone add-sale operations while offline.
      await widget.api.createBatch({
        'operation_id': 'batch-create-${DateTime.now().microsecondsSinceEpoch}',
        'name': name.text.trim(),
        'transport_mode': mode,
        'notes': notes.text.trim(),
        'sale_ids': selected.toList(),
        'shared_space_discounts': sharedSpaceDiscounts,
      });
      await load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Shipment batch created. Its sales manifest is now locked.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    }
  }

  Future<void> manageBatch(Map<String, dynamic> batch) async {
    final allSales = await widget.api.sales();
    if (!mounted) return;
    final saleIds = List<int>.from((batch['sale_ids'] as List? ?? const []).map((x) => x is int ? x : int.parse('${x}')));
    final assigned = allSales.where((sale) => sale['id'] is int && saleIds.contains(sale['id'] as int)).toList();
    final inTransit = batch['status'] == 'In Transit';
    final arrived = batch['status'] == 'Arrived - Awaiting Shipping Payment';
    final createdAt = DateTime.tryParse('${batch['created_at'] ?? ''}')?.toLocal();
    final remindAt = createdAt?.add(const Duration(days: 35));
    final reminderDue = inTransit && remindAt != null && !DateTime.now().isBefore(remindAt);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(sheetContext).size.height * .88,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text('${batch['name'] ?? 'Batch'} • ${batch['status'] ?? ''}', style: Theme.of(sheetContext).textTheme.titleLarge),
              const SizedBox(height: 8),
              Text('This shipment departed when it was created. Its sales manifest is locked; no sales can be added or removed.', style: TextStyle(color: Theme.of(sheetContext).colorScheme.onSurfaceVariant)),
              const SizedBox(height: 14),
              if (inTransit) ...[
                FilledButton.icon(
                  onPressed: reminderDue ? () => notifyBatchPaymentReminders(sheetContext, batch['id'] as int) : null,
                  icon: const Icon(Icons.notifications_active_outlined),
                  label: Text(reminderDue ? 'Remind customers of shipping cost' : remindAt == null ? 'Shipping reminder unavailable' : 'Reminder available ${MaterialLocalizations.of(sheetContext).formatMediumDate(remindAt)}'),
                ),
                const SizedBox(height: 6),
                const Text('The 35-day reminder uses estimated shipping cost and groups matching phone numbers within this batch only.', style: TextStyle(color: Colors.grey, fontSize: 12)),
              ],
              if (arrived) ...[
                FilledButton.icon(
                  onPressed: () => notifyBatchCustomers(sheetContext, batch['id'] as int),
                  icon: const Icon(Icons.chat_outlined),
                  label: const Text('Notify customers of arrival'),
                ),
                const SizedBox(height: 6),
                const Text('Arrival messages use the actual shipping cost calculated for this batch.', style: TextStyle(color: Colors.grey, fontSize: 12)),
              ],
              const Divider(height: 28),
              Text('Sales in this batch (${assigned.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              if (assigned.isEmpty) const Text('No sales are assigned to this batch.')
              else ...assigned.map((raw) {
                final sale = Map<String, dynamic>.from(raw as Map);
                final settled = sale['shipping_payment_settled'] == true;
                final cost = sale['actual_shipping_cost'];
                return Card(child: ListTile(
                  title: Text('${sale['order_id'] ?? sale['id']} • ${sale['customer_name'] ?? 'Customer'}'),
                  subtitle: Text(arrived && cost != null
                    ? 'Volume freight ₦${_money(sale['actual_shipping_volume_cost'])} + weight ₦${_money(sale['actual_shipping_weight_cost'])}'
                      '${(sale['shipping_discount_amount'] as num? ?? 0) > 0 ? ' − shared-space discount ₦${_money(sale['shipping_discount_amount'])}' : ''}'
                      ' = final ₦${_money(cost)} • ${settled ? 'Settled' : 'Pending'}'
                    : '${sale['customer_phone'] ?? 'No phone'} • ${sale['customer_state'] ?? 'No state'}'),
                  trailing: arrived && !settled
                    ? TextButton(onPressed: () => settleFromBatch(sheetContext, sale['id'] as int), child: const Text('Settle'))
                    : settled ? const Icon(Icons.check_circle, color: Colors.green) : null,
                ));
              }),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> arriveBatch(int id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Mark batch as arrived?'),
        content: const Text(
          'This calculates the actual shipping cost for every sale in '
          'this batch using this month\'s rate for the way it travelled '
          '(Sea: CBM × the Sea rate. Air: volumetric kg × the Air rate), '
          'plus each sale\'s weight × the packing rate. '
          'An admin can undo an accidental arrival before any sale is settled.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Confirm arrival'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before marking this shipment batch as arrived.',
    )) return;

    try {
      if (kIsWeb) {
        await widget.api.arriveBatch(id, {});
      } else {
        await widget.repo.queueBatchArrive(id);
        await widget.repo.syncOnce();
      }
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Batch marked arrived — shipping costs calculated.',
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

  Future<void> undoArrival(int id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Undo batch arrival?'),
        content: const Text(
          'This returns every sale in the batch to its travel milestone '
          '(On sea or On air), clears the arrival shipping calculation and '
          'puts the batch back In Transit. It is only allowed before any '
          'sale in the batch has settled shipping or entered a delivery.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Undo arrival'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before undoing a shipment arrival.',
    )) return;

    try {
      await widget.api.undoBatchArrival(id);
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Batch returned to In Transit.')),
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

  Future<void> notifyBatchPaymentReminders(BuildContext context, int batchId) async {
    try {
      final notices = await widget.api.batchPaymentReminders(batchId);
      if (!context.mounted) return;
      if (notices.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No customers with a valid phone number are ready for a reminder.')),
        );
        return;
      }
      await showModalBottomSheet<void>(
        context: context, isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheetContext).size.height * .72,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('Shipping cost reminders', style: Theme.of(sheetContext).textTheme.titleLarge),
                const Text('One WhatsApp reminder per normalized customer phone number in this batch. Each message includes estimated shipping, outstanding product balance and the post-arrival payment deadline.'),
                ...notices.map((raw) {
                  final n = Map<String, dynamic>.from(raw as Map);
                  return Card(child: ListTile(
                    title: Text('${n['customer_name'] ?? 'Customer'}'),
                    subtitle: Text(
                      '${n['piece_count']} pieces • Product balance NGN ${n['product_outstanding']}'
                      '${n['estimated_shipping_volume'] != null && n['estimated_shipping_weight'] != null ? ' • Volume freight NGN ${_money(n['estimated_shipping_volume'])} + weight NGN ${_money(n['estimated_shipping_weight'])}' : ''}'
                      ' • Estimated shipping NGN ${_money(n['estimated_shipping'])}'
                      '${(n['estimated_shipping_discount'] as num? ?? 0) > 0 ? ' • Possible shared-space reduction NGN ${_money(n['estimated_shipping_discount'])}' : ''}'
                      ' • Demurrage NGN ${n['daily_demurrage']}/day from day 6',
                    ),
                    trailing: FilledButton(
                      onPressed: () async {
                        final url = '${n['whatsapp_url'] ?? ''}';
                        if (url.isNotEmpty) await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                      },
                      child: const Text('Remind'),
                    ),
                  ));
                }),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
    }
  }

  Future<void> notifyCustomer(
    BuildContext sheetContext,
    int saleId,
  ) =>
      openArrivalNotice(sheetContext, widget.api, saleId);

  Future<void> notifyBatchCustomers(BuildContext context, int batchId) async {
    try {
      final notices = await widget.api.batchArrivalNotices(batchId);
      if (!context.mounted) return;
      if (notices.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No unsettled customer shipping notices are ready for this batch.')),
        );
        return;
      }
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheetContext).size.height * .7,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                Text('Notify customers', style: Theme.of(sheetContext).textTheme.titleLarge),
                const SizedBox(height: 6),
                const Text(
                  'Sales sharing the same phone number are merged into one WhatsApp message. Each message uses the shipping cost already calculated when this batch arrived.',
                  style: TextStyle(color: Colors.grey),
                ),
                const SizedBox(height: 12),
                ...notices.map((raw) {
                  final notice = Map<String, dynamic>.from(raw as Map);
                  final count = notice['sale_count'] ?? 0;
                  final total = notice['total_shipping'];
                  return Card(
                    child: ListTile(
                      title: Text('${notice['customer_name'] ?? 'Customer'}'),
                      subtitle: Text(
                        '$count sale${count == 1 ? '' : 's'} • Shipping NGN ${total is num ? total.toStringAsFixed(2) : total}',
                      ),
                      trailing: FilledButton(
                        onPressed: () async {
                          final url = '${notice['whatsapp_url'] ?? ''}';
                          if (url.isEmpty) return;
                          final opened = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                          if (!opened && sheetContext.mounted) {
                            ScaffoldMessenger.of(sheetContext).showSnackBar(
                              const SnackBar(content: Text('Could not open WhatsApp on this device.')),
                            );
                          }
                        },
                        child: const Text('Notify'),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
      }
    }
  }

  Future<void> settleFromBatch(
    BuildContext sheetContext,
    int saleId,
  ) async {
    if (!await BiometricGuard.require(
      sheetContext,
      reason: 'Verify your identity before settling this shipping payment.',
    )) return;

    try {
      if (kIsWeb) {
        await widget.api.settleShipping(saleId, {});
      } else {
        await widget.repo.queueSettleShipping(saleId);
        await widget.repo.syncOnce();
      }
      if (sheetContext.mounted) {
        Navigator.pop(sheetContext);
      }
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Shipping settled — sale is now ready for delivery.',
            ),
          ),
        );
      }
    } catch (e) {
      if (sheetContext.mounted) {
        ScaffoldMessenger.of(sheetContext).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Shipment batches'),
        actions: [
          IconButton(
            onPressed: create,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: busy
            ? ListView(
                children: const [
                  SizedBox(height: 160),
                  Center(child: BrandLoader()),
                ],
              )
            : loadError != null
                ? ListView(
                    padding: const EdgeInsets.all(24),
                    children: [
                      const SizedBox(height: 100),
                      const Icon(Icons.cloud_off_rounded, size: 42),
                      const SizedBox(height: 12),
                      const Center(child: Text('Shipment batches could not be loaded',
                        style: TextStyle(fontWeight: FontWeight.w800))),
                      const SizedBox(height: 8),
                      Center(child: Text(loadError!, textAlign: TextAlign.center)),
                      const SizedBox(height: 14),
                      Center(child: FilledButton.icon(
                        onPressed: load,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Try again'),
                      )),
                    ],
                  )
                : rows.isEmpty
            ? ListView(
                children: const [
                  SizedBox(height: 160),
                  Center(
                    child: Text('No shipment batches.'),
                  ),
                ],
              )
            : ListView.builder(
                padding: const EdgeInsets.only(top: 8, bottom: 24),
                itemCount: rows.length + 1,
                itemBuilder: (_, index) {
                  if (index == 0) {
                    return Container(
                      margin: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                      padding: const EdgeInsets.fromLTRB(18, 17, 18, 18),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF073B2C), Color(0xFF087653)],
                        ),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('GLOBAL FULFILMENT',
                                  style: TextStyle(color: Color(0xFFBCE8D5),
                                    fontSize: 9, fontWeight: FontWeight.w900,
                                    letterSpacing: 1.2)),
                                SizedBox(height: 7),
                                Text('Shipment control',
                                  style: TextStyle(color: Colors.white,
                                    fontSize: 22, fontWeight: FontWeight.w900,
                                    letterSpacing: -.6)),
                                SizedBox(height: 4),
                                Text('Track departures, manifests and arrivals.',
                                  style: TextStyle(color: Colors.white70, fontSize: 11)),
                              ],
                            ),
                          ),
                          const Icon(Icons.public_rounded,
                            color: Color(0xFFFFA17B), size: 39),
                        ],
                      ),
                    );
                  }
                  final batch =
                      Map<String, dynamic>.from(
                    rows[index - 1] as Map,
                  );

                  final saleCount =
                      (batch['sale_ids'] as List?)
                              ?.length ??
                          0;

                  final scheme = Theme.of(context).colorScheme;
                  final isAir = batch['transport_mode'] == 'air' || batch['transport_mode'] == 'air_express';
                  final status = '${batch['status'] ?? 'Unknown status'}';
                  return Card(
                    margin: const EdgeInsets.fromLTRB(12, 5, 12, 5),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => manageBatch(batch),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 13, 6, 13),
                        child: Row(children: [
                          Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              color: (isAir ? scheme.primary : scheme.secondary).withValues(alpha: .12),
                              borderRadius: BorderRadius.circular(15),
                            ),
                            child: Icon(isAir ? Icons.flight_rounded : Icons.directions_boat_rounded,
                              color: isAir ? scheme.primary : scheme.secondary, size: 23),
                          ),
                          const SizedBox(width: 13),
                          Expanded(child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${batch['name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                              const SizedBox(height: 5),
                              Wrap(spacing: 6, runSpacing: 5, crossAxisAlignment: WrapCrossAlignment.center, children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(20)),
                                  child: Text(batch['transport_mode'] == 'air_express' ? 'EXPRESS AIR' : (isAir ? 'NORMAL AIR' : 'SEA'), style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: scheme.onSurfaceVariant)),
                                ),
                                Text(status, style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600)),
                                Text('• $saleCount sales', style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
                              ]),
                            ],
                          )),
                          PopupMenuButton<String>(
                        onSelected: (value) async {
                          if (value == 'remind') {
                            await notifyBatchPaymentReminders(context, batch['id'] as int);
                          } else if (value == 'arrive' && widget.isAdmin) {
                            await arriveBatch(batch['id'] as int);
                          } else if (value == 'notify' && widget.isAdmin) {
                            await notifyBatchCustomers(context, batch['id'] as int);
                          } else if (value == 'undo' && widget.isAdmin) {
                            await undoArrival(batch['id'] as int);
                          }
                        },
                        itemBuilder: (_) => [
                          if (batch['status'] == 'In Transit' && batch['created_at'] != null &&
                              DateTime.now().difference(DateTime.tryParse('${batch['created_at']}') ?? DateTime.now()).inDays >= 35)
                            const PopupMenuItem(value: 'remind', child: Text('Remind customers of shipping cost')),
                          if (widget.isAdmin && batch['status'] == 'In Transit')
                            const PopupMenuItem(value: 'arrive', child: Text('Mark arrived')),
                          if (widget.isAdmin && batch['status'] == 'Arrived - Awaiting Shipping Payment')
                            const PopupMenuItem(value: 'notify', child: Text('Notify customers on WhatsApp')),
                          if (widget.isAdmin && batch['status'] == 'Arrived - Awaiting Shipping Payment')
                            const PopupMenuItem(value: 'undo', child: Text('Undo arrival')),
                        ],
                      ),
                    ]),
                  ),
                ),
              );
                },
              ),
      ),
    );
  }
}

class DeliveriesPage extends StatefulWidget {
  const DeliveriesPage({
    super.key,
    required this.api,
    required this.repo,
  });

  final ApiClient api;
  final SyncRepository repo;

  @override
  State<DeliveriesPage> createState() =>
      _DeliveriesPageState();
}

class _DeliveriesPageState
    extends State<DeliveriesPage> {
  List<dynamic> rows = [];
  List<dynamic> readySales = [];
  // Groups of ready sales that could share one courier bag (same phone,
  // name, city or state). Suggestions only.
  List<dynamic> groups = [];
  String? loadError;
  bool busy = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final results = await Future.wait([
        widget.api.deliveries(),
        widget.api.readyDeliveries(),
      ]);

      rows = List<dynamic>.from(results[0]);
      readySales = List<dynamic>.from(results[1]);
      await widget.repo.local.cacheFulfilmentSnapshots(deliveries: rows);
      await widget.repo.local.cacheSalesSnapshot(readySales);
      loadError = null;
    } catch (e) {
      rows = await widget.repo.local.cachedDeliveries();
      final cachedSales = await widget.repo.local.cachedSales();
      readySales = cachedSales.where((sale) =>
        (sale['shipping_payment_settled'] == true || sale['sale_type'] == 'stock') &&
        sale['delivery_id'] == null && sale['order_status'] != 'Cancelled'
      ).toList();
      loadError = rows.isNotEmpty || cachedSales.isNotEmpty
          ? 'Connection unavailable. Showing saved fulfilment records; status changes need an internet connection.'
          : userFacingError(e);
    }

    // Suggestions are a bonus: if this fails (e.g. an older server), the
    // page still works exactly as before.
    try {
      groups = await widget.api.deliverySuggestions();
    } catch (_) {
      groups = [];
    }

    if (mounted) {
      setState(() => busy = false);
    }
  }

  Future<void> create() async {
    if (readySales.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No sales are ready for delivery.',
            ),
          ),
        );
      }
      return;
    }

    final selected = <int>{};

    final method = TextEditingController(
      text: 'Dispatch Rider',
    );
    final address = TextEditingController();
    final notes = TextEditingController();

    String describe(dynamic sale) {
      final parts = <String>[
        '${sale['customer_name'] ?? ''}',
        if ('${sale['customer_phone'] ?? ''}'.isNotEmpty)
          '${sale['customer_phone']}',
        if ('${sale['customer_city'] ?? ''}'.isNotEmpty)
          '${sale['customer_city']}',
        if ('${sale['customer_state'] ?? ''}'.isNotEmpty)
          '${sale['customer_state']}',
      ];
      return parts.where((x) => x.isNotEmpty).join(' • ');
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Create delivery'),
              content: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: method,
                        decoration: const InputDecoration(
                          labelText: 'Method',
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: address,
                        decoration: const InputDecoration(
                          labelText: 'Delivery address',
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: notes,
                        decoration: const InputDecoration(
                          labelText: 'Notes',
                        ),
                      ),
                      if (groups.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        const Text(
                          'Could share one courier bag (optional)',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          children: groups.map((g) {
                            final ids = List<int>.from(
                              (g['sale_ids'] as List).map(
                                (x) => x is int ? x : int.parse('$x'),
                              ),
                            );
                            final value = '${g['value'] ?? ''}';
                            return ActionChip(
                              avatar: const Icon(
                                Icons.shopping_bag_outlined,
                                size: 18,
                              ),
                              label: Text(
                                '${g['label']}'
                                '${value.isEmpty ? '' : ': $value'}'
                                ' (${ids.length})',
                              ),
                              onPressed: () {
                                setDialogState(() {
                                  selected
                                    ..clear()
                                    ..addAll(ids);
                                });
                              },
                            );
                          }).toList(),
                        ),
                      ],
                      const SizedBox(height: 8),
                      ...readySales.map(
                        (sale) => CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          value: selected.contains(
                            sale['id'],
                          ),
                          title: Text(
                            '${sale['order_id'] ?? sale['id']}'
                            ' • ${sale['customer_name'] ?? ''}',
                          ),
                          subtitle: Text(describe(sale)),
                          onChanged: (value) {
                            setDialogState(() {
                              final id = sale['id'] as int;

                              if (value == true) {
                                selected.add(id);
                              } else {
                                selected.remove(id);
                              }
                            });
                          },
                        ),
                      ),
                      if (selected.length > 1)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            '${selected.length} orders will go in one '
                            'courier bag with one label.',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () =>
                      Navigator.pop(dialogContext, false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: selected.isEmpty
                      ? null
                      : () => Navigator.pop(
                            dialogContext,
                            true,
                          ),
                  child: Text(
                    selected.length > 1 ? 'Create bag' : 'Create',
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    if (ok != true) return;

    try {
      Map<String, dynamic> created = {};
      if (kIsWeb) {
        created = await widget.api.createDelivery({
          'sale_ids': selected.toList(),
          'method': method.text.trim(),
          'delivery_address': address.text.trim(),
          'notes': notes.text.trim(),
        });
      } else {
        await widget.repo.queueCreateDelivery(
          saleIds: selected.toList(),
          method: method.text.trim(),
          address: address.text.trim(),
          notes: notes.text.trim(),
        );
        await widget.repo.syncOnce();
      }

      await load();

      // A consolidated bag needs its own label — go straight to it.
      final newId = created['id'];
      if (selected.length > 1 && newId is int && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Courier bag created for ${selected.length} orders. '
              'Add its label details next.',
            ),
          ),
        );
        await labelData(newId);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> labelData(int id) async {
    final weight = TextEditingController();
    final dimensions = TextEditingController();
    final remarks = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Label package data'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: weight,
                keyboardType:
                    const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Weight kg',
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: dimensions,
                decoration: const InputDecoration(
                  labelText: 'Dimensions',
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: remarks,
                decoration: const InputDecoration(
                  labelText: 'Remarks',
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

    final parsedWeight =
        double.tryParse(weight.text.trim());

    if (parsedWeight == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Enter a valid package weight.',
            ),
          ),
        );
      }
      return;
    }

    try {
      await widget.api.saveLabelData(
        id,
        {
          'package_weight_kg': parsedWeight,
          'package_dimensions':
              dimensions.text.trim(),
          'remarks': remarks.text.trim(),
        },
      );

      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> sharePdf(int id) async {
    try {
      final Uint8List bytes =
          await widget.api.labelPdf(id);

      await Share.shareXFiles(
        [
          XFile.fromData(
            bytes,
            mimeType: 'application/pdf',
            name: 'label-$id.pdf',
          ),
        ],
        text: 'Delivery label #$id',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> printPdf(int id) async {
    try {
      final Uint8List bytes =
          await widget.api.labelPdf(id);

      // Printing.layoutPdf opens the platform's native print dialog (and a
      // PDF preview first, on most platforms) — works the same way on
      // Android, iOS, desktop and web, with no per-platform code needed here.
      await Printing.layoutPdf(
        name: 'label-$id.pdf',
        onLayout: (_) async => bytes,
      );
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
        title: const Text('Deliveries'),
        actions: [
          IconButton(
            onPressed: create,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: busy
            ? ListView(
                children: const [
                  SizedBox(height: 160),
                  Center(child: BrandLoader()),
                ],
              )
            : ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Container(
              margin: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              padding: const EdgeInsets.fromLTRB(18, 17, 18, 18),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('LAST-MILE OPERATIONS',
                          style: TextStyle(color: Theme.of(context).colorScheme.primary,
                            fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
                        const SizedBox(height: 7),
                        Text('Delivery command',
                          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w900, letterSpacing: -.65)),
                        const SizedBox(height: 4),
                        Text('Prepare, dispatch and follow every parcel.',
                          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant,
                            fontSize: 11)),
                      ],
                    ),
                  ),
                  const Icon(Icons.local_shipping_rounded, color: Color(0xFFFC4300), size: 37),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
              child: Row(children: [
                Expanded(child: _deliveryMetric(context, 'Ready orders', readySales.length.toString(), Icons.inventory_2_outlined)),
                const SizedBox(width: 9),
                Expanded(child: _deliveryMetric(context, 'Active parcels', rows.length.toString(), Icons.local_shipping_outlined)),
              ]),
            ),
            if (loadError != null)
              Card(
                margin: const EdgeInsets.all(12),
                color: Theme.of(context).colorScheme.errorContainer,
                child: ListTile(
                  leading: const Icon(Icons.error_outline),
                  title: const Text('Could not load deliveries'),
                  subtitle: Text(loadError!),
                  trailing: TextButton(
                    onPressed: load,
                    child: const Text('Try Again'),
                  ),
                ),
              ),
            if (readySales.isNotEmpty)
              Card(
                margin: const EdgeInsets.all(12),
                color: Theme.of(context)
                    .colorScheme
                    .secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment
                            .spaceBetween,
                        children: [
                          Text(
                            'Ready for delivery (${readySales.length})',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          FilledButton.icon(
                            onPressed: create,
                            icon: const Icon(
                              Icons.local_shipping,
                            ),
                            label: const Text(
                              'Create delivery',
                            ),
                          ),
                        ],
                      ),
                      if (groups.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '${groups.length} group(s) of orders could share '
                            'a courier bag — tap Create delivery to see them.',
                          ),
                        ),
                      const SizedBox(height: 8),
                      ...readySales.map(
                        (sale) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '${sale['order_id'] ?? sale['id']}'
                            ' • ${sale['customer_name'] ?? ''}',
                          ),
                          subtitle: sale[
                                      'actual_shipping_cost'] !=
                                  null
                              ? Text(
                                  'Shipping settled: ₦${(sale['actual_shipping_cost'] as num).toStringAsFixed(2)}',
                                )
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              child: Text(
                'Deliveries',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ),
            if (rows.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(
                  child: Text('No deliveries found.'),
                ),
              )
            else
              ...rows.map((row) {
                final delivery =
                    Map<String, dynamic>.from(row as Map);

                  final count =
                      (delivery['sale_ids'] as List?)
                              ?.length ??
                          0;

                  return Card(
                    child: ListTile(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => DeliveryDetailPage(
                            api: widget.api,
                            repo: widget.repo,
                            delivery: delivery,
                          ),
                        ),
                      ).then((_) => load()),
                      title: Text(
                        'Delivery #${delivery['id']}'
                        ' • ${delivery['method'] ?? ''}',
                      ),
                      subtitle: Text(
                        '${delivery['status'] ?? ''}'
                        ' • $count sale(s)'
                        '${delivery['is_consolidated'] == true ? ' • Courier bag' : ''}'
                        '${delivery['is_consolidated'] == true && delivery['consolidation_type'] != null ? ' (same ${delivery['consolidation_type']})' : ''}',
                      ),
                      leading: delivery['is_consolidated'] == true
                          ? const Icon(Icons.shopping_bag)
                          : const Icon(Icons.local_shipping_outlined),
                      trailing:
                          PopupMenuButton<String>(
                        onSelected: (value) async {
                          final id =
                              delivery['id'] as int;

                          if (value == 'label') {
                            await labelData(id);
                            return;
                          }

                          if (value == 'pdf') {
                            await sharePdf(id);
                            return;
                          }

                          if (value == 'print') {
                            await printPdf(id);
                            return;
                          }

                          // Status changes are handled on the detail page so
                          // courier/recipient/proof details are captured together.
                          return;
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'label',
                            child: Text(
                              'Enter label data',
                            ),
                          ),
                          PopupMenuItem(
                            value: 'print',
                            child: Text(
                              'Print label',
                            ),
                          ),
                          PopupMenuItem(
                            value: 'pdf',
                            child: Text(
                              'Download / share label PDF',
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
            ],
          ),
      ),
    );
  }
}

Widget _deliveryMetric(BuildContext context, String label, String value, IconData icon) {
  final scheme = Theme.of(context).colorScheme;
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
    decoration: BoxDecoration(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: scheme.outlineVariant),
    ),
    child: Row(children: [
      Icon(icon, size: 19, color: scheme.primary),
      const SizedBox(width: 9),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: scheme.onSurface)),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600)),
      ])),
    ]),
  );
}

class DeliveryDetailPage extends StatefulWidget {
  const DeliveryDetailPage({
    super.key,
    required this.api,
    required this.repo,
    required this.delivery,
  });

  final ApiClient api;
  final SyncRepository repo;
  final Map<String, dynamic> delivery;

  @override
  State<DeliveryDetailPage> createState() =>
      _DeliveryDetailPageState();
}

class _DeliveryDetailPageState
    extends State<DeliveryDetailPage> {
  late Map<String, dynamic> delivery;
  List<Map<String, dynamic>> sales = [];
  bool loading = true;
  String? error;

  int get id => delivery['id'] as int;

  @override
  void initState() {
    super.initState();
    delivery = Map<String, dynamic>.from(widget.delivery);
    load();
  }

  Future<void> load() async {
    try {
      final results = await Future.wait([
        widget.api.deliveries(),
        widget.api.sales(),
      ]);

      final fresh = results[0]
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .where((d) => d['id'] == id);
      if (fresh.isNotEmpty) delivery = fresh.first;

      final ids = ((delivery['sale_ids'] as List?) ?? []).toSet();
      sales = results[1]
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .where((s) => ids.contains(s['id']))
          .toList();
      error = null;
    } catch (e) {
      final cachedDeliveries = await widget.repo.local.cachedDeliveries();
      final saved = cachedDeliveries.where((row) => row['id'] == id);
      if (saved.isNotEmpty) delivery = saved.first;
      final cachedSales = await widget.repo.local.cachedSales();
      final ids = ((delivery['sale_ids'] as List?) ?? []).toSet();
      sales = cachedSales.where((sale) => ids.contains(sale['id']))
          .map((sale) => Map<String, dynamic>.from(sale)).toList();
      error = sales.isNotEmpty || saved.isNotEmpty
          ? 'Offline view — showing saved parcel and order information. Updates require internet.'
          : userFacingError(e);
    }

    if (mounted) setState(() => loading = false);
  }

  void _snack(Object e) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(userFacingError(e))),
    );
  }

  Future<void> setStatus(String status) async {
    final courierName = TextEditingController(text: delivery['courier_name']?.toString() ?? '');
    final courierPhone = TextEditingController(text: delivery['courier_phone']?.toString() ?? '');
    final recipientName = TextEditingController(text: delivery['recipient_name']?.toString() ?? '');
    final proofReference = TextEditingController(text: delivery['proof_reference']?.toString() ?? '');
    final failureReason = TextEditingController(text: delivery['failure_reason']?.toString() ?? '');
    final needsDetails = status == 'Out for Delivery' || status == 'Delivered' || status == 'Returned';
    Map<String, dynamic> fields = {};
    if (needsDetails) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(status == 'Out for Delivery'
              ? 'Dispatch hand-off'
              : status == 'Delivered' ? 'Delivery confirmation' : 'Return details'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (status == 'Out for Delivery') ...[
              TextField(controller: courierName, decoration: const InputDecoration(labelText: 'Courier / rider name')),
              const SizedBox(height: 10),
              TextField(controller: courierPhone, keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Courier phone')),
            ],
            if (status == 'Delivered') ...[
              TextField(controller: recipientName, decoration: const InputDecoration(labelText: 'Received by')),
              const SizedBox(height: 10),
              TextField(controller: proofReference, decoration: const InputDecoration(labelText: 'Proof reference / OTP / photo reference')),
            ],
            if (status == 'Returned')
              TextField(controller: failureReason, maxLines: 3,
                decoration: const InputDecoration(labelText: 'Reason for failed delivery / return')),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Continue')),
          ],
        ),
      );
      if (ok != true) return;
      fields = {
        if (status == 'Out for Delivery') 'courier_name': courierName.text.trim(),
        if (status == 'Out for Delivery') 'courier_phone': courierPhone.text.trim(),
        if (status == 'Delivered') 'recipient_name': recipientName.text.trim(),
        if (status == 'Delivered') 'proof_reference': proofReference.text.trim(),
        if (status == 'Returned') 'failure_reason': failureReason.text.trim(),
      };
    }
    try {
      if (kIsWeb) {
        await widget.api.updateDeliveryStatus(id, {'status': status, ...fields});
      } else {
        await widget.repo.queueDeliveryStatus(id, status, fields: fields);
        await widget.repo.syncOnce();
      }
      await load();
    } catch (e) {
      _snack(e);
    }
  }

  bool get _hasPackageDetails =>
      delivery['package_weight_kg'] != null &&
      '${delivery['package_dimensions'] ?? ''}'.trim().isNotEmpty;

  /// Weight + dimensions are required before a label can be generated
  /// (same rule as the website). Returns true once they are saved.
  Future<bool> enterPackageDetails() async {
    final weight = TextEditingController(
      text: delivery['package_weight_kg'] == null
          ? ''
          : '${delivery['package_weight_kg']}',
    );
    final dimensions = TextEditingController(
      text: '${delivery['package_dimensions'] ?? ''}',
    );
    final remarks = TextEditingController(
      text: '${delivery['remarks'] ?? ''}',
    );

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Package weight & dimensions'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: weight,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Weight (kg)',
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: dimensions,
                decoration: const InputDecoration(
                  labelText: 'Dimensions',
                  hintText: 'e.g. 30 x 20 x 15 cm',
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: remarks,
                decoration: const InputDecoration(
                  labelText: 'Remarks (optional)',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (ok != true) return false;

    final parsedWeight = double.tryParse(weight.text.trim());
    if (parsedWeight == null || parsedWeight <= 0) {
      _snack('Enter a valid package weight (greater than 0).');
      return false;
    }
    if (dimensions.text.trim().isEmpty) {
      _snack('Enter the package dimensions.');
      return false;
    }

    try {
      await widget.api.saveLabelData(id, {
        'package_weight_kg': parsedWeight,
        'package_dimensions': dimensions.text.trim(),
        'remarks': remarks.text.trim(),
      });
      await load();
      return true;
    } catch (e) {
      _snack(e);
      return false;
    }
  }

  Future<void> printLabel() async {
    if (!_hasPackageDetails && !await enterPackageDetails()) return;
    try {
      final Uint8List bytes = await widget.api.labelPdf(id);
      await Printing.layoutPdf(
        name: 'label-$id.pdf',
        onLayout: (_) async => bytes,
      );
    } catch (e) {
      _snack(e);
    }
  }

  Future<void> shareLabel() async {
    if (!_hasPackageDetails && !await enterPackageDetails()) return;
    try {
      final Uint8List bytes = await widget.api.labelPdf(id);
      await Share.shareXFiles(
        [
          XFile.fromData(
            bytes,
            mimeType: 'application/pdf',
            name: 'label-$id.pdf',
          ),
        ],
        text: 'Delivery label #$id',
      );
    } catch (e) {
      _snack(e);
    }
  }

  String _dt(dynamic v) => v == null
      ? '—'
      : '$v'.replaceFirst('T', ' ').split('.').first;

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 130,
              child: Text(
                k,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Expanded(child: Text(v.isEmpty ? '—' : v)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final status = '${delivery['status'] ?? ''}';

    return Scaffold(
      appBar: AppBar(title: Text('Delivery #$id')),
      body: loading
          ? const Center(child: BrandLoader())
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Material(
                        color: Theme.of(context).colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(14),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(children: [
                            Icon(Icons.warning_amber_rounded,
                              color: Theme.of(context).colorScheme.onErrorContainer),
                            const SizedBox(width: 9),
                            Expanded(child: Text(error!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.onErrorContainer))),
                          ]),
                        ),
                      ),
                    ),
                  Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.fromLTRB(18, 18, 18, 17),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF062F24), Color(0xFF087653), Color(0xFF0B5941)],
                      ),
                      borderRadius: BorderRadius.all(Radius.circular(23)),
                    ),
                    child: Row(children: [
                      Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('LAST-MILE / DELIVERY RECORD',
                            style: TextStyle(color: Color(0xFFBCE8D5),
                              fontSize: 9, fontWeight: FontWeight.w900,
                              letterSpacing: 1.15)),
                          const SizedBox(height: 8),
                          Text('Delivery #$id',
                            style: const TextStyle(color: Colors.white,
                              fontSize: 23, fontWeight: FontWeight.w900,
                              letterSpacing: -.6)),
                          const SizedBox(height: 5),
                          Text('A clear view of this parcel’s dispatch and handover.',
                            style: TextStyle(color: Colors.white.withValues(alpha: .78),
                              fontSize: 11, height: 1.4)),
                        ],
                      )),
                      const SizedBox(width: 10),
                      Container(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFF8A62).withValues(alpha: .18),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: const Icon(Icons.local_shipping_rounded,
                          color: Color(0xFFFFA17B), size: 26),
                      ),
                    ]),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      Chip(label: Text(status)),
                      if (delivery['is_consolidated'] == true)
                        Chip(
                          label: Text(
                            'Consolidated'
                            ' (${delivery['consolidation_type'] ?? ''})',
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _kv('Method', '${delivery['method'] ?? ''}'),
                  _kv(
                    'Delivery address',
                    '${delivery['delivery_address'] ?? ''}',
                  ),
                  _kv('Created', _dt(delivery['created_at'])),
                  _kv('Shipped', _dt(delivery['shipped_at'])),
                  _kv(
                    'Delivered at',
                    _dt(delivery['delivered_at']),
                  ),
                  _kv('Notes', '${delivery['notes'] ?? ''}'),
                  _kv('Courier', '${delivery['courier_name'] ?? ''}'),
                  _kv('Courier phone', '${delivery['courier_phone'] ?? ''}'),
                  _kv('Received by', '${delivery['recipient_name'] ?? ''}'),
                  _kv('Proof reference', '${delivery['proof_reference'] ?? ''}'),
                  _kv('Return / failure reason', '${delivery['failure_reason'] ?? ''}'),
                  _kv('Returned at', _dt(delivery['returned_at'])),
                  const SizedBox(height: 10),
                  const Text('Delivery history', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                  const SizedBox(height: 6),
                  ...((delivery['status_history'] as List?) ?? const []).map((event) {
                    final item = Map<String, dynamic>.from(event as Map);
                    final from = item['from_status']?.toString() ?? 'Created';
                    final to = item['to_status']?.toString() ?? '';
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.history_rounded),
                      title: Text(from + ' → ' + to, style: const TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: Text([
                        _dt(item['changed_at']),
                        if ((item['changed_by']?.toString() ?? '').isNotEmpty) item['changed_by'].toString(),
                        if ((item['note']?.toString() ?? '').isNotEmpty) item['note'].toString(),
                      ].join(' • ')),
                    );
                  }),
                  if (delivery['package_weight_kg'] != null)
                    _kv(
                      'Package weight',
                      '${delivery['package_weight_kg']} kg',
                    ),
                  if (delivery['package_dimensions'] != null)
                    _kv(
                      'Dimensions',
                      '${delivery['package_dimensions']}',
                    ),
                  if (delivery['remarks'] != null)
                    _kv('Remarks', '${delivery['remarks']}'),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: status == 'Pending'
                            ? () => setStatus('Out for Delivery')
                            : null,
                        child:
                            const Text('Mark out for delivery'),
                      ),
                      FilledButton(
                        onPressed: status == 'Delivered'
                            ? null
                            : () => setStatus('Delivered'),
                        child: const Text('Mark delivered'),
                      ),
                      OutlinedButton(
                        onPressed: status == 'Returned'
                            ? null
                            : () => setStatus('Returned'),
                        child: const Text('Mark returned'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: enterPackageDetails,
                        icon: const Icon(Icons.scale),
                        label: Text(
                          _hasPackageDetails
                              ? 'Edit weight & dimensions'
                              : 'Enter weight & dimensions',
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: printLabel,
                        icon: const Icon(Icons.print),
                        label: const Text('Print label'),
                      ),
                      OutlinedButton.icon(
                        onPressed: shareLabel,
                        icon: const Icon(Icons.download),
                        label: const Text('Download / share'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Sales in this parcel (${sales.length})',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (sales.isEmpty)
                    const Text('No sales found for this delivery.'),
                  ...sales.map((sale) {
                    final items =
                        (sale['items'] as List?) ?? const [];
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment:
                              CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${sale['order_id'] ?? sale['id']}'
                              ' • ${sale['customer_name'] ?? ''}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              '${sale['customer_phone'] ?? ''}'
                              ' • ${sale['customer_state'] ?? ''}',
                            ),
                            const Divider(),
                            ...items.whereType<Map>().map(
                                  (item) => Padding(
                                    padding:
                                        const EdgeInsets.symmetric(
                                      vertical: 2,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '${item['product_name'] ?? item['product_id']}'
                                            '${(item['variant_note'] ?? '').toString().isEmpty ? '' : ' (${item['variant_note']})'}',
                                          ),
                                        ),
                                        Text('× ${item['qty']}'),
                                      ],
                                    ),
                                  ),
                                ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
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

class ReportsPage extends StatelessWidget {
  const ReportsPage({super.key, required this.api});

  final ApiClient api;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    void open(Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

    Widget reportCard({
      required IconData icon,
      required String title,
      required String subtitle,
      required String detail,
      required VoidCallback onTap,
      required Color accent,
    }) {
      return Card(
        margin: const EdgeInsets.only(bottom: 12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(color: accent.withValues(alpha: .11), borderRadius: BorderRadius.circular(16)),
                child: Icon(icon, color: accent, size: 25),
              ),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(subtitle, style: TextStyle(fontSize: 11, height: 1.35, color: scheme.onSurfaceVariant)),
                const SizedBox(height: 7),
                Text(detail.toUpperCase(), style: TextStyle(fontSize: 9, letterSpacing: .7, fontWeight: FontWeight.w900, color: accent)),
              ])),
              Icon(Icons.arrow_forward_ios_rounded, size: 15, color: scheme.onSurfaceVariant),
            ]),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Reports & insights')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(color: scheme.primaryContainer.withValues(alpha: .72), borderRadius: BorderRadius.circular(22)),
            child: Row(children: [
              Icon(Icons.insights_rounded, color: scheme.onPrimaryContainer, size: 28),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Business performance', style: TextStyle(color: scheme.onPrimaryContainer, fontWeight: FontWeight.w900, fontSize: 17)),
                const SizedBox(height: 4),
                Text('Explore your sales, fulfilment and inventory records.', style: TextStyle(color: scheme.onPrimaryContainer.withValues(alpha: .82), fontSize: 11, height: 1.35)),
              ])),
            ]),
          ),
          const SizedBox(height: 18),
          reportCard(icon: Icons.point_of_sale_rounded, title: 'Sales performance', subtitle: 'Revenue, orders and sales activity', detail: 'Includes date-range filtering', accent: scheme.primary,
            onTap: () => open(ReportPage(title: 'Sales', type: 'sales', load: api.salesReport, loadRange: api.salesReport))),
          reportCard(icon: Icons.local_shipping_rounded, title: 'Shipping overview', subtitle: 'Shipment costs, batches and fulfilment', detail: 'Shipping report', accent: scheme.secondary,
            onTap: () => open(ReportPage(title: 'Shipping', type: 'shipping', load: api.shippingReport))),
          reportCard(icon: Icons.inventory_2_rounded, title: 'Inventory health', subtitle: 'Stock levels, product costs and availability', detail: 'Inventory report', accent: scheme.tertiary,
            onTap: () => open(ReportPage(title: 'Inventory', type: 'inventory', load: api.inventoryReport))),
        ],
      ),
    );
  }
}
String _money(dynamic v) {
  if (v == null) return '₦0.00';
  final n = v is num ? v : num.tryParse('$v') ?? 0;
  return '₦${n.toStringAsFixed(2)}';
}

class ReportPage extends StatefulWidget {
  const ReportPage({
    super.key,
    required this.title,
    required this.type,
    required this.load,
    this.loadRange,
  });

  final String title;
  final String type;
  final Future<dynamic> Function() load;

  /// Only the sales report supports a date range (the API's other reports
  /// are not date-based). When provided, a range picker is shown.
  final Future<dynamic> Function({
    String? startDate,
    String? endDate,
  })? loadRange;

  @override
  State<ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends State<ReportPage> {
  DateTimeRange? range;
  late Future<dynamic> future;

  @override
  void initState() {
    super.initState();
    future = _fetch();
  }

  String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  Future<dynamic> _fetch() {
    final lr = widget.loadRange;
    if (lr != null) {
      return lr(
        startDate: range == null ? null : _iso(range!.start),
        endDate: range == null ? null : _iso(range!.end),
      );
    }
    return widget.load();
  }

  Future<void> pick() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1),
      initialDateRange: range,
    );
    if (picked != null) {
      setState(() {
        range = picked;
        future = _fetch();
      });
    }
  }

  void clear() {
    setState(() {
      range = null;
      future = _fetch();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
            decoration: const BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                colors: [Color(0xFF062F24), Color(0xFF087653)]),
              borderRadius: BorderRadius.all(Radius.circular(22)),
            ),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('BUSINESS INTELLIGENCE',
                  style: TextStyle(color: Color(0xFFBCE8D5), fontSize: 9,
                    fontWeight: FontWeight.w900, letterSpacing: 1.15)),
                const SizedBox(height: 6),
                Text(widget.title,
                  style: const TextStyle(color: Colors.white, fontSize: 20,
                    fontWeight: FontWeight.w900, letterSpacing: -.5)),
                const SizedBox(height: 3),
                Text('A focused view of your business performance.',
                  style: TextStyle(color: Colors.white.withValues(alpha: .78), fontSize: 11)),
              ])),
              const Icon(Icons.insights_rounded, color: Color(0xFFFFA17B), size: 31),
            ]),
          ),
          if (widget.loadRange != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: pick,
                      icon: const Icon(Icons.date_range),
                      label: Text(
                        range == null
                            ? 'Date range (default: last 30 days)'
                            : '${_iso(range!.start)}  →  ${_iso(range!.end)}',
                      ),
                    ),
                  ),
                  if (range != null)
                    IconButton(
                      onPressed: clear,
                      icon: const Icon(Icons.close),
                      tooltip: 'Back to last 30 days',
                    ),
                ],
              ),
            ),
          Expanded(
            child: FutureBuilder<dynamic>(
              future: future,
              builder: (_, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('${snapshot.error}'),
                    ),
                  );
                }

                if (snapshot.connectionState !=
                        ConnectionState.done &&
                    !snapshot.hasData) {
                  return const Center(
                    child: BrandLoader(),
                  );
                }

                final data = snapshot.data;

                Map<String, dynamic>? totals;
                final List<dynamic> list;

                if (data is Map && data['sales'] is List) {
                  list = List<dynamic>.from(data['sales'] as List);
                  if (data['totals'] is Map) {
                    totals = Map<String, dynamic>.from(
                      data['totals'] as Map,
                    );
                  }
                } else if (data is List) {
                  list = data;
                } else {
                  list = [data];
                }

                final period = (data is Map &&
                        data['start_date'] != null)
                    ? 'Showing ${data['start_date']} to ${data['end_date']}'
                    : null;

                final rows = list
                    .whereType<Map>()
                    .map((m) => Map<String, dynamic>.from(m))
                    .toList();

                return ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    if (period != null)
                      Padding(
                        padding:
                            const EdgeInsets.only(bottom: 8),
                        child: Text(
                          period,
                          style: const TextStyle(
                            color: Colors.grey,
                          ),
                        ),
                      ),
                    if (totals != null)
                      _TotalsCard(totals: totals),
                    if (rows.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(
                          child: Text('No report data.'),
                        ),
                      ),
                    ...rows.map((row) {
                      switch (widget.type) {
                        case 'shipping':
                          return _ShippingRow(row: row);
                        case 'inventory':
                          return _InventoryRow(row: row);
                        default:
                          return _SalesRow(row: row);
                      }
                    }),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _TotalsCard extends StatelessWidget {
  const _TotalsCard({required this.totals});

  final Map<String, dynamic> totals;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Wrap(
          spacing: 20,
          runSpacing: 8,
          children: [
            _totalItem('Subtotal', totals['subtotal']),
            _totalItem(
              'Est. shipping',
              totals['estimated_shipping'],
            ),
            _totalItem(
              'Actual shipping',
              totals['actual_shipping'],
            ),
            _totalItem('Total', totals['total']),
            if (totals.containsKey('cogs'))
              _totalItem('Cost of goods', totals['cogs']),
            if (totals.containsKey('gross_profit'))
              _totalItem('Gross profit', totals['gross_profit']),
            if (totals.containsKey('gross_margin_percent'))
              _totalItem('Gross margin', '${(totals['gross_margin_percent'] as num).toStringAsFixed(1)}%'),
            if (totals.containsKey('net_profit'))
              _totalItem('Net profit', totals['net_profit']),
          ],
        ),
      ),
    );
  }

  Widget _totalItem(String label, dynamic value) {
    final displayValue = value is String && value.endsWith('%')
        ? value
        : _money(value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12),
        ),
        Text(
          displayValue,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 16,
          ),
        ),
      ],
    );
  }
}

class _SalesRow extends StatelessWidget {
  const _SalesRow({required this.row});

  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(
          '${row['order_id'] ?? row['id'] ?? ''}'
          ' • ${row['customer_name'] ?? ''}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          '${row['payment_status'] ?? ''} • '
          '${row['order_status'] ?? ''}'
          '${row['sale_date'] != null ? ' • ${'${row['sale_date']}'.split('T').first}' : ''}',
        ),
        trailing: Text(
          _money(row['total_amount']),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
    );
  }
}

class _ShippingRow extends StatelessWidget {
  const _ShippingRow({required this.row});

  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) {
    final settled = row['shipping_payment_settled'] == true;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(
          settled ? Icons.check_circle : Icons.schedule,
          color: settled ? Colors.green : Colors.orange,
        ),
        title: Text(
          '${row['customer_name'] ?? 'Sale #${row['sale_id']}'}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          '${row['batch_name'] ?? 'No batch'} • '
          '${row['batch_status'] ?? ''}\n'
          'Est: ${_money(row['estimated_shipping_cost'])} • '
          'Actual: ${_money(row['actual_shipping_cost'])}',
        ),
        isThreeLine: true,
        trailing: Text(
          settled ? 'Settled' : 'Pending',
          style: TextStyle(
            color: settled ? Colors.green : Colors.orange,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

class _InventoryRow extends StatelessWidget {
  const _InventoryRow({required this.row});

  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) {
    final stock = row['stock'] is int
        ? row['stock'] as int
        : int.tryParse('${row['stock']}') ?? 0;
    final low = stock <= 5;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(
          '${row['name'] ?? ''}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          'SKU: ${row['sku'] ?? '—'} • '
          'Cost: ${_money(row['cost'])} • '
          'CBM: ${row['cbm'] ?? '—'}',
        ),
        trailing: Chip(
          label: Text('Stock: $stock'),
          backgroundColor:
              low ? Colors.red.shade100 : Colors.green.shade100,
          labelStyle: TextStyle(
            color: low
                ? Colors.red.shade900
                : Colors.green.shade900,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.api});

  final ApiClient api;

  @override
  State<SettingsPage> createState() =>
      _SettingsPageState();
}

class _SettingsPageState
    extends State<SettingsPage> {
  final name = TextEditingController();
  final phone = TextEditingController();
  final instagram = TextEditingController();
  final address = TextEditingController();
  final width = TextEditingController();
  final height = TextEditingController();
  // Shipping payment account, sent to customers when their goods arrive.
  final bankName = TextEditingController();
  final bankNumber = TextEditingController();
  final bankAccountName = TextEditingController();
  // NGN per kg of product weight, added to the CBM charge.
  final kgRate = TextEditingController();

  bool loading = true;
  String? loadError;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (mounted) {
      setState(() {
        loading = true;
        loadError = null;
      });
    }
    try {
      final settings =
          await widget.api.settings();

      name.text =
          '${settings['business_name'] ?? ''}';

      phone.text =
          '${settings['business_phone'] ?? ''}';

      instagram.text =
          '${settings['instagram_handle'] ?? ''}';

      address.text =
          '${settings['business_address'] ?? ''}';

      width.text =
          '${settings['label_width_mm'] ?? 100}';

      height.text =
          '${settings['label_height_mm'] ?? 150}';

      bankName.text =
          '${settings['bank_name'] ?? ''}';

      bankNumber.text =
          '${settings['bank_account_number'] ?? ''}';

      bankAccountName.text =
          '${settings['bank_account_name'] ?? ''}';

      final rawKg = settings['shipping_rate_per_kg'];
      kgRate.text = rawKg is num
          ? (rawKg == rawKg.roundToDouble()
              ? rawKg.round().toString()
              : rawKg.toString())
          : '${rawKg ?? ''}';
    } catch (error) {
      loadError = userFacingError(error);
    }

    if (mounted) {
      setState(() => loading = false);
    }
  }

  Future<void> save() async {
    if (loadError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Refresh business settings successfully before saving changes.'),
        ),
      );
      return;
    }

    final kg = double.tryParse(kgRate.text.trim().replaceAll(',', ''));

    if (kg == null || kg < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Enter a valid packing rate per kg (0 or more).',
          ),
        ),
      );
      return;
    }

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before changing business, label, rate or bank settings.',
    )) return;

    try {
      await widget.api.updateSettings({
        'shipping_rate_per_kg': kg,
        'business_name': name.text.trim(),
        'business_phone': phone.text.trim(),
        'instagram_handle': instagram.text.trim(),
        'business_address': address.text.trim(),
        'label_width_mm':
            int.tryParse(width.text.trim()),
        'label_height_mm':
            int.tryParse(height.text.trim()),
        'bank_name': bankName.text.trim(),
        'bank_account_number': bankNumber.text.trim(),
        'bank_account_name': bankAccountName.text.trim(),
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Settings saved.'),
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

  Future<void> deleteSelectedSale() async {
    final sales = await widget.api.sales();
    if (!mounted) return;
    int? selected;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Delete selected sale'),
          content: DropdownButtonFormField<int>(
            initialValue: selected,
            decoration: const InputDecoration(labelText: 'Sale'),
            items: sales.whereType<Map>().map((raw) {
              final sale = Map<String, dynamic>.from(raw);
              return DropdownMenuItem<int>(
                value: (sale['id'] as num).toInt(),
                child: Text(
                  '${sale['order_id'] ?? '#${sale['id']}'} • ${sale['customer_name'] ?? 'Customer'}',
                  overflow: TextOverflow.ellipsis,
                ),
              );
            }).toList(),
            onChanged: (value) => setState(() => selected = value),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: selected == null
                  ? null
                  : () => Navigator.pop(dialogContext, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || selected == null) return;
    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before deleting a sale.',
    )) return;

    try {
      await widget.api.deleteSale(selected!);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sale deleted.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(userFacingError(e))));
      }
    }
  }


  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    address.dispose();
    width.dispose();
    height.dispose();
    bankName.dispose();
    bankNumber.dispose();
    bankAccountName.dispose();
    kgRate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: loading
          ? const Center(
              child: BrandLoader(),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  padding: const EdgeInsets.all(17),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Theme.of(context).colorScheme.primary, Theme.of(context).colorScheme.primary.withValues(alpha: .84)],
                    ),
                    borderRadius: BorderRadius.circular(21),
                  ),
                  child: const Row(children: [
                    Icon(Icons.tune_rounded, color: Colors.white, size: 27),
                    SizedBox(width: 13),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Business configuration', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w900)),
                      SizedBox(height: 4),
                      Text('Protected details used on customer receipts, labels and shipping payment notices.', style: TextStyle(color: Colors.white70, fontSize: 11, height: 1.4)),
                    ])),
                  ]),
                ),
                if (loadError != null)
                  Card(
                    child: ListTile(
                      leading: Icon(
                        Icons.cloud_off_rounded,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      title: const Text('Settings could not be refreshed'),
                      subtitle: Text(loadError!),
                      trailing: IconButton(
                        tooltip: 'Retry loading settings',
                        onPressed: load,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ),
                  ),
                const SizedBox(height: 14),
                Card(
                  color: Theme.of(context).colorScheme.secondaryContainer,
                  child: const ListTile(
                    leading: Icon(Icons.fingerprint),
                    title: Text('Biometric verification required'),
                    subtitle: Text(
                      'Saving these settings changes business details, label settings, packing rates or bank details.',
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: name,
                  decoration: const InputDecoration(
                    labelText: 'Business name',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: phone,
                  decoration: const InputDecoration(
                    labelText: 'Business phone',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: instagram,
                  decoration: const InputDecoration(
                    labelText: 'Instagram handle (shown on receipts)',
                    hintText: '@yourbusiness',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: address,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Business address',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: width,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Label width (mm)',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: height,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Label height (mm)',
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'Packing rate',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Added to every shipment: weight in kg × this packing rate, '
                  'on top of the volume charge (Sea: CBM × the monthly Sea '
                  'rate, Air: volumetric kg × the monthly Air rate — both set '
                  'on the Rates page). Change it here when the rate changes; '
                  'it applies to new estimates and to batches that arrive '
                  'from now on.',
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: kgRate,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Packing rate per kg (₦)',
                    prefixText: '₦',
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'Shipping payment account',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Sent to customers on WhatsApp when their goods arrive, '
                  'together with the business name above. Change it here '
                  'whenever the account changes.',
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: bankName,
                  decoration: const InputDecoration(
                    labelText: 'Bank name',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: bankNumber,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Account number',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: bankAccountName,
                  decoration: const InputDecoration(
                    labelText: 'Account name',
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'Selected data management',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Use these controls to remove an eligible sale. Sales already assigned to a departed shipment batch are locked and cannot be deleted.',
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: deleteSelectedSale,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete selected sale'),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: save,
                  icon: const Icon(Icons.fingerprint),
                  label: const Text('Verify & save settings'),
                ),
              ],
            ),
    );
  }
}

class ChangePasswordPage extends StatefulWidget {
  const ChangePasswordPage({
    super.key,
    required this.api,
  });

  final ApiClient api;

  @override
  State<ChangePasswordPage> createState() =>
      _ChangePasswordPageState();
}

class _ChangePasswordPageState
    extends State<ChangePasswordPage> {
  final current = TextEditingController();
  final next = TextEditingController();
  final confirm = TextEditingController();
  final newUsername = TextEditingController(text: AppSession.username);

  Future<void> saveUsername() async {
    final u = newUsername.text.trim();
    if (u.isEmpty || u == AppSession.username) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before changing your username.',
    )) return;

    try {
      final result = await widget.api.changeUsername(u);
      AppSession.username = '${result['username'] ?? u}';

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Username updated.'),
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

  Future<void> save() async {
    if (next.text.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'New password must be at least 8 characters.',
          ),
        ),
      );
      return;
    }

    if (next.text != confirm.text) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'New passwords do not match.',
          ),
        ),
      );
      return;
    }

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before changing your password.',
    )) return;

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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Password changed successfully.',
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
  void dispose() {
    current.dispose();
    next.dispose();
    confirm.dispose();
    newUsername.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My account'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Username',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: newUsername,
            decoration: const InputDecoration(
              labelText: 'Username',
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.tonal(
            onPressed: saveUsername,
            child: const Text('Save username'),
          ),
          const Divider(height: 40),
          Text(
            'Password',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          PasswordField(
            controller: current,
            label: 'Current password',
          ),
          const SizedBox(height: 14),
          PasswordField(
            controller: next,
            label: 'New password',
          ),
          const SizedBox(height: 14),
          PasswordField(
            controller: confirm,
            label: 'Confirm password',
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: save,
            child: const Text(
              'Change password',
            ),
          ),
        ],
      ),
    );
  }
}

class UsersPage extends StatefulWidget {
  const UsersPage({super.key, required this.api});

  final ApiClient api;

  @override
  State<UsersPage> createState() =>
      _UsersPageState();
}

class _UsersPageState
    extends State<UsersPage> {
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
      rows = await widget.api.users();
    } catch (error) {
      loadError = userFacingError(error);
    }

    if (mounted) {
      setState(() => busy = false);
    }
  }

  Future<void> add() async {
    final username = TextEditingController();
    final password = TextEditingController();
    String role = 'staff';

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: const Text('New user'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: username,
                  decoration: const InputDecoration(
                    labelText: 'Username',
                  ),
                ),
                const SizedBox(height: 14),
                PasswordField(
                  controller: password,
                  label: 'Password',
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'staff', label: Text('Staff')),
                    ButtonSegment(value: 'admin', label: Text('Admin')),
                  ],
                  selected: {role},
                  onSelectionChanged: (s) =>
                      setDialogState(() => role = s.first),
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
                child: const Text('Create'),
              ),
            ],
          ),
        );
      },
    );

    if (ok != true) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before creating a user account.',
    )) return;

    try {
      await widget.api.createUser({
        'username': username.text.trim(),
        'password': password.text,
        'role': role,
      });

      await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userFacingError(e))),
        );
      }
    }
  }

  Future<void> changeRole(
    Map<String, dynamic> user,
  ) async {
    final id = user['id'] as int;
    final isPrimary = user['is_primary_admin'] == true;
    final currentRole = '${user['role'] ?? 'staff'}';
    final isAdmin = currentRole == 'admin';

    if (isPrimary) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('The original admin must remain an admin.'),
        ),
      );
      return;
    }

    if (isAdmin && !AppSession.isPrimaryAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Only the original admin can downgrade another admin.'),
        ),
      );
      return;
    }

    final nextRole = isAdmin ? 'staff' : 'admin';
    final label = nextRole == 'admin'
        ? 'Upgrade ${AppSession.formatUsername((user['username'] ?? "user").toString())} to admin?'
        : 'Downgrade ${AppSession.formatUsername('${user['username'] ?? 'user'}')} to staff?';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(label),
        content: Text(
          nextRole == 'admin'
              ? 'This user will receive admin access.'
              : 'This user will lose admin-only access.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(nextRole == 'admin' ? 'Upgrade' : 'Downgrade'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before changing a user role.',
    )) return;

    try {
      await widget.api.updateUser(
        id,
        {'role': nextRole},
      );
      await load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              nextRole == 'admin'
                  ? 'User upgraded to admin.'
                  : 'User downgraded to staff.',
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

  Future<void> deleteUser(
    Map<String, dynamic> user,
  ) async {
    if (user['is_primary_admin'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('The original admin account cannot be removed.'),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete user'),
          content: Text(
            'Remove "${AppSession.formatUsername((user['username'] ?? "").toString())}"?',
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

    if (confirmed != true) return;

    if (!await BiometricGuard.require(
      context,
      reason: 'Verify your identity before deleting a user account.',
    )) return;

    try {
      await widget.api.deleteUser(
        user['id'] as int,
      );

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
      appBar: AppBar(
        title: const Text('Users'),
        actions: [
          IconButton(
            onPressed: add,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: busy
            ? ListView(
                children: const [
                  SizedBox(height: 160),
                  Center(child: BrandLoader()),
                ],
              )
            : rows.isEmpty
            ? ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  const SizedBox(height: 120),
                  Icon(
                    loadError == null
                        ? Icons.people_outline_rounded
                        : Icons.cloud_off_rounded,
                    size: 38,
                    color: loadError == null
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: Text(
                      loadError == null ? 'No users found.' : 'Team members could not be loaded.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  if (loadError != null) ...[
                    const SizedBox(height: 6),
                    Center(child: Text(loadError!, textAlign: TextAlign.center)),
                    const SizedBox(height: 12),
                    Center(
                      child: OutlinedButton.icon(
                        onPressed: load,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Try again'),
                      ),
                    ),
                  ],
                ],
              )
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
                itemCount: rows.length + 1,
                itemBuilder: (_, index) {
                  if (index == 0) {
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.fromLTRB(18, 17, 18, 18),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF182B23), Color(0xFF365244)],
                        ),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('PEOPLE & PERMISSIONS',
                                  style: TextStyle(color: Color(0xFFBCE8D5),
                                    fontSize: 9, fontWeight: FontWeight.w900,
                                    letterSpacing: 1.2)),
                                SizedBox(height: 7),
                                Text('Team access',
                                  style: TextStyle(color: Colors.white,
                                    fontSize: 22, fontWeight: FontWeight.w900,
                                    letterSpacing: -.6)),
                                SizedBox(height: 4),
                                Text('Manage the people behind your operations.',
                                  style: TextStyle(color: Colors.white70, fontSize: 11)),
                              ],
                            ),
                          ),
                          const Icon(Icons.admin_panel_settings_rounded,
                            color: Color(0xFFFFA17B), size: 38),
                        ],
                      ),
                    );
                  }
                  final user =
                      Map<String, dynamic>.from(
                    rows[index - 1] as Map,
                  );

                  final isPrimary = user['is_primary_admin'] == true;
                  final role = '${user['role'] ?? 'staff'}';
                  return ListTile(
                    leading: Icon(
                      role == 'admin' ? Icons.shield : Icons.person_outline,
                    ),
                    title: Text(
                      AppSession.formatUsername('${user['username'] ?? ''}'),
                    ),
                    subtitle: Text(
                      isPrimary
                          ? '${role == 'admin' ? 'Admin' : 'Staff'} • Original admin'
                          : (role == 'admin' ? 'Admin' : 'Staff'),
                    ),
                    trailing: isPrimary
                        ? const Tooltip(
                            message: 'The original admin cannot be removed or downgraded',
                            child: Icon(Icons.lock_outline),
                          )
                        : PopupMenuButton<String>(
                            onSelected: (value) {
                              if (value == 'role') {
                                changeRole(user);
                              } else if (value == 'delete') {
                                deleteUser(user);
                              }
                            },
                            itemBuilder: (_) => [
                              if (role == 'staff')
                                const PopupMenuItem(
                                  value: 'role',
                                  child: Text('Upgrade to Admin'),
                                ),
                              if (role == 'admin' && AppSession.isPrimaryAdmin)
                                const PopupMenuItem(
                                  value: 'role',
                                  child: Text('Downgrade to Staff'),
                                ),
                              const PopupMenuItem(
                                value: 'delete',
                                child: Text('Delete user'),
                              ),
                            ],
                          ),
                  );
                },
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

class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    required this.label,
  });

  final TextEditingController controller;
  final String label;

  @override
  State<PasswordField> createState() =>
      _PasswordFieldState();
}

class _PasswordFieldState
    extends State<PasswordField> {
  bool hidden = true;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: widget.controller,
      obscureText: hidden,
      decoration: InputDecoration(
        labelText: widget.label,
        suffixIcon: IconButton(
          icon: Icon(
            hidden
                ? Icons.visibility
                : Icons.visibility_off,
          ),
          onPressed: () {
            setState(
              () => hidden = !hidden,
            );
          },
        ),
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

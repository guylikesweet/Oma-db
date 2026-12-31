import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../brand_loader.dart';
import '../../core/biometric_guard.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/local_database.dart';
import '../../data/sync_repository.dart';
import '../../widgets/feature_hero.dart';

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
      text: '${old?['target_margin_percent'] ?? 30}',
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
                    targetMarginPercent: markup.text,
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
                          readOnly: old != null,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: old == null ? 'Supplier cost' : 'Supplier cost (managed by stock intake)',
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: markup,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Target margin %'),
                        ),
                        const SizedBox(height: 10),
                        if (old == null) ...[
                          DropdownButtonFormField<String>(
                            initialValue: shippingMode,
                            decoration: const InputDecoration(labelText: 'Inbound shipping mode'),
                            items: const [
                              DropdownMenuItem(value: 'sea', child: Text('Sea')),
                              DropdownMenuItem(value: 'air', child: Text('Normal Air')),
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
  
                        ],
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
                                  row(
                                    costResult!['mode'] == 'sea' ? 'CBM freight' : 'True-weight air freight',
                                    costResult!['volume_shipping_cost'],
                                  ),
                                  if (costResult!['mode'] == 'sea')
                                    row('Sea packing', costResult!['weight_shipping_cost']),
                                  const Divider(),
                                  row('True landed cost', costResult!['landed_cost'], bold: true),
                                  row('Break-even price', costResult!['break_even_price'], bold: true),
                                  row('Target margin', '${costResult!['target_margin_percent'] ?? 0}%'),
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

      if (old == null && landedCost.text.trim().isEmpty) {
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
        'target_margin_percent': double.tryParse(markup.text.trim()),
        'length_cm': double.tryParse(length.text.trim()),
        'width_cm': double.tryParse(width.text.trim()),
        'height_cm': double.tryParse(height.text.trim()),
        'actual_weight_kg': double.tryParse(weight.text.trim()),
      };

      Map<String, dynamic> saved;
      if (old == null) {
        data.addAll({
          'cost': double.tryParse(landedCost.text.trim()) ?? 0,
          'supplier_cost': double.tryParse(supplierCost.text.trim()),
          'inbound_shipping_cost': double.tryParse(shippingCost.text.trim()),
          'selling_price': double.tryParse(sellingPrice.text.trim()),
          'stock': int.tryParse(stock.text.trim()) ?? 0,
        });
        saved = await widget.api.createProduct(data);
      } else {
        // Inventory-lot costs are immutable snapshots. Editing a product's
        // descriptive fields or target margin must not overwrite its weighted
        // average cost or the shipping snapshot of any existing stock.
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
                        OmaFeatureHero(
                          eyebrow: 'PRODUCT INTELLIGENCE',
                          title: 'Your catalogue',
                          subtitle: '0 products in your catalogue',
                          icon: Icons.inventory_2_rounded,
                        ),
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
                        if (index == 0) return OmaFeatureHero(
                          eyebrow: 'PRODUCT INTELLIGENCE',
                          title: 'Your catalogue',
                          subtitle: '${rows.length} product${rows.length == 1 ? '' : 's'} in your catalogue',
                          icon: Icons.inventory_2_rounded,
                        );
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
                  _value(context, 'Target margin', product['target_margin_percent']),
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

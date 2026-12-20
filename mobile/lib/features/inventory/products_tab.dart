import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/local_database.dart';
import '../../data/sync_repository.dart';
import '../../product_photo.dart';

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
  late Future<List<Map<String, dynamic>>> _productsFuture;

  @override
  void initState() {
    super.initState();
    // Refresh photo flags and product details directly from the live API.
    // Photo uploads do not necessarily create a stock/catalogue sync event.
    _catalogueFuture = _fetchCatalogue();
    _productsFuture = _load();
    widget.repo.syncOnce().then((_) {
      if (!mounted) return;
      setState(() {
        _catalogueFuture = _fetchCatalogue();
        _productsFuture = _load();
      });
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
                  onChanged: (v) => setState(() {
                    q = v.trim();
                    _productsFuture = _load();
                  }),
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
              future: _productsFuture,
              builder: (_, s) {
                if (s.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(22),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.cloud_off_rounded, size: 38,
                            color: Theme.of(context).colorScheme.error),
                          const SizedBox(height: 10),
                          const Text('Products could not be loaded',
                            style: TextStyle(fontWeight: FontWeight.w900)),
                          const SizedBox(height: 6),
                          Text(userFacingError(s.error!), textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: () => setState(() {
                              _catalogueFuture = _fetchCatalogue();
                              _productsFuture = _load();
                            }),
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Try again'),
                          ),
                        ],
                      ),
                    ),
                  );
                }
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
                    setState(() {
                      _catalogueFuture = _fetchCatalogue();
                      _productsFuture = _load();
                    });
                    try {
                      await _productsFuture;
                    } catch (_) {
                      // FutureBuilder displays the retryable error state.
                    }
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
      setState(() {
        _catalogueFuture = _fetchCatalogue();
        _productsFuture = _load();
      });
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


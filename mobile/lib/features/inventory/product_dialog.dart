import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/network_errors.dart';
import '../../data/api_client.dart';
import '../../data/sync_repository.dart';
import '../../product_photo.dart';
import 'barcode_scanner_page.dart';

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

  late final barcode = TextEditingController(
    text: widget.product?['barcode']?.toString() ?? '',
  );

  late final supplierCost = TextEditingController(
    text: widget.product?['supplier_cost']?.toString() ??
            widget.product?['cost']?.toString() ?? '',
  );

  late final landedCost = TextEditingController(
    text: widget.product?['cost']?.toString() ?? '',
  );

  late final targetMargin = TextEditingController(
    text: widget.product?['target_margin_percent']?.toString() ?? '30',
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
  bool skuLoading = false;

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
      barcode,
      supplierCost,
      landedCost,
      targetMargin,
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

  Future<void> scanBarcode() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const BarcodeScannerPage()),
    );
    if (!mounted || code == null || code.trim().isEmpty) return;
    setState(() {
      barcode.text = code.trim();
      error = null;
    });
  }

  Future<void> generateOmaSku() async {
    final id = widget.product?['id'] as int?;
    if (id == null) return;
    setState(() { skuLoading = true; error = null; });
    try {
      final updated = await widget.repo.generateOmaSkuOnline(id);
      if (!mounted) return;
      setState(() {
        sku.text = updated['sku']?.toString() ?? sku.text;
        error = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Oma SKU assigned: ${sku.text}')),
      );
    } catch (e) {
      if (mounted) setState(() => error = userFacingError(e));
    } finally {
      if (mounted) setState(() => skuLoading = false);
    }
  }

  Future<void> save() async {
    if (name.text.trim().isEmpty) {
      setState(() => error = 'Product name is required.');
      return;
    }

    if (widget.product == null && landedCost.text.trim().isEmpty) {
      setState(() => error = 'Calculate the initial landed cost before saving.');
      return;
    }

    setState(() => busy = true);

    try {
      Map<String, dynamic> saved;
      if (widget.product == null) {
        saved = await widget.repo.createProductOnline(
          name: name.text,
          sku: sku.text,
          barcode: barcode.text,
          cost: landedCost.text,
          supplierCost: supplierCost.text,
          inboundShippingCost: shippingCost.text,
          targetMarginPercent: targetMargin.text,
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
            'barcode': barcode.text,
            'target_margin_percent': targetMargin.text,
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
        targetMarginPercent: targetMargin.text,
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
                  readOnly: true,
                  decoration: const InputDecoration(
                    labelText: 'Active SKU (automatic)',
                    helperText: 'Generated by OmaSales. A supplier barcode replaces it.',
                    prefixIcon: Icon(Icons.tag_rounded),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: barcode,
                  keyboardType: TextInputType.text,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'Supplier barcode (optional)',
                    hintText: 'Scan or enter the supplier barcode',
                    prefixIcon: const Icon(Icons.qr_code_2_rounded),
                    suffixIcon: IconButton(
                      tooltip: 'Scan barcode',
                      icon: const Icon(Icons.document_scanner_rounded),
                      onPressed: busy || calculating ? null : scanBarcode,
                    ),
                  ),
                ),
                if (widget.product != null &&
                    barcode.text.trim().isEmpty &&
                    !sku.text.trim().toUpperCase().startsWith('OMA-')) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: busy || calculating || skuLoading ? null : generateOmaSku,
                      icon: skuLoading
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.auto_awesome_rounded),
                      label: Text(skuLoading ? 'Generating Oma SKU…' : 'Generate Oma SKU'),
                    ),
                  ),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Replaces a manually assigned SKU. The previous SKU remains searchable as a retired alias.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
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
                      ProductPhoto(
                        api: widget.api,
                        productId: widget.product!['id'] as int,
                        hasImage: true,
                        imageVersion: widget.product?['image_updated_at']?.toString(),
                        size: 64,
                        borderRadius: 10,
                      )
                    /* Legacy network-only photo loader removed: ProductPhoto
                       now uses the compressed persistent thumbnail cache. */
                    else if (false)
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
                  readOnly: widget.product != null,
                  keyboardType:
                      const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: widget.product == null
                        ? 'Supplier cost'
                        : 'Supplier cost (managed by stock intake)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: targetMargin,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Target margin %',
                    helperText: 'Example: 30 means 30% of the selling price is gross profit',
                  ),
                ),
                const SizedBox(height: 10),
                if (widget.product == null) ...[
                  DropdownButtonFormField<String>(
                    initialValue: shippingMode,
                    decoration: const InputDecoration(labelText: 'Inbound shipping mode'),
                    items: const [
                      DropdownMenuItem(value: 'sea', child: Text('Sea')),
                      DropdownMenuItem(value: 'air', child: Text('Normal Air')),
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
  
                ],
                if (widget.product != null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Existing stock costs are controlled by their stock-intake records. Change the target margin here; use a new stock intake to add inventory at a new shipping rate.',
                      textAlign: TextAlign.start,
                    ),
                  ),
                if (widget.product == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'This is an initial product estimate. Each stock intake stores its own shipping method, rate and landed cost. Monthly rate changes apply only to future stock intakes.',
                      textAlign: TextAlign.start,
                    ),
                  ),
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
                          _financeRow(
                            costResult!['mode'] == 'sea' ? 'CBM freight' : 'True-weight air freight',
                            costResult!['volume_shipping_cost'],
                          ),
                          if (costResult!['mode'] == 'sea')
                            _financeRow('Sea packing', costResult!['weight_shipping_cost']),
                          const Divider(),
                          _financeRow('True landed cost', costResult!['landed_cost'], bold: true),
                          _financeRow('Break-even price', costResult!['break_even_price'], bold: true),
                          _financeRow('Target margin', '${costResult!['target_margin_percent'] ?? 0}%'),
                          _financeRow('Selling price', costResult!['selling_price'], bold: true),
                          _financeRow('Gross profit / unit', costResult!['gross_profit'], bold: true),
                          _financeRow('Gross margin', '${(costResult!['gross_margin_percent'] ?? 0).toStringAsFixed(2)}%', bold: true),
                          _financeRow('Shipping mode', '${costResult!['mode']}'.toUpperCase()),
                          _financeRow(
                            costResult!['mode'] == 'sea' ? 'Sea rate / CBM' : 'Air rate / true kg',
                            costResult!['volume_rate'],
                          ),
                          if (costResult!['mode'] == 'sea')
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


import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image/image.dart' as img;

import '../../data/api_client.dart';
import '../../data/app_session.dart';

class CatalogPage extends StatefulWidget {
  const CatalogPage({super.key, required this.api});
  final ApiClient api;
  @override
  State<CatalogPage> createState() => _CatalogPageState();
}

class _CatalogPageState extends State<CatalogPage> {
  Map<String, dynamic>? catalog;
  List<dynamic> products = [];
  bool loading = true;
  bool busy = false;
  String? error;
  final Map<int, Future<Uint8List>> _photoCache = {};
  bool get canEdit => AppSession.isAdmin;

  Future<Uint8List> _compressedPhoto(XFile file) async {
    final source = await file.readAsBytes();
    final decoded = img.decodeImage(source);
    if (decoded == null) throw Exception('Could not read photo: §{file.name}');
    final oriented = img.bakeOrientation(decoded);
    var working = oriented.width > 1600
        ? img.copyResize(oriented, width: 1600)
        : oriented;
    for (final quality in [82, 74, 66, 58]) {
      final encoded = Uint8List.fromList(img.encodeJpg(working, quality: quality));
      if (encoded.length <= 1200 * 1024) return encoded;
    }
    working = img.copyResize(oriented, width: 1100);
    final encoded = Uint8List.fromList(img.encodeJpg(working, quality: 58));
    if (encoded.length > 1200 * 1024) {
      throw Exception('Photo §{file.name} is too detailed to upload safely. Choose another image.');
    }
    return encoded;
  }

  String _jpgName(String name) =>
      '§{name.replaceAll(RegExp(r'\\.[^.]+
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (mounted) setState(() { loading = true; error = null; });
    try {
      final result = await widget.api.productCatalog();
      if (!mounted) return;
      setState(() { catalog = result; loading = false; _photoCache.clear(); });
    } catch (e) {
      if (!mounted) return;
      setState(() { error = e.toString(); loading = false; });
    }
  }

  void message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> importProduct() async {
    try {
      products = await widget.api.products();
    } catch (e) {
      message('Could not load inventory products: $e');
      return;
    }
    if (!mounted) return;
    int? selected;
    final choice = await showDialog<int>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Import from Products'),
          content: SizedBox(
            width: 420,
            child: DropdownButtonFormField<int>(
              value: selected,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Inventory product'),
              items: products.whereType<Map>().map((raw) {
                final row = Map<String, dynamic>.from(raw);
                return DropdownMenuItem<int>(
                  value: row['id'] as int,
                  child: Text('${row['name'] ?? 'Unnamed'} · ${row['sku'] ?? 'No SKU'}', overflow: TextOverflow.ellipsis),
                );
              }).toList(),
              onChanged: (value) => setDialogState(() => selected = value),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            FilledButton(onPressed: selected == null ? null : () => Navigator.pop(dialogContext, selected),
                child: const Text('Import product')),
          ],
        ),
      ),
    );
    if (choice == null) return;
    setState(() => busy = true);
    try {
      await widget.api.importCatalogProduct(choice);
      await load();
      message('Product imported. Catalog details are now independent from inventory.');
    } catch (e) {
      message(e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> editItem([Map<String, dynamic>? item]) async {
    final name = TextEditingController(text: '${item?['name'] ?? ''}');
    final sku = TextEditingController(text: '${item?['sku'] ?? ''}');
    final moq = TextEditingController(text: '${item?['moq'] ?? 1}');
    final price = TextEditingController(text: '${item?['unit_price'] ?? ''}');
    final length = TextEditingController(text: '${item?['length_cm'] ?? ''}');
    final width = TextEditingController(text: '${item?['width_cm'] ?? ''}');
    final height = TextEditingController(text: '${item?['height_cm'] ?? ''}');
    final description = TextEditingController(text: '${item?['description'] ?? ''}');
    final picker = ImagePicker();
    final List<XFile> picked = [];
    String? formError;
    try {
      final saved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(item == null ? 'Add catalog item' : 'Edit catalog item'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  TextField(controller: name, decoration: const InputDecoration(labelText: 'Product name *')),
                  TextField(controller: sku, decoration: const InputDecoration(labelText: 'SKU *')),
                  Row(children: [
                    Expanded(child: TextField(controller: moq, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'MOQ *'))),
                    const SizedBox(width: 10),
                    Expanded(child: TextField(controller: price, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Unit price (₦) *'))),
                  ]),
                  const SizedBox(height: 8),
                  Align(alignment: Alignment.centerLeft, child: Text('Unit dimensions (cm)', style: Theme.of(context).textTheme.labelLarge)),
                  Row(children: [
                    Expanded(child: TextField(controller: length, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Length *'))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: width, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Width *'))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: height, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Height *'))),
                  ]),
                  TextField(controller: description, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Short description (optional)')),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final images = await picker.pickMultiImage(imageQuality: 88, maxWidth: 2200);
                      if (images.isNotEmpty) {
                        final remaining = 8 - picked.length;
                        if (images.length > remaining) {
                          setDialogState(() => formError = 'A catalog item can have at most 8 photos in one save.');
                        }
                        setDialogState(() => picked.addAll(images.take(remaining > 0 ? remaining : 0)));
                      }
                    },
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    label: Text(picked.isEmpty ? 'Add product photos' : 'Add more photos (${picked.length} selected)'),
                  ),
                  if (item == null && picked.isEmpty)
                    const Align(alignment: Alignment.centerLeft, child: Text('At least one photo is required.', style: TextStyle(color: Colors.red, fontSize: 12))),
                  if (picked.isNotEmpty)
                    Wrap(spacing: 6, children: [
                      for (var i = 0; i < picked.length; i++)
                        Chip(
                          avatar: const Icon(Icons.image_outlined, size: 16),
                          label: SizedBox(width: 90, child: Text(picked[i].name, overflow: TextOverflow.ellipsis)),
                          onDeleted: () => setDialogState(() => picked.removeAt(i)),
                        ),
                    ]),
                  if (formError != null)
                    Padding(padding: const EdgeInsets.only(top: 8), child: Text(formError!, style: const TextStyle(color: Colors.red))),
                ]),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
              FilledButton(
                onPressed: () {
                  if (name.text.trim().isEmpty || sku.text.trim().isEmpty || moq.text.trim().isEmpty ||
                      price.text.trim().isEmpty || length.text.trim().isEmpty || width.text.trim().isEmpty ||
                      height.text.trim().isEmpty) {
                    setDialogState(() => formError = 'Complete all required fields.');
                    return;
                  }
                  if (item == null && picked.isEmpty) {
                    setDialogState(() => formError = 'Add at least one product photo.');
                    return;
                  }
                  Navigator.pop(dialogContext, true);
                },
                child: const Text('Save item'),
              ),
            ],
          ),
        ),
      );
      if (saved != true) return;
      setState(() => busy = true);
      final payload = <String, dynamic>{
        'name': name.text.trim(), 'sku': sku.text.trim(),
        'moq': int.tryParse(moq.text) ?? 0, 'unit_price': price.text.trim(),
        'length_cm': length.text.trim(), 'width_cm': width.text.trim(),
        'height_cm': height.text.trim(), 'description': description.text.trim(),
      };
      if (item == null) {
        final images = <Map<String, dynamic>>[];
        for (var i = 0; i < picked.length; i++) {
          final file = picked[i];
          images.add({'image_base64': base64Encode(await _compressedPhoto(file)),
            'filename': _jpgName(file.name), 'is_thumbnail': i == 0});
        }
        payload['images'] = images;
        await widget.api.createCatalogItem(payload);
      } else {
        await widget.api.updateCatalogItem(item['id'] as int, payload);
        for (final file in picked) {
          await widget.api.addCatalogImage(item['id'] as int, await _compressedPhoto(file),
              filename: _jpgName(file.name), mimetype: 'image/jpeg');
        }
      }
      await load();
      message(item == null ? 'Catalog item added.' : 'Catalog item updated.');
    } catch (e) {
      message(e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
      for (final controller in [name, sku, moq, price, length, width, height, description]) {
        controller.dispose();
      }
    }
  }

  Future<void> manageImage(Map<String, dynamic> image) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(child: Wrap(children: [
        if (image['is_thumbnail'] != true)
          ListTile(leading: const Icon(Icons.star_outline), title: const Text('Use as thumbnail'),
              onTap: () => Navigator.pop(context, 'thumbnail')),
        ListTile(leading: const Icon(Icons.delete_outline, color: Colors.red), title: const Text('Delete photo'),
            onTap: () => Navigator.pop(context, 'delete')),
      ])),
    );
    if (action == null) return;
    try {
      if (action == 'thumbnail') {
        await widget.api.setCatalogThumbnail(image['id'] as int);
      } else {
        await widget.api.deleteCatalogImage(image['id'] as int);
      }
      await load();
    } catch (e) {
      message(e.toString());
    }
  }

  Future<void> removeItem(Map<String, dynamic> item) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove catalog item?'),
        content: Text('“${item['name']}” will be removed from the catalog. Its inventory product and sales history will remain unchanged.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await widget.api.deleteCatalogItem(item['id'] as int);
      await load();
    } catch (e) {
      message(e.toString());
    }
  }

  Widget photo(int imageId) {
    final future = _photoCache.putIfAbsent(imageId, () => widget.api.catalogImage(imageId));
    return FutureBuilder<Uint8List>(
      future: future,
      builder: (context, snapshot) => snapshot.hasData
          ? Image.memory(snapshot.data!, fit: BoxFit.cover)
          : Container(color: Theme.of(context).colorScheme.surfaceContainerHighest,
              alignment: Alignment.center, child: const Icon(Icons.image_outlined)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = (catalog?['items'] as List? ?? []).whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row)).toList();
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Product Catalog')),
      floatingActionButton: canEdit ? FloatingActionButton.extended(
        onPressed: busy ? null : () => editItem(),
        icon: const Icon(Icons.add), label: const Text('Add item'),
      ) : null,
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(
                  mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.cloud_off_outlined, size: 42),
                    const SizedBox(height: 12), Text(error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12), FilledButton(onPressed: load, child: const Text('Retry')),
                  ],
                )))
              : RefreshIndicator(
                  onRefresh: load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
                    children: [
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(colors: [scheme.primary, scheme.primary.withValues(alpha: .78)]),
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Text('OMA PRODUCT COLLECTION', style: TextStyle(color: Colors.white70, fontSize: 10, letterSpacing: 1.5, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 8),
                          const Text('Your products. Presented beautifully.', style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w900)),
                          const SizedBox(height: 8),
                          Text('${catalog?['item_count'] ?? 0} catalog items · Managed independently from inventory',
                              style: const TextStyle(color: Colors.white70, fontSize: 12)),
                          const SizedBox(height: 8),
                          Text('Content last updated: ${catalog?['updated_at'] ?? 'Not yet updated'}',
                              style: const TextStyle(color: Colors.white, fontSize: 11)),
                        ]),
                      ),
                      const SizedBox(height: 14),
                      if (canEdit)
                        OutlinedButton.icon(onPressed: busy ? null : importProduct,
                            icon: const Icon(Icons.playlist_add_rounded), label: const Text('Import from Products')),
                      if (items.isEmpty)
                        Padding(padding: const EdgeInsets.symmetric(vertical: 46), child: Column(children: [
                          Icon(Icons.auto_awesome_mosaic_outlined, size: 54, color: scheme.primary),
                          const SizedBox(height: 12),
                          const Text('Your catalog starts here', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 6),
                          const Text('Add products manually or import existing inventory products.', textAlign: TextAlign.center),
                        ])),
                      if (items.isNotEmpty)
                        ReorderableListView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          buildDefaultDragHandles: canEdit,
                          itemCount: items.length,
                          onReorder: canEdit ? (oldIndex, newIndex) async {
                            if (newIndex > oldIndex) newIndex--;
                            final reordered = [...items];
                            final moved = reordered.removeAt(oldIndex);
                            reordered.insert(newIndex, moved);
                            setState(() => catalog = {...?catalog, 'items': reordered});
                            try {
                              await widget.api.reorderCatalogItems(reordered.map((e) => e['id'] as int).toList());
                              await load();
                            } catch (e) {
                              message(e.toString());
                              await load();
                            }
                          } : (_, __) {},
                          itemBuilder: (context, index) {
                            final item = items[index];
                            final images = (item['images'] as List? ?? []).whereType<Map>()
                                .map((row) => Map<String, dynamic>.from(row)).toList();
                            final thumbnail = images.firstWhere((e) => e['is_thumbnail'] == true,
                                orElse: () => images.isEmpty ? <String, dynamic>{} : images.first);
                            return Card(
                              key: ValueKey(item['id']),
                              margin: const EdgeInsets.only(bottom: 12),
                              clipBehavior: Clip.antiAlias,
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                SizedBox(height: 190, width: double.infinity,
                                  child: thumbnail['id'] == null ? const Icon(Icons.image_not_supported_outlined, size: 40)
                                      : photo(thumbnail['id'] as int)),
                                Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 14), child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Row(children: [
                                      Expanded(child: Text('${item['name']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900))),
                                      if (canEdit) PopupMenuButton<String>(
                                        onSelected: (value) {
                                          if (value == 'edit') editItem(item);
                                          if (value == 'delete') removeItem(item);
                                          if (value == 'photo' && thumbnail['id'] != null) manageImage(thumbnail);
                                        },
                                        itemBuilder: (_) => [
                                          const PopupMenuItem(value: 'edit', child: Text('Edit details')),
                                          if (thumbnail['id'] != null) const PopupMenuItem(value: 'photo', child: Text('Manage thumbnail photo')),
                                          const PopupMenuItem(value: 'delete', child: Text('Remove from catalog')),
                                        ],
                                      ),
                                    ]),
                                    Text('SKU  ${item['sku']}  ·  MOQ  ${item['moq']}',
                                        style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                                    const SizedBox(height: 8),
                                    Text('₦${item['unit_price']} per unit',
                                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: scheme.primary)),
                                    if ((item['description'] ?? '').toString().isNotEmpty) ...[
                                      const SizedBox(height: 6),
                                      Text('${item['description']}', maxLines: 3, overflow: TextOverflow.ellipsis),
                                    ],
                                    const SizedBox(height: 6),
                                    Text('Unit size: ${item['length_cm']} × ${item['width_cm']} × ${item['height_cm']} cm',
                                        style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                                    if (images.length > 1) ...[
                                      const SizedBox(height: 10),
                                      SizedBox(height: 64, child: ListView(scrollDirection: Axis.horizontal, children: [
                                        for (final image in images)
                                          Padding(padding: const EdgeInsets.only(right: 7), child: GestureDetector(
                                            onTap: canEdit ? () => manageImage(image) : null,
                                            child: ClipRRect(borderRadius: BorderRadius.circular(9),
                                              child: SizedBox(width: 64, height: 64, child: Stack(fit: StackFit.expand, children: [
                                                photo(image['id'] as int),
                                                if (image['is_thumbnail'] == true)
                                                  const Align(alignment: Alignment.topRight, child: Icon(Icons.star, color: Colors.amber)),
                                              ])),
                                            ),
                                          )),
                                      ])),
                                    ],
                                  ],
                                )),
                              ]),
                            );
                          },
                        ),
                    ],
                  ),
                ),
    );
  }
}
), '')}.jpg';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (mounted) setState(() { loading = true; error = null; });
    try {
      final result = await widget.api.productCatalog();
      if (!mounted) return;
      setState(() { catalog = result; loading = false; _photoCache.clear(); });
    } catch (e) {
      if (!mounted) return;
      setState(() { error = e.toString(); loading = false; });
    }
  }

  void message(String value) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> importProduct() async {
    try {
      products = await widget.api.products();
    } catch (e) {
      message('Could not load inventory products: $e');
      return;
    }
    if (!mounted) return;
    int? selected;
    final choice = await showDialog<int>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Import from Products'),
          content: SizedBox(
            width: 420,
            child: DropdownButtonFormField<int>(
              value: selected,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Inventory product'),
              items: products.whereType<Map>().map((raw) {
                final row = Map<String, dynamic>.from(raw);
                return DropdownMenuItem<int>(
                  value: row['id'] as int,
                  child: Text('${row['name'] ?? 'Unnamed'} · ${row['sku'] ?? 'No SKU'}', overflow: TextOverflow.ellipsis),
                );
              }).toList(),
              onChanged: (value) => setDialogState(() => selected = value),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            FilledButton(onPressed: selected == null ? null : () => Navigator.pop(dialogContext, selected),
                child: const Text('Import product')),
          ],
        ),
      ),
    );
    if (choice == null) return;
    setState(() => busy = true);
    try {
      await widget.api.importCatalogProduct(choice);
      await load();
      message('Product imported. Catalog details are now independent from inventory.');
    } catch (e) {
      message(e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> editItem([Map<String, dynamic>? item]) async {
    final name = TextEditingController(text: '${item?['name'] ?? ''}');
    final sku = TextEditingController(text: '${item?['sku'] ?? ''}');
    final moq = TextEditingController(text: '${item?['moq'] ?? 1}');
    final price = TextEditingController(text: '${item?['unit_price'] ?? ''}');
    final length = TextEditingController(text: '${item?['length_cm'] ?? ''}');
    final width = TextEditingController(text: '${item?['width_cm'] ?? ''}');
    final height = TextEditingController(text: '${item?['height_cm'] ?? ''}');
    final description = TextEditingController(text: '${item?['description'] ?? ''}');
    final picker = ImagePicker();
    final List<XFile> picked = [];
    String? formError;
    try {
      final saved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(item == null ? 'Add catalog item' : 'Edit catalog item'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  TextField(controller: name, decoration: const InputDecoration(labelText: 'Product name *')),
                  TextField(controller: sku, decoration: const InputDecoration(labelText: 'SKU *')),
                  Row(children: [
                    Expanded(child: TextField(controller: moq, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'MOQ *'))),
                    const SizedBox(width: 10),
                    Expanded(child: TextField(controller: price, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Unit price (₦) *'))),
                  ]),
                  const SizedBox(height: 8),
                  Align(alignment: Alignment.centerLeft, child: Text('Unit dimensions (cm)', style: Theme.of(context).textTheme.labelLarge)),
                  Row(children: [
                    Expanded(child: TextField(controller: length, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Length *'))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: width, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Width *'))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: height, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Height *'))),
                  ]),
                  TextField(controller: description, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Short description (optional)')),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final images = await picker.pickMultiImage(imageQuality: 88, maxWidth: 2200);
                      if (images.isNotEmpty) setDialogState(() => picked.addAll(images));
                    },
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    label: Text(picked.isEmpty ? 'Add product photos' : 'Add more photos (${picked.length} selected)'),
                  ),
                  if (item == null && picked.isEmpty)
                    const Align(alignment: Alignment.centerLeft, child: Text('At least one photo is required.', style: TextStyle(color: Colors.red, fontSize: 12))),
                  if (picked.isNotEmpty)
                    Wrap(spacing: 6, children: [
                      for (var i = 0; i < picked.length; i++)
                        Chip(
                          avatar: const Icon(Icons.image_outlined, size: 16),
                          label: SizedBox(width: 90, child: Text(picked[i].name, overflow: TextOverflow.ellipsis)),
                          onDeleted: () => setDialogState(() => picked.removeAt(i)),
                        ),
                    ]),
                  if (formError != null)
                    Padding(padding: const EdgeInsets.only(top: 8), child: Text(formError!, style: const TextStyle(color: Colors.red))),
                ]),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
              FilledButton(
                onPressed: () {
                  if (name.text.trim().isEmpty || sku.text.trim().isEmpty || moq.text.trim().isEmpty ||
                      price.text.trim().isEmpty || length.text.trim().isEmpty || width.text.trim().isEmpty ||
                      height.text.trim().isEmpty) {
                    setDialogState(() => formError = 'Complete all required fields.');
                    return;
                  }
                  if (item == null && picked.isEmpty) {
                    setDialogState(() => formError = 'Add at least one product photo.');
                    return;
                  }
                  Navigator.pop(dialogContext, true);
                },
                child: const Text('Save item'),
              ),
            ],
          ),
        ),
      );
      if (saved != true) return;
      setState(() => busy = true);
      final payload = <String, dynamic>{
        'name': name.text.trim(), 'sku': sku.text.trim(),
        'moq': int.tryParse(moq.text) ?? 0, 'unit_price': price.text.trim(),
        'length_cm': length.text.trim(), 'width_cm': width.text.trim(),
        'height_cm': height.text.trim(), 'description': description.text.trim(),
      };
      if (item == null) {
        final images = <Map<String, dynamic>>[];
        for (var i = 0; i < picked.length; i++) {
          final file = picked[i];
          images.add({'image_base64': base64Encode(await file.readAsBytes()),
            'filename': file.name, 'is_thumbnail': i == 0});
        }
        payload['images'] = images;
        await widget.api.createCatalogItem(payload);
      } else {
        await widget.api.updateCatalogItem(item['id'] as int, payload);
        for (final file in picked) {
          final lower = file.name.toLowerCase();
          final mime = lower.endsWith('.png') ? 'image/png' : lower.endsWith('.webp') ? 'image/webp' : 'image/jpeg';
          await widget.api.addCatalogImage(item['id'] as int, await file.readAsBytes(),
              filename: file.name, mimetype: mime);
        }
      }
      await load();
      message(item == null ? 'Catalog item added.' : 'Catalog item updated.');
    } catch (e) {
      message(e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
      for (final controller in [name, sku, moq, price, length, width, height, description]) {
        controller.dispose();
      }
    }
  }

  Future<void> manageImage(Map<String, dynamic> image) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(child: Wrap(children: [
        if (image['is_thumbnail'] != true)
          ListTile(leading: const Icon(Icons.star_outline), title: const Text('Use as thumbnail'),
              onTap: () => Navigator.pop(context, 'thumbnail')),
        ListTile(leading: const Icon(Icons.delete_outline, color: Colors.red), title: const Text('Delete photo'),
            onTap: () => Navigator.pop(context, 'delete')),
      ])),
    );
    if (action == null) return;
    try {
      if (action == 'thumbnail') {
        await widget.api.setCatalogThumbnail(image['id'] as int);
      } else {
        await widget.api.deleteCatalogImage(image['id'] as int);
      }
      await load();
    } catch (e) {
      message(e.toString());
    }
  }

  Future<void> removeItem(Map<String, dynamic> item) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove catalog item?'),
        content: Text('“${item['name']}” will be removed from the catalog. Its inventory product and sales history will remain unchanged.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await widget.api.deleteCatalogItem(item['id'] as int);
      await load();
    } catch (e) {
      message(e.toString());
    }
  }

  Widget photo(int imageId) {
    final future = _photoCache.putIfAbsent(imageId, () => widget.api.catalogImage(imageId));
    return FutureBuilder<Uint8List>(
      future: future,
      builder: (context, snapshot) => snapshot.hasData
          ? Image.memory(snapshot.data!, fit: BoxFit.cover)
          : Container(color: Theme.of(context).colorScheme.surfaceContainerHighest,
              alignment: Alignment.center, child: const Icon(Icons.image_outlined)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = (catalog?['items'] as List? ?? []).whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row)).toList();
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Product Catalog')),
      floatingActionButton: canEdit ? FloatingActionButton.extended(
        onPressed: busy ? null : () => editItem(),
        icon: const Icon(Icons.add), label: const Text('Add item'),
      ) : null,
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(
                  mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.cloud_off_outlined, size: 42),
                    const SizedBox(height: 12), Text(error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12), FilledButton(onPressed: load, child: const Text('Retry')),
                  ],
                )))
              : RefreshIndicator(
                  onRefresh: load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
                    children: [
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(colors: [scheme.primary, scheme.primary.withValues(alpha: .78)]),
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Text('OMA PRODUCT COLLECTION', style: TextStyle(color: Colors.white70, fontSize: 10, letterSpacing: 1.5, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 8),
                          const Text('Your products. Presented beautifully.', style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w900)),
                          const SizedBox(height: 8),
                          Text('${catalog?['item_count'] ?? 0} catalog items · Managed independently from inventory',
                              style: const TextStyle(color: Colors.white70, fontSize: 12)),
                          const SizedBox(height: 8),
                          Text('Content last updated: ${catalog?['updated_at'] ?? 'Not yet updated'}',
                              style: const TextStyle(color: Colors.white, fontSize: 11)),
                        ]),
                      ),
                      const SizedBox(height: 14),
                      if (canEdit)
                        OutlinedButton.icon(onPressed: busy ? null : importProduct,
                            icon: const Icon(Icons.playlist_add_rounded), label: const Text('Import from Products')),
                      if (items.isEmpty)
                        Padding(padding: const EdgeInsets.symmetric(vertical: 46), child: Column(children: [
                          Icon(Icons.auto_awesome_mosaic_outlined, size: 54, color: scheme.primary),
                          const SizedBox(height: 12),
                          const Text('Your catalog starts here', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 6),
                          const Text('Add products manually or import existing inventory products.', textAlign: TextAlign.center),
                        ])),
                      if (items.isNotEmpty)
                        ReorderableListView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          buildDefaultDragHandles: canEdit,
                          itemCount: items.length,
                          onReorder: canEdit ? (oldIndex, newIndex) async {
                            if (newIndex > oldIndex) newIndex--;
                            final reordered = [...items];
                            final moved = reordered.removeAt(oldIndex);
                            reordered.insert(newIndex, moved);
                            setState(() => catalog = {...?catalog, 'items': reordered});
                            try {
                              await widget.api.reorderCatalogItems(reordered.map((e) => e['id'] as int).toList());
                              await load();
                            } catch (e) {
                              message(e.toString());
                              await load();
                            }
                          } : (_, __) {},
                          itemBuilder: (context, index) {
                            final item = items[index];
                            final images = (item['images'] as List? ?? []).whereType<Map>()
                                .map((row) => Map<String, dynamic>.from(row)).toList();
                            final thumbnail = images.firstWhere((e) => e['is_thumbnail'] == true,
                                orElse: () => images.isEmpty ? <String, dynamic>{} : images.first);
                            return Card(
                              key: ValueKey(item['id']),
                              margin: const EdgeInsets.only(bottom: 12),
                              clipBehavior: Clip.antiAlias,
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                SizedBox(height: 190, width: double.infinity,
                                  child: thumbnail['id'] == null ? const Icon(Icons.image_not_supported_outlined, size: 40)
                                      : photo(thumbnail['id'] as int)),
                                Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 14), child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Row(children: [
                                      Expanded(child: Text('${item['name']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900))),
                                      if (canEdit) PopupMenuButton<String>(
                                        onSelected: (value) {
                                          if (value == 'edit') editItem(item);
                                          if (value == 'delete') removeItem(item);
                                          if (value == 'photo' && thumbnail['id'] != null) manageImage(thumbnail);
                                        },
                                        itemBuilder: (_) => [
                                          const PopupMenuItem(value: 'edit', child: Text('Edit details')),
                                          if (thumbnail['id'] != null) const PopupMenuItem(value: 'photo', child: Text('Manage thumbnail photo')),
                                          const PopupMenuItem(value: 'delete', child: Text('Remove from catalog')),
                                        ],
                                      ),
                                    ]),
                                    Text('SKU  ${item['sku']}  ·  MOQ  ${item['moq']}',
                                        style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                                    const SizedBox(height: 8),
                                    Text('₦${item['unit_price']} per unit',
                                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: scheme.primary)),
                                    if ((item['description'] ?? '').toString().isNotEmpty) ...[
                                      const SizedBox(height: 6),
                                      Text('${item['description']}', maxLines: 3, overflow: TextOverflow.ellipsis),
                                    ],
                                    const SizedBox(height: 6),
                                    Text('Unit size: ${item['length_cm']} × ${item['width_cm']} × ${item['height_cm']} cm',
                                        style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                                    if (images.length > 1) ...[
                                      const SizedBox(height: 10),
                                      SizedBox(height: 64, child: ListView(scrollDirection: Axis.horizontal, children: [
                                        for (final image in images)
                                          Padding(padding: const EdgeInsets.only(right: 7), child: GestureDetector(
                                            onTap: canEdit ? () => manageImage(image) : null,
                                            child: ClipRRect(borderRadius: BorderRadius.circular(9),
                                              child: SizedBox(width: 64, height: 64, child: Stack(fit: StackFit.expand, children: [
                                                photo(image['id'] as int),
                                                if (image['is_thumbnail'] == true)
                                                  const Align(alignment: Alignment.topRight, child: Icon(Icons.star, color: Colors.amber)),
                                              ])),
                                            ),
                                          )),
                                      ])),
                                    ],
                                  ],
                                )),
                              ]),
                            );
                          },
                        ),
                    ],
                  ),
                ),
    );
  }
}

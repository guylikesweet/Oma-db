import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image/image.dart' as img;
import 'package:printing/printing.dart';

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
  bool loading = true;
  bool busy = false;
  String? error;
  Map<String, dynamic>? pdfArchive;
  bool archiveLoading = true;
  bool pdfBusy = false;
  String? archiveError;
  final Map<int, Future<Uint8List>> photos = {};
  bool get canEdit => AppSession.isAdmin;

  @override
  void initState() {
    super.initState();
    load();
    loadPdfArchive();
  }

  Future<void> loadPdfArchive() async {
    if (mounted) setState(() { archiveLoading = true; archiveError = null; });
    try {
      final value = await widget.api.catalogPdfs();
      if (mounted) setState(() { pdfArchive = value; archiveLoading = false; });
    } catch (e) {
      if (mounted) setState(() { archiveError = e.toString(); archiveLoading = false; });
    }
  }

  Future<void> load() async {
    if (mounted) setState(() { loading = true; error = null; });
    try {
      final value = await widget.api.productCatalog();
      if (!mounted) return;
      setState(() { catalog = value; loading = false; photos.clear(); });
      await loadPdfArchive();
    } catch (e) {
      if (mounted) setState(() { error = e.toString(); loading = false; });
    }
  }

  void notify(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<Uint8List> compress(XFile file) async {
    final decoded = img.decodeImage(await file.readAsBytes());
    if (decoded == null) throw Exception('Could not read photo ${file.name}.');
    final oriented = img.bakeOrientation(decoded);
    var resized = oriented.width > 1500 ? img.copyResize(oriented, width: 1500) : oriented;
    for (final quality in [82, 74, 66, 58]) {
      final bytes = Uint8List.fromList(img.encodeJpg(resized, quality: quality));
      if (bytes.length <= 1100 * 1024) return bytes;
    }
    resized = img.copyResize(oriented, width: 1050);
    final bytes = Uint8List.fromList(img.encodeJpg(resized, quality: 56));
    if (bytes.length > 1100 * 1024) throw Exception('Choose a smaller or clearer photo for ${file.name}.');
    return bytes;
  }

  String jpgName(String name) => '${name.split('.').first}.jpg';

  Future<void> importProduct() async {
    List<dynamic> products;
    try {
      products = await widget.api.products();
    } catch (e) {
      notify('Could not load inventory products: $e');
      return;
    }
    final moq = TextEditingController(text: '1');
    final price = TextEditingController();
    final length = TextEditingController();
    final width = TextEditingController();
    final height = TextEditingController();
    int? selected;
    try {
      if (!mounted) return;
      final result = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (ctx) => StatefulBuilder(builder: (ctx, update) => AlertDialog(
          title: const Text('Import from Products'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<int>(
                value: selected,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Choose inventory product'),
                items: products.whereType<Map>().map((raw) {
                  final p = Map<String, dynamic>.from(raw);
                  return DropdownMenuItem<int>(value: p['id'] as int,
                    child: Text('${p['name'] ?? 'Unnamed'} · ${p['sku'] ?? 'No SKU'}', overflow: TextOverflow.ellipsis));
                }).toList(),
                onChanged: (value) {
                  final p = products.whereType<Map>().map((raw) => Map<String, dynamic>.from(raw))
                      .firstWhere((row) => row['id'] == value);
                  update(() {
                    selected = value;
                    price.text = '${p['selling_price'] ?? p['cost'] ?? 0}';
                    length.text = '${p['length_cm'] ?? ''}';
                    width.text = '${p['width_cm'] ?? ''}';
                    height.text = '${p['height_cm'] ?? ''}';
                  });
                },
              ),
              if (selected != null) ...[
                const SizedBox(height: 12),
                const Align(alignment: Alignment.centerLeft,
                  child: Text('Catalog-only details', style: TextStyle(fontWeight: FontWeight.w800))),
                const SizedBox(height: 4),
                const Align(alignment: Alignment.centerLeft,
                  child: Text('These values will not change the inventory product.', style: TextStyle(fontSize: 12))),
                Row(children: [
                  Expanded(child: TextField(controller: moq, keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'MOQ'))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: price, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Unit price (₦)'))),
                ]),
                Row(children: [
                  Expanded(child: TextField(controller: length, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Length cm'))),
                  const SizedBox(width: 6),
                  Expanded(child: TextField(controller: width, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Width cm'))),
                  const SizedBox(width: 6),
                  Expanded(child: TextField(controller: height, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Height cm'))),
                ]),
              ],
            ])),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: selected == null ? null : () {
                if ([moq, price, length, width, height].any((field) => field.text.trim().isEmpty)) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(content: Text('Enter MOQ, unit price and all three dimensions.')));
                  return;
                }
                Navigator.pop(ctx, {
                  'product_id': selected,
                  'overrides': {
                    'moq': int.tryParse(moq.text) ?? 0,
                    'unit_price': price.text.trim(),
                    'length_cm': length.text.trim(),
                    'width_cm': width.text.trim(),
                    'height_cm': height.text.trim(),
                  },
                });
              },
              child: const Text('Import product'),
            ),
          ],
        )),
      );
      if (result == null) return;
      setState(() => busy = true);
      await widget.api.importCatalogProduct(
        result['product_id'] as int,
        catalogOverrides: Map<String, dynamic>.from(result['overrides'] as Map),
      );
      await load();
      notify('Imported. Catalog price, MOQ and dimensions are independent from inventory.');
    } catch (e) {
      notify(e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
      for (final controller in [moq, price, length, width, height]) {
        controller.dispose();
      }
    }
  }

  Future<void> editItem([Map<String, dynamic>? item]) async {
    final name = TextEditingController(text: '${item?['name'] ?? ''}');
    final sku = TextEditingController(text: '${item?['sku'] ?? 'Auto-generated on save'}');
    final moq = TextEditingController(text: '${item?['moq'] ?? 1}');
    final price = TextEditingController(text: '${item?['unit_price'] ?? ''}');
    final length = TextEditingController(text: '${item?['length_cm'] ?? ''}');
    final width = TextEditingController(text: '${item?['width_cm'] ?? ''}');
    final height = TextEditingController(text: '${item?['height_cm'] ?? ''}');
    final description = TextEditingController(text: '${item?['description'] ?? ''}');
    final picker = ImagePicker();
    final picked = <XFile>[];
    String? formError;
    try {
      final save = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(builder: (ctx, update) => AlertDialog(
          title: Text(item == null ? 'Add catalog item' : 'Edit catalog item'),
          content: SizedBox(width: 480, child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: 'Product name *')),
              TextField(controller: sku, readOnly: true, decoration: const InputDecoration(labelText: 'SKU (automatic)', helperText: 'OmaSales assigns a unique catalog SKU when saved.')),
              Row(children: [
                Expanded(child: TextField(controller: moq, keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'MOQ *'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: price, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Unit price (₦) *'))),
              ]),
              Align(alignment: Alignment.centerLeft, child: Text('Unit dimensions (cm)', style: Theme.of(ctx).textTheme.labelLarge)),
              Row(children: [
                Expanded(child: TextField(controller: length, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Length *'))),
                const SizedBox(width: 6),
                Expanded(child: TextField(controller: width, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Width *'))),
                const SizedBox(width: 6),
                Expanded(child: TextField(controller: height, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Height *'))),
              ]),
              TextField(controller: description, minLines: 2, maxLines: 4,
                  decoration: const InputDecoration(labelText: 'Short description (optional)')),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () async {
                  final selected = await picker.pickMultiImage(imageQuality: 88, maxWidth: 2200);
                  final room = 8 - picked.length;
                  if (selected.length > room) update(() => formError = 'You can attach up to 8 photos per item.');
                  if (room > 0) update(() => picked.addAll(selected.take(room)));
                },
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: Text(picked.isEmpty ? 'Add product photos' : 'Add more photos (${picked.length})'),
              ),
              if (item == null && picked.isEmpty)
                const Align(alignment: Alignment.centerLeft, child: Text('At least one photo is required.', style: TextStyle(color: Colors.red, fontSize: 12))),
              if (picked.isNotEmpty)
                Wrap(spacing: 5, children: [
                  for (var i = 0; i < picked.length; i++)
                    Chip(label: SizedBox(width: 90, child: Text(picked[i].name, overflow: TextOverflow.ellipsis)),
                        onDeleted: () => update(() => picked.removeAt(i))),
                ]),
              if (formError != null) Text(formError!, style: const TextStyle(color: Colors.red)),
            ],
          ))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () {
              if ([name, moq, price, length, width, height].any((c) => c.text.trim().isEmpty)) {
                update(() => formError = 'Complete all required fields.');
                return;
              }
              if (item == null && picked.isEmpty) {
                update(() => formError = 'Add at least one photo.');
                return;
              }
              Navigator.pop(ctx, true);
            }, child: const Text('Save item')),
          ],
        )),
      );
      if (save != true) return;
      setState(() => busy = true);
      final payload = <String, dynamic>{
        'name': name.text.trim(),
        'moq': int.tryParse(moq.text) ?? 0, 'unit_price': price.text.trim(),
        'length_cm': length.text.trim(), 'width_cm': width.text.trim(),
        'height_cm': height.text.trim(), 'description': description.text.trim(),
      };
      if (item == null) {
        final images = <Map<String, dynamic>>[];
        for (var i = 0; i < picked.length; i++) {
          images.add({'image_base64': base64Encode(await compress(picked[i])),
            'filename': jpgName(picked[i].name), 'is_thumbnail': i == 0});
        }
        payload['images'] = images;
        await widget.api.createCatalogItem(payload);
      } else {
        await widget.api.updateCatalogItem(item['id'] as int, payload);
        for (final file in picked) {
          await widget.api.addCatalogImage(item['id'] as int, await compress(file),
              filename: jpgName(file.name), mimetype: 'image/jpeg');
        }
      }
      await load();
      notify(item == null ? 'Catalog item added.' : 'Catalog item updated.');
    } catch (e) {
      notify(e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
      for (final controller in [name, sku, moq, price, length, width, height, description]) {
        controller.dispose();
      }
    }
  }

  Future<void> manageImage(Map<String, dynamic> image) async {
    final action = await showModalBottomSheet<String>(context: context,
      builder: (ctx) => SafeArea(child: Wrap(children: [
        if (image['is_thumbnail'] != true)
          ListTile(leading: const Icon(Icons.star_outline), title: const Text('Use as thumbnail'),
              onTap: () => Navigator.pop(ctx, 'thumbnail')),
        ListTile(leading: const Icon(Icons.delete_outline, color: Colors.red), title: const Text('Delete photo'),
            onTap: () => Navigator.pop(ctx, 'delete')),
      ])));
    if (action == null) return;
    try {
      if (action == 'thumbnail') {
        await widget.api.setCatalogThumbnail(image['id'] as int);
      } else {
        await widget.api.deleteCatalogImage(image['id'] as int);
      }
      await load();
    } catch (e) {
      notify(e.toString());
    }
  }

  Future<void> removeItem(Map<String, dynamic> item) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Remove catalog item?'),
      content: Text('“${item['name']}” will be removed from this catalog. Inventory and sales history will not be changed.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
      ],
    ));
    if (ok != true) return;
    try {
      await widget.api.deleteCatalogItem(item['id'] as int);
      await load();
    } catch (e) {
      notify(e.toString());
    }
  }


  Future<void> editMarketingProfile() async {
    final tagline = TextEditingController(text: '${catalog?['tagline'] ?? 'Making trading and financing easier.'}');
    final about = TextEditingController(text: '${catalog?['about_text'] ?? ''}');
    final email = TextEditingController(text: '${catalog?['contact_email'] ?? ''}');
    final website = TextEditingController(text: '${catalog?['website'] ?? ''}');
    try {
      final save = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('About Oma — catalog cover'),
          content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: tagline, maxLength: 240,
                decoration: const InputDecoration(labelText: 'Cover tagline')),
              TextField(controller: about, minLines: 5, maxLines: 9, maxLength: 5000,
                decoration: const InputDecoration(labelText: 'About Oma', helperText: 'This story appears on the first page; the PDF uses a concise 360-character extract.')),
              TextField(controller: email, keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Catalog contact email')),
              TextField(controller: website, keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'Website')),
            ],
          ))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save introduction')),
          ],
        ),
      );
      if (save != true) return;
      setState(() => busy = true);
      await widget.api.updateCatalogProfile({
        'tagline': tagline.text.trim(),
        'about_text': about.text.trim(),
        'contact_email': email.text.trim(),
        'website': website.text.trim(),
      });
      await load();
      notify('Oma catalog introduction updated. The catalog validity date has advanced.');
    } catch (e) {
      notify(e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
      tagline.dispose(); about.dispose(); email.dispose(); website.dispose();
    }
  }

  Future<void> previewCatalogPdf() async {
    try {
      setState(() => pdfBusy = true);
      final bytes = await widget.api.previewCatalogPdf();
      if (!mounted) return;
      await Printing.layoutPdf(
        name: 'OmaBuy-Catalog-Preview.pdf',
        onLayout: (_) async => bytes,
      );
    } catch (e) {
      notify('Could not preview catalog: $e');
    } finally {
      if (mounted) setState(() => pdfBusy = false);
    }
  }

  Future<void> generateCatalogPdf() async {
    try {
      setState(() => pdfBusy = true);
      final result = await widget.api.generateCatalogPdf();
      await loadPdfArchive();
      final pdf = Map<String, dynamic>.from(result['pdf'] as Map);
      notify('Saved catalog edition v${pdf['version']}. The archive keeps the latest 10 editions.');
      final bytes = await widget.api.downloadCatalogPdf(pdf['id'] as int);
      if (!mounted) return;
      await Printing.layoutPdf(
        name: pdf['filename']?.toString() ?? 'OmaBuy-Catalog.pdf',
        onLayout: (_) async => bytes,
      );
    } catch (e) {
      notify('Catalog PDF generation failed: $e');
    } finally {
      if (mounted) setState(() => pdfBusy = false);
    }
  }

  Future<void> downloadCatalogEdition(Map<String, dynamic> pdf) async {
    try {
      setState(() => pdfBusy = true);
      final bytes = await widget.api.downloadCatalogPdf(pdf['id'] as int);
      await Printing.sharePdf(
        bytes: bytes,
        filename: pdf['filename']?.toString() ?? 'OmaBuy-Catalog.pdf',
      );
    } catch (e) {
      notify('Could not download catalog PDF: $e');
    } finally {
      if (mounted) setState(() => pdfBusy = false);
    }
  }

  Future<void> deleteCatalogEdition(Map<String, dynamic> pdf) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete saved catalog PDF?'),
        content: Text('${pdf['filename']} will be permanently deleted from Oma server storage. This does not delete catalog products.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep PDF')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete permanently'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.deleteCatalogPdf(pdf['id'] as int);
      await loadPdfArchive();
      notify('Saved catalog PDF deleted from server storage.');
    } catch (e) {
      notify(e.toString());
    }
  }

  Widget pdfArchivePanel() {
    final rows = (pdfArchive?['pdfs'] as List? ?? [])
        .whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.picture_as_pdf_rounded, color: scheme.primary, size: 25),
            const SizedBox(width: 9),
            const Expanded(child: Text('Catalog PDF editions', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900))),
            Text('${rows.length}/10', style: TextStyle(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 5),
          Text('Preview before saving. Saved editions stay on the server; the archive automatically removes an edition once 10 newer editions exist.',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          if (canEdit) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: pdfBusy || busy ? null : editMarketingProfile,
              icon: const Icon(Icons.edit_note_rounded),
              label: const Text('Edit “About Oma” cover'),
            ),
            Row(children: [
              Expanded(child: OutlinedButton.icon(
                onPressed: pdfBusy || busy || (catalog?['item_count'] ?? 0) == 0 ? null : previewCatalogPdf,
                icon: const Icon(Icons.visibility_outlined),
                label: const Text('Preview PDF'),
              )),
              const SizedBox(width: 8),
              Expanded(child: FilledButton.icon(
                onPressed: pdfBusy || busy || (catalog?['item_count'] ?? 0) == 0 ? null : generateCatalogPdf,
                icon: pdfBusy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.auto_awesome),
                label: const Text('Generate & save'),
              )),
            ]),
          ],
          const Divider(height: 24),
          if (archiveLoading) const Center(child: Padding(
            padding: EdgeInsets.all(12), child: CircularProgressIndicator())),
          if (!archiveLoading && archiveError != null)
            Text(archiveError!, style: const TextStyle(color: Colors.red)),
          if (!archiveLoading && rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text('No saved catalog PDFs yet.', style: TextStyle(color: scheme.onSurfaceVariant)),
            ),
          for (final pdf in rows) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Container(
                width: 42, height: 48,
                decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(8)),
                child: Icon(Icons.picture_as_pdf_rounded, color: scheme.primary),
              ),
              title: Text('Edition v${pdf['version']}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(
                'Valid as of ${pdf['valid_as_of']} · Generated ${pdf['generated_at'] ?? 'unknown'}\n${pdf['item_count']} items · ${((pdf['file_size_bytes'] as num? ?? 0) / (1024 * 1024)).toStringAsFixed(2)} MB · ${pdf['is_current'] == true ? 'CURRENT' : 'OUTDATED'}',
                style: const TextStyle(fontSize: 11),
              ),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: 'Download PDF',
                  onPressed: pdfBusy ? null : () => downloadCatalogEdition(pdf),
                  icon: const Icon(Icons.download_rounded),
                ),
                if (canEdit) IconButton(
                  tooltip: 'Delete saved PDF',
                  onPressed: pdfBusy ? null : () => deleteCatalogEdition(pdf),
                  icon: const Icon(Icons.delete_outline_rounded, color: Colors.red),
                ),
              ]),
            ),
            if (pdf != rows.last) const Divider(height: 1),
          ],
          if (!archiveLoading && archiveError != null)
            Align(alignment: Alignment.centerRight, child: TextButton(
              onPressed: loadPdfArchive, child: const Text('Retry archive')),
            ),
        ]),
      ),
    );
  }

  Widget photo(int id) {
    final future = photos.putIfAbsent(id, () => widget.api.catalogImage(id));
    return FutureBuilder<Uint8List>(future: future, builder: (context, snapshot) {
      if (snapshot.hasData) return Image.memory(snapshot.data!, fit: BoxFit.cover);
      return Container(color: Theme.of(context).colorScheme.surfaceContainerHighest,
          alignment: Alignment.center, child: const Icon(Icons.image_outlined));
    });
  }

  @override
  Widget build(BuildContext context) {
    final items = (catalog?['items'] as List? ?? []).whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row)).toList();
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Product Catalog')),
      floatingActionButton: canEdit ? FloatingActionButton.extended(
        onPressed: busy ? null : () => editItem(), icon: const Icon(Icons.add), label: const Text('Add item')) : null,
      body: loading ? const Center(child: CircularProgressIndicator())
          : error != null ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(
              mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.cloud_off_outlined, size: 42), const SizedBox(height: 12),
                Text(error!, textAlign: TextAlign.center), const SizedBox(height: 12),
                FilledButton(onPressed: load, child: const Text('Retry')),
              ])))
          : RefreshIndicator(onRefresh: load, child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: [scheme.primary, scheme.primary.withValues(alpha: .78)]),
                    borderRadius: BorderRadius.circular(22)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('OMA PRODUCT COLLECTION', style: TextStyle(color: Colors.white70, fontSize: 10, letterSpacing: 1.5, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    const Text('Your products. Presented beautifully.', style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 8),
                    Text('${catalog?['item_count'] ?? 0} catalog items · Independent from inventory',
                        style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    const SizedBox(height: 8),
                    Text('Content last updated: ${catalog?['updated_at'] ?? 'Not yet updated'}',
                        style: const TextStyle(color: Colors.white, fontSize: 11)),
                  ]),
                ),
                const SizedBox(height: 14),
                pdfArchivePanel(),
                const SizedBox(height: 8),
                if (canEdit) OutlinedButton.icon(onPressed: busy ? null : importProduct,
                    icon: const Icon(Icons.playlist_add_rounded), label: const Text('Import from Products')),
                if (items.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 46),
                  child: Column(children: [
                    Icon(Icons.auto_awesome_mosaic_outlined, size: 54, color: scheme.primary),
                    const SizedBox(height: 12),
                    const Text('Your catalog starts here', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    const Text('Add products manually or import existing inventory products.', textAlign: TextAlign.center),
                  ])),
                if (items.isNotEmpty) ReorderableListView.builder(
                  shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: canEdit, itemCount: items.length,
                  onReorder: canEdit ? (oldIndex, newIndex) async {
                    if (newIndex > oldIndex) newIndex--;
                    final reordered = [...items];
                    final moved = reordered.removeAt(oldIndex);
                    reordered.insert(newIndex, moved);
                    setState(() => catalog = {...?catalog, 'items': reordered});
                    try {
                      await widget.api.reorderCatalogItems(reordered.map((e) => e['id'] as int).toList());
                      await load();
                    } catch (e) { notify(e.toString()); await load(); }
                  } : (_, __) {},
                  itemBuilder: (context, index) {
                    final item = items[index];
                    final images = (item['images'] as List? ?? []).whereType<Map>()
                        .map((row) => Map<String, dynamic>.from(row)).toList();
                    final thumb = images.firstWhere((e) => e['is_thumbnail'] == true,
                        orElse: () => images.isEmpty ? <String, dynamic>{} : images.first);
                    return Card(key: ValueKey(item['id']), margin: const EdgeInsets.only(bottom: 12),
                      clipBehavior: Clip.antiAlias, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        SizedBox(height: 190, width: double.infinity,
                            child: thumb['id'] == null ? const Icon(Icons.image_not_supported_outlined, size: 40)
                                : photo(thumb['id'] as int)),
                        Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Expanded(child: Text('${item['name']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900))),
                              if (canEdit) PopupMenuButton<String>(
                                onSelected: (value) {
                                  if (value == 'edit') editItem(item);
                                  if (value == 'delete') removeItem(item);
                                  if (value == 'photo' && thumb['id'] != null) manageImage(thumb);
                                },
                                itemBuilder: (_) => [
                                  const PopupMenuItem(value: 'edit', child: Text('Edit details')),
                                  if (thumb['id'] != null) const PopupMenuItem(value: 'photo', child: Text('Manage photos')),
                                  const PopupMenuItem(value: 'delete', child: Text('Remove from catalog')),
                                ]),
                            ]),
                            Text('SKU  ${item['sku']}  ·  MOQ  ${item['moq']}',
                                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                            const SizedBox(height: 8),
                            Text('₦${item['unit_price']} per unit',
                                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: scheme.primary)),
                            if ((item['description'] ?? '').toString().isNotEmpty) ...[
                              const SizedBox(height: 6), Text('${item['description']}', maxLines: 3, overflow: TextOverflow.ellipsis),
                            ],
                            const SizedBox(height: 6),
                            Text('Unit size: ${item['length_cm']} × ${item['width_cm']} × ${item['height_cm']} cm',
                                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                            if (images.length > 1) ...[
                              const SizedBox(height: 10),
                              SizedBox(height: 64, child: ListView(scrollDirection: Axis.horizontal,
                                children: [for (final image in images)
                                  Padding(padding: const EdgeInsets.only(right: 7),
                                    child: GestureDetector(onTap: canEdit ? () => manageImage(image) : null,
                                      child: ClipRRect(borderRadius: BorderRadius.circular(9),
                                        child: SizedBox(width: 64, height: 64, child: Stack(fit: StackFit.expand, children: [
                                          photo(image['id'] as int),
                                          if (image['is_thumbnail'] == true)
                                            const Align(alignment: Alignment.topRight, child: Icon(Icons.star, color: Colors.amber)),
                                        ])))))])),
                            ],
                          ])),
                      ]));
                  }),
              ])),
    );
  }
}

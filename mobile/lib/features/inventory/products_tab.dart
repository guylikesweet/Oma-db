
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../brand_loader.dart';
import '../../core/network_errors.dart';
import '../../core/brand_theme.dart';
import '../../data/api_client.dart';
import '../../data/app_session.dart';
import '../../data/local_database.dart';
import '../../data/sync_repository.dart';
import '../../product_photo.dart';
import 'barcode_scanner_page.dart';
import 'product_dialog.dart';

String _money(dynamic value) {
  final number = value is num ? value : num.tryParse('$value') ?? 0;
  return number.toStringAsFixed(2).replaceAllMapped(
    RegExp(r'(?<=\d)(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
}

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
  void didUpdateWidget(covariant ProductsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshKey != widget.refreshKey) {
      _catalogueFuture = _fetchCatalogue();
      _productsFuture = _load();
    }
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
                    hintText: 'Search name, SKU or barcode',
                    filled: true,
                    fillColor: scheme.surfaceContainerLowest,
                    suffixIcon: IconButton(
                      tooltip: 'Scan barcode or QR code',
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      onPressed: () async {
                        final code = await Navigator.of(context).push<String>(
                          MaterialPageRoute(
                            builder: (_) => const BarcodeScannerPage(),
                          ),
                        );
                        if (code == null || !mounted) return;
                        search.text = code;
                        setState(() {
                          q = code.trim();
                          _productsFuture = _load();
                        });
                      },
                    ),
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
                                imageVersion: p['image_updated_at']?.toString(),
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
                                const SizedBox(height: 2),
                                Icon(Icons.edit_outlined, size: 17,
                                  color: scheme.onSurfaceVariant),
                                if (AppSession.isAdmin)
                                  PopupMenuButton<String>(
                                    tooltip: 'Catalog actions',
                                    padding: EdgeInsets.zero,
                                    onSelected: (value) {
                                      if (value == 'catalog') _addToCatalog(p);
                                    },
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(
                                        value: 'catalog',
                                        child: Row(children: [
                                          Icon(Icons.playlist_add_rounded, size: 18),
                                          SizedBox(width: 8),
                                          Text('Add to Product Catalog'),
                                        ]),
                                      ),
                                    ],
                                  ),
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
      // Prefetch every thumbnail in the background. The list and detail UI
      // then render from compressed on-device files even when offline.
      unawaited(ProductPhoto.prefetchAll(widget.api, remote));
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
        .where((product) {
          final name = (product['name'] ?? '').toString().toLowerCase();
          final sku = (product['sku'] ?? '').toString().toLowerCase();
          final barcode = (product['barcode'] ?? '').toString().toLowerCase();
          final id = (product['id'] ?? '').toString().toLowerCase();
          List<String> retired = [];
          if (product['retired_skus'] is List) {
            retired = (product['retired_skus'] as List).map((value) => value.toString().toLowerCase()).toList();
          } else {
            try {
              final decoded = jsonDecode((product['retired_skus_json'] ?? '[]').toString());
              if (decoded is List) retired = decoded.map((value) => value.toString().toLowerCase()).toList();
            } catch (_) {}
          }
          return name.contains(l) ||
              sku.contains(l) ||
              barcode.contains(l) ||
              retired.any((value) => value.contains(l)) ||
              id == l;
        })
        .toList();
  }


  Future<void> _addToCatalog(Map<String, dynamic> product) async {
    final id = product['id'];
    if (id is! int) return;
    try {
      await widget.api.importCatalogProduct(id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${product['name']} added to Product Catalog.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    }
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

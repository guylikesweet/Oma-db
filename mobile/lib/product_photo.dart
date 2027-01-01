import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'data/api_client.dart';
import 'product_photo_cache.dart';

/// Offline-first product thumbnails. The image_updated_at revision from the
/// server determines whether the compressed on-device file needs replacing.
class ProductPhoto extends StatefulWidget {
  const ProductPhoto({
    super.key,
    required this.api,
    required this.productId,
    required this.hasImage,
    this.imageVersion,
    this.size = 64,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius = 16,
  });

  final ApiClient api;
  final int productId;
  final bool hasImage;
  final String? imageVersion;
  final double size;
  final double? width;
  final double? height;
  final BoxFit fit;
  final double borderRadius;

  static final Map<int, Uint8List> _memory = {};
  static final Map<int, String> _memoryVersions = {};
  static final Map<String, Future<Uint8List?>> _inFlight = {};
  static const int _maxMemoryThumbnails = 64;

  static void _remember(int id, Uint8List bytes, String version) {
    _memory.remove(id);
    _memoryVersions.remove(id);
    _memory[id] = bytes;
    _memoryVersions[id] = version;
    while (_memory.length > _maxMemoryThumbnails) {
      final oldestId = _memory.keys.first;
      _memory.remove(oldestId);
      _memoryVersions.remove(oldestId);
    }
  }
  static final Map<int, int> _versions = {};
  static final Map<int, String> _expectedVersions = {};
  static final Map<int, Future<void>> _pendingDeletes = {};

  /// Warm every catalogue thumbnail with bounded concurrency. The disk cache
  /// is authoritative; this in-memory layer is only a fast render optimization.
  static Future<void> prefetchAll(
    ApiClient api,
    Iterable<Map<String, dynamic>> products,
  ) async {
    final queue = products.where((product) {
      final id = int.tryParse('${product['id']}');
      if (id == null || id <= 0) return false;
      if (!_truthy(product['has_image'])) {
        invalidate(id);
        return false;
      }
      return true;
    }).toList(growable: false);

    var cursor = 0;
    Future<void> worker() async {
      while (true) {
        final index = cursor++;
        if (index >= queue.length) return;
        final product = queue[index];
        final id = int.parse('${product['id']}');
        final version = '${product['image_updated_at'] ?? ''}';
        await _loadCachedOrDownload(
          api, id, version, retainInMemory: false,
        );
      }
    }

    await Future.wait(
      List.generate(queue.length < 4 ? queue.length : 4, (_) => worker()),
    );
  }

  static bool _truthy(dynamic value) =>
      value == true || value == 1 || '$value'.toLowerCase() == 'true';

  /// Call after a local upload/removal so the next render fetches the new file.
  static void invalidate(int productId) {
    _memory.remove(productId);
    _memoryVersions.remove(productId);
    _expectedVersions.remove(productId);
    _versions[productId] = (_versions[productId] ?? 0) + 1;
    final deletion = ProductPhotoCache.delete(productId);
    _pendingDeletes[productId] = deletion;
    unawaited(deletion.whenComplete(() {
      if (identical(_pendingDeletes[productId], deletion)) {
        _pendingDeletes.remove(productId);
      }
    }));
  }

  static Future<Uint8List?> _loadCachedOrDownload(
    ApiClient api,
    int id,
    String version, {
    bool force = false,
    bool retainInMemory = true,
  }) {
    _expectedVersions[id] = version;
    final generation = _versions[id] ?? 0;
    final key = '$id:$version:$generation:$force';
    final existing = _inFlight[key];
    if (existing != null) return existing;
    final future = _loadImpl(
      api,
      id,
      version,
      generation: generation,
      force: force,
      retainInMemory: retainInMemory,
    );
    _inFlight[key] = future;
    return future.whenComplete(() => _inFlight.remove(key));
  }

  static Future<Uint8List?> _loadImpl(
    ApiClient api,
    int id,
    String version, {
    required int generation,
    required bool force,
    required bool retainInMemory,
  }) async {
    final pendingDelete = _pendingDeletes[id];
    if (pendingDelete != null) await pendingDelete;

    Uint8List? cached;
    String? cachedVersion;
    try {
      final stored = await ProductPhotoCache.read(id);
      if (stored != null) {
        final bytes = stored['bytes'];
        if (bytes is Uint8List) cached = bytes;
        cachedVersion = stored['revision']?.toString() ?? '';
      }
    } catch (_) {
      cached = null;
    }

    if (!force && cached != null &&
        (version.isEmpty || cachedVersion == version)) {
      if (retainInMemory) _remember(id, cached, version);
      return cached;
    }

    try {
      // The API returns a precomputed 768px high-quality JPEG, avoiding
      // repeated full-resolution photo downloads across staff devices.
      final compressed = await api.productThumbnail(id);

      // A local upload/removal or a newer server revision may have invalidated
      // this request while it was in flight. Never overwrite the newer cache.
      if ((_versions[id] ?? 0) != generation ||
          _expectedVersions[id] != version) {
        return null;
      }
      try {
        await ProductPhotoCache.write(id, compressed, version);
      } catch (_) {
        // Storage pressure must not prevent the freshly downloaded photo
        // from rendering; the cache can be retried on the next refresh.
      }
      if (retainInMemory) _remember(id, compressed, version);
      return compressed;
    } catch (_) {
      // If the server is unavailable while an image revision changes, keep
      // showing the last known good photo until the replacement can download.
      if (cached != null) {
        if (retainInMemory) _remember(id, cached, cachedVersion ?? '');
        return cached;
      }
      return null;
    }
  }

  @override
  State<ProductPhoto> createState() => _ProductPhotoState();
}

class _ProductPhotoState extends State<ProductPhoto> {
  late Future<Uint8List?> _image;
  late int _loadedGeneration;

  int get _generation => ProductPhoto._versions[widget.productId] ?? 0;

  @override
  void initState() {
    super.initState();
    _loadedGeneration = _generation;
    _image = _load();
  }

  @override
  void didUpdateWidget(covariant ProductPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.productId != widget.productId ||
        oldWidget.hasImage != widget.hasImage ||
        oldWidget.imageVersion != widget.imageVersion ||
        _loadedGeneration != _generation) {
      _loadedGeneration = _generation;
      _image = _load();
    }
  }

  Future<Uint8List?> _load({bool force = false}) async {
    if (!widget.hasImage) return null;
    final version = widget.imageVersion ?? '';
    if (!force &&
        ProductPhoto._memory.containsKey(widget.productId) &&
        ProductPhoto._memoryVersions[widget.productId] == version) {
      return ProductPhoto._memory[widget.productId];
    }
    return ProductPhoto._loadCachedOrDownload(
      widget.api,
      widget.productId,
      version,
      force: force,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: Container(
        width: widget.width ?? widget.size,
        height: widget.height ?? widget.size,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              scheme.surfaceContainerHigh,
              scheme.surfaceContainerLow,
            ],
          ),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: .7),
          ),
        ),
        child: FutureBuilder<Uint8List?>(
          future: _image,
          builder: (context, snapshot) {
            if (snapshot.data != null) {
              return Image.memory(
                snapshot.data!,
                width: widget.width?.isFinite == true ? widget.width : null,
                height: widget.height?.isFinite == true ? widget.height : null,
                fit: widget.fit,
                filterQuality: FilterQuality.high,
                errorBuilder: (_, __, ___) => _retryPlaceholder(scheme),
              );
            }
            if (snapshot.connectionState == ConnectionState.waiting) {
              return Center(
                child: SizedBox(
                  width: 17,
                  height: 17,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: scheme.primary.withValues(alpha: .65),
                  ),
                ),
              );
            }
            return _retryPlaceholder(scheme);
          },
        ),
      ),
    );
  }

  Widget _retryPlaceholder(ColorScheme scheme) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.hasImage
            ? () => setState(() => _image = _load(force: true))
            : null,
        child: Center(
          child: Icon(
            widget.hasImage
                ? Icons.refresh_rounded
                : Icons.inventory_2_rounded,
            size: widget.size * .38,
            color: scheme.onSurfaceVariant.withValues(alpha: .72),
          ),
        ),
      );
}

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import 'data/api_client.dart';

/// Disk-backed product thumbnails. The server's image_updated_at value is the
/// revision: unchanged images are rendered from disk without a network request.
class ProductPhoto extends StatefulWidget {
  const ProductPhoto({
    super.key,
    required this.api,
    required this.productId,
    required this.hasImage,
    this.imageVersion,
    this.size = 64,
    this.borderRadius = 16,
  });

  final ApiClient api;
  final int productId;
  final bool hasImage;
  final String? imageVersion;
  final double size;
  final double borderRadius;

  static final Map<int, Uint8List> _memory = {};
  static final Map<int, String> _memoryVersions = {};
  static final Map<int, Future<Uint8List?>> _inFlight = {};
  static final Map<int, int> _versions = {};
  static Future<Directory>? _directoryFuture;

  static Future<Directory> _directory() {
    return _directoryFuture ??= () async {
      final root = await getApplicationSupportDirectory();
      final directory = Directory('${root.path}/product-thumbnails');
      await directory.create(recursive: true);
      return directory;
    }();
  }

  static Future<File> _imageFile(int id) async =>
      File('${(await _directory()).path}/product-$id.jpg');

  static Future<File> _revisionFile(int id) async =>
      File('${(await _directory()).path}/product-$id.revision');

  /// Warm every product thumbnail in the background after the catalogue loads.
  /// A small concurrency limit avoids saturating mobile data or memory.
  static Future<void> prefetchAll(
    ApiClient api,
    Iterable<Map<String, dynamic>> products,
  ) async {
    final queue = products.where((p) {
      final id = int.tryParse('${p['id']}');
      if (id == null || id <= 0) return false;
      if (!_truthy(p['has_image'])) {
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
        await _loadCachedOrDownload(
          api,
          id,
          '${product['image_updated_at'] ?? ''}',
        );
      }
    }
    await Future.wait(List.generate(queue.length < 4 ? queue.length : 4, (_) => worker()));
  }

  static bool _truthy(dynamic value) =>
      value == true || value == 1 || '$value'.toLowerCase() == 'true';

  /// Invalidate after an image upload/removal performed on this device.
  static void invalidate(int productId) {
    _memory.remove(productId);
    _memoryVersions.remove(productId);
    _versions[productId] = (_versions[productId] ?? 0) + 1;
    unawaited(() async {
      try {
        final image = await _imageFile(productId);
        final revision = await _revisionFile(productId);
        if (await image.exists()) await image.delete();
        if (await revision.exists()) await revision.delete();
      } catch (_) {
        // A failed cache cleanup must never affect the saved server image.
      }
    }());
  }

  static Future<Uint8List?> _loadCachedOrDownload(
    ApiClient api,
    int id,
    String version,
  ) {
    final existing = _inFlight[id];
    if (existing != null) return existing;
    final future = _loadImpl(api, id, version);
    _inFlight[id] = future;
    return future.whenComplete(() => _inFlight.remove(id));
  }

  static Future<Uint8List?> _loadImpl(
    ApiClient api,
    int id,
    String version,
  ) async {
    Uint8List? cached;
    String? cachedVersion;
    try {
      final imageFile = await _imageFile(id);
      final revisionFile = await _revisionFile(id);
      if (await imageFile.exists()) cached = await imageFile.readAsBytes();
      if (await revisionFile.exists()) cachedVersion = await revisionFile.readAsString();
    } catch (_) {
      cached = null;
    }

    if (cached != null && (version.isEmpty || cachedVersion == version)) {
      _memory[id] = cached;
      _memoryVersions[id] = version;
      return cached;
    }

    try {
      final original = await api.productImage(id);
      final decoded = img.decodeImage(original);
      if (decoded == null) throw const FormatException('Unsupported product image.');
      final oriented = img.bakeOrientation(decoded);
      final resized = oriented.width > 768 || oriented.height > 768
          ? img.copyResize(
              oriented,
              width: oriented.width >= oriented.height ? 768 : null,
              height: oriented.height > oriented.width ? 768 : null,
              interpolation: img.Interpolation.average,
            )
          : oriented;
      // High-quality JPEG gives crisp thumbnails while taking much less space.
      final compressed = Uint8List.fromList(img.encodeJpg(resized, quality: 86));
      final imageFile = await _imageFile(id);
      final revisionFile = await _revisionFile(id);
      final temp = File('${imageFile.path}.tmp');
      await temp.writeAsBytes(compressed, flush: true);
      if (await imageFile.exists()) await imageFile.delete();
      await temp.rename(imageFile.path);
      if (version.isNotEmpty) {
        await revisionFile.writeAsString(version, flush: true);
      } else if (await revisionFile.exists()) {
        await revisionFile.delete();
      }
      _memory[id] = compressed;
      _memoryVersions[id] = version;
      return compressed;
    } catch (_) {
      // Keep the last good local photo available if the connection is down or
      // a replacement upload is temporarily unavailable.
      if (cached != null) {
        _memory[id] = cached;
        _memoryVersions[id] = cachedVersion ?? '';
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
  late int _loadedVersion;

  int get _version => ProductPhoto._versions[widget.productId] ?? 0;

  @override
  void initState() {
    super.initState();
    _loadedVersion = _version;
    _image = _load();
  }

  @override
  void didUpdateWidget(covariant ProductPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.productId != widget.productId ||
        oldWidget.hasImage != widget.hasImage ||
        oldWidget.imageVersion != widget.imageVersion ||
        _loadedVersion != _version) {
      _loadedVersion = _version;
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
      widget.imageVersion ?? '',
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [scheme.surfaceContainerHigh, scheme.surfaceContainerLow],
          ),
          border: Border.all(color: scheme.outlineVariant.withValues(alpha: .7)),
        ),
        child: FutureBuilder<Uint8List?>(
          future: _image,
          builder: (context, snap) {
            if (snap.data != null) {
              return Image.memory(
                snap.data!,
                width: widget.size,
                height: widget.size,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.high,
                errorBuilder: (_, __, ___) => _retryPlaceholder(scheme),
              );
            }
            if (snap.connectionState == ConnectionState.waiting) {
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
            widget.hasImage ? Icons.refresh_rounded : Icons.inventory_2_rounded,
            size: widget.size * .38,
            color: scheme.onSurfaceVariant.withValues(alpha: .72),
          ),
        ),
      );
}

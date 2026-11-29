import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'data/api_client.dart';

class ProductPhoto extends StatefulWidget {
  const ProductPhoto({
    super.key,
    required this.api,
    required this.productId,
    required this.hasImage,
    this.size = 64,
    this.borderRadius = 16,
  });

  final ApiClient api;
  final int productId;
  final bool hasImage;
  final double size;
  final double borderRadius;

  /// Invalidate thumbnails after an image is changed on the server.
  static final Map<int, Uint8List> _cache = {};
  static final Map<int, int> _versions = {};

  static void invalidate(int productId) {
    _cache.remove(productId);
    _versions[productId] = (_versions[productId] ?? 0) + 1;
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
    final nextVersion = _version;
    if (oldWidget.productId != widget.productId ||
        oldWidget.hasImage != widget.hasImage ||
        _loadedVersion != nextVersion) {
      _loadedVersion = nextVersion;
      _image = _load();
    }
  }

  Future<Uint8List?> _load({bool force = false}) async {
    if (!widget.hasImage) return null;
    if (!force && ProductPhoto._cache.containsKey(widget.productId)) {
      return ProductPhoto._cache[widget.productId];
    }
    try {
      final bytes = await widget.api.productImage(widget.productId);
      ProductPhoto._cache[widget.productId] = bytes;
      return bytes;
    } catch (_) {
      // Do not cache failures. A later retry or rebuild can fetch the image.
      return null;
    }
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
                errorBuilder: (_, __, ___) => _retryPlaceholder(scheme),
              );
            }
            if (snap.connectionState == ConnectionState.waiting &&
                widget.hasImage) {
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

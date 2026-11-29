import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'data/api_client.dart';

class ProductPhoto extends StatefulWidget {
  const ProductPhoto({super.key, required this.api, required this.productId,
    required this.hasImage, this.size = 64, this.borderRadius = 16});
  final ApiClient api;
  final int productId;
  final bool hasImage;
  final double size;
  final double borderRadius;
  @override State<ProductPhoto> createState() => _ProductPhotoState();
}
class _ProductPhotoState extends State<ProductPhoto> {
  static final Map<int, Uint8List> _cache = {};

  /// Call after an image upload or deletion so every thumbnail reloads the
  /// current server image rather than retaining stale bytes.
  static void invalidate(int productId) => _cache.remove(productId);
  late Future<Uint8List?> _image;
  @override void initState() { super.initState(); _image = _load(); }
  @override void didUpdateWidget(covariant ProductPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.productId != widget.productId || oldWidget.hasImage != widget.hasImage) _image = _load();
  }
  Future<Uint8List?> _load() async {
    if (!widget.hasImage) return null;
    if (_cache.containsKey(widget.productId)) return _cache[widget.productId];
    try { final bytes = await widget.api.productImage(widget.productId); _cache[widget.productId] = bytes; return bytes; }
    catch (_) { return null; }
  }
  @override Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: Container(width: widget.size, height: widget.size,
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
            colors: [scheme.surfaceContainerHigh, scheme.surfaceContainerLow]),
          border: Border.all(color: scheme.outlineVariant.withValues(alpha: .7))),
        child: FutureBuilder<Uint8List?>(future: _image, builder: (context, snap) {
          if (snap.data != null) return Image.memory(snap.data!, width: widget.size,
            height: widget.size, fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _placeholder(scheme));
          if (snap.connectionState == ConnectionState.waiting && widget.hasImage) {
            return Center(child: SizedBox(width: 17, height: 17,
              child: CircularProgressIndicator(strokeWidth: 1.8,
                color: scheme.primary.withValues(alpha: .65))));
          }
          return _placeholder(scheme);
        }),
      ),
    );
  }
  Widget _placeholder(ColorScheme scheme) => Center(child: Icon(Icons.inventory_2_rounded,
    size: widget.size * .38, color: scheme.onSurfaceVariant.withValues(alpha: .72)));
}

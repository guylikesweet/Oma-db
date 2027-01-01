import 'dart:typed_data';

import 'product_photo_cache_stub.dart'
    if (dart.library.io) 'product_photo_cache_io.dart'
    if (dart.library.html) 'product_photo_cache_web.dart' as implementation;

/// Platform-neutral thumbnail cache. Native apps persist JPEGs in the
/// application-support directory; web builds keep using their HTTP image path.
class ProductPhotoCache {
  static Future<Map<String, Object?>?> read(int productId) =>
      implementation.read(productId);

  static Future<void> write(int productId, Uint8List bytes, String revision) =>
      implementation.write(productId, bytes, revision);

  static Future<void> delete(int productId) =>
      implementation.delete(productId);
}

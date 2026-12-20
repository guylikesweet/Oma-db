import '../../domain/repositories/product_repository.dart';
import '../api_client.dart';
import '../local_database.dart';

class ProductRepositoryImpl implements ProductRepository {
  const ProductRepositoryImpl(this.local, this.api);

  final LocalDatabase local;
  final ApiClient api;

  @override
  Future<List<Map<String, dynamic>>> list({
    required bool stockedOnly,
  }) async {
    // Product image metadata is part of the live server catalogue. It can
    // change independently of ordinary stock/product sync events (for
    // example, when a photo is uploaded), so refresh it from the API before
    // returning the local catalogue used by the sale picker.
    try {
      final remote = (await api.products())
          .whereType<Map>()
          .map((raw) => Map<String, dynamic>.from(raw))
          .toList()
        ..sort((a, b) => '${a['name'] ?? ''}'.compareTo('${b['name'] ?? ''}'));
      await local.applyChanges([
        for (final product in remote)
          {
            'entity_type': 'product',
            'entity_id': product['id']?.toString() ?? '',
            'operation': 'upsert',
            'payload': product,
          },
      ]);
      // Return the fresh API objects, not SQLite's older representation.
      // This keeps has_image/image_url current after a photo is uploaded.
      return stockedOnly
          ? remote.where((p) => (p['stock'] as num? ?? 0) > 0).toList()
          : remote;
    } catch (_) {
      // Offline fallback: keep the last known local catalogue usable.
      final db = await local.db;
      return db.query(
        'products',
        where: stockedOnly ? 'stock > 0' : null,
        orderBy: 'name ASC',
      );
    }
  }
}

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
      final remote = await api.products();
      await local.applyChanges([
        for (final raw in remote)
          if (raw is Map)
            {
              'entity_type': 'product',
              'entity_id': raw['id']?.toString() ?? '',
              'operation': 'upsert',
              'payload': Map<String, dynamic>.from(raw),
            },
      ]);
    } catch (_) {
      // Keep the last known local catalogue usable while offline.
    }

    final db = await local.db;
    return db.query(
      'products',
      where: stockedOnly ? 'stock > 0' : null,
      orderBy: 'name ASC',
    );
  }
}

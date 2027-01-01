import 'dart:typed_data';

import 'package:sqflite_common/sqlite_api.dart';

import 'data/local_database.dart';

Future<Database>? _databaseFuture;
Future<void>? _tableReady;

Future<Database> _database() async {
  final database = await (_databaseFuture ??= LocalDatabase.instance.db);
  final ready = _tableReady ??= database.execute('''
    CREATE TABLE IF NOT EXISTS product_thumbnails_cache (
      product_id INTEGER PRIMARY KEY,
      revision TEXT NOT NULL DEFAULT '',
      image_bytes BLOB NOT NULL
    )
  ''');
  try {
    await ready;
  } catch (_) {
    _tableReady = null;
    rethrow;
  }
  return database;
}

Future<Map<String, Object?>?> read(int productId) async {
  final database = await _database();
  final rows = await database.query(
    'product_thumbnails_cache',
    columns: ['revision', 'image_bytes'],
    where: 'product_id = ?',
    whereArgs: [productId],
    limit: 1,
  );
  if (rows.isEmpty) return null;
  final raw = rows.first['image_bytes'];
  final bytes = raw is Uint8List
      ? raw
      : Uint8List.fromList(List<int>.from(raw as List));
  return {
    'bytes': bytes,
    'revision': rows.first['revision']?.toString() ?? '',
  };
}

Future<void> write(int productId, Uint8List bytes, String revision) async {
  final database = await _database();
  await database.rawInsert(
    'INSERT OR REPLACE INTO product_thumbnails_cache '
    '(product_id, revision, image_bytes) VALUES (?, ?, ?)',
    [productId, revision, bytes],
  );
}

Future<void> delete(int productId) async {
  try {
    final database = await _database();
    await database.delete(
      'product_thumbnails_cache',
      where: 'product_id = ?',
      whereArgs: [productId],
    );
  } catch (_) {
    // Cache cleanup must never interrupt product editing or image replacement.
  }
}

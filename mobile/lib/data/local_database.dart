import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common/sqflite.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as sqlcipher;

import 'database_file_ops_stub.dart'
    if (dart.library.io) 'database_file_ops_io.dart' as database_files;

class LocalDatabase {
  LocalDatabase._();
  static final LocalDatabase instance = LocalDatabase._();
  static const String _databaseKeyName = 'oma_local_database_key_v1';
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();

  Database? _db;
  Future<Database>? _opening;

  bool get _usesSqlCipher =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get isEncryptedAtRest => _usesSqlCipher;

  String get encryptionDescription => _usesSqlCipher
      ? 'SQLCipher encrypted; key protected by Android Keystore'
      : kIsWeb
          ? 'Browser database; SQLCipher is not active'
          : 'SQLite fallback; SQLCipher is not active';

  Future<Database> get db async {
    if (_db != null) return _db!;
    _opening ??= _openDatabase();
    try {
      _db = await _opening!;
      return _db!;
    } finally {
      _opening = null;
    }
  }

  Future<Database> _openDatabase() async {
    if (_usesSqlCipher) return _openProtectedDatabase();
    final path = kIsWeb
        ? 'oma_mobile.db'
        : p.join(await getDatabasesPath(), 'oma_mobile.db');
    return databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 12,
        onCreate: _create,
        onUpgrade: upgradeSchema,
      ),
    );
  }

  String _newDatabaseKey() {
    final bytes = List<int>.generate(32, (_) => Random.secure().nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  Future<Database> _openProtectedDatabase() async {
    final directory = await getDatabasesPath();
    final legacyPath = p.join(directory, 'oma_mobile.db');
    final encryptedPath = p.join(directory, 'oma_mobile_encrypted.db');
    final temporaryPath = '$encryptedPath.migrating';

    var key = await _secureStorage.read(key: _databaseKeyName);
    final hasKey = key != null && key.isNotEmpty;
    final encryptedExists =
        await database_files.databaseFileExists(encryptedPath);
    final legacyExists =
        await database_files.databaseFileExists(legacyPath);
    final temporaryExists =
        await database_files.databaseFileExists(temporaryPath);

    if (encryptedExists && !hasKey) {
      if (!legacyExists) {
        throw StateError(
          'OmaSales local database key is missing. The encrypted business data '
          'has been preserved; do not clear app storage or reinstall the app.',
        );
      }

      // Recover only when the original plaintext database is still present.
      // Validate it first, then retain the inaccessible ciphertext as a
      // separate backup before rebuilding with a fresh Keystore key. This
      // handles interrupted upgrades/key loss without deleting either copy.
      final legacy = await sqlcipher.openDatabase(
        legacyPath,
        password: '',
        version: 12,
        onCreate: _create,
        onUpgrade: upgradeSchema,
      );
      try {
        final integrity = await legacy.rawQuery('PRAGMA integrity_check');
        if (integrity.isEmpty ||
            integrity.first.values.first.toString().toLowerCase() != 'ok') {
          throw StateError(
            'The original plaintext recovery database failed its integrity check; '
            'both database files have been preserved.',
          );
        }
        await _tableCounts(legacy);
      } finally {
        await legacy.close();
      }

      final encryptedBackupPath = '$encryptedPath.key-unavailable-backup';
      if (await database_files.databaseFileExists(encryptedBackupPath)) {
        throw StateError(
          'OmaSales found both a plaintext recovery database and an earlier '
          'encrypted backup, but cannot safely overwrite either. Both copies '
          'have been preserved for recovery.',
        );
      }
      await database_files.renameDatabaseFile(
        encryptedPath,
        encryptedBackupPath,
      );
      if (temporaryExists) {
        await database_files.deleteDatabaseFiles(temporaryPath);
      }
      key = _newDatabaseKey();
      await _secureStorage.write(key: _databaseKeyName, value: key);
      await _migratePlaintextDatabase(
        legacyPath: legacyPath,
        encryptedPath: encryptedPath,
        temporaryPath: temporaryPath,
        key: key,
      );
      return _openEncrypted(encryptedPath, key);
    }

    if (encryptedExists) {
      // The missing-key case above either recovered from plaintext or threw.
      // Therefore an existing encrypted file reaching this branch has a key.
      final encryptionKey = key!;
      Map<String, int>? legacyCounts;
      var legacyReadable = false;
      if (legacyExists) {
        // A previous launch may have promoted the encrypted copy but stopped
        // before deleting plaintext. Compare row counts when that recovery
        // source is readable; a damaged stale plaintext copy must not prevent
        // a valid encrypted database from opening.
        Database? legacy;
        try {
          legacy = await sqlcipher.openDatabase(
            legacyPath,
            // SQLCipher must be explicitly given an empty passphrase to open
            // a legacy plaintext SQLite file. Omitting password can take a
            // different native open path and fail with open_failed.
            password: '',
            version: 12,
            onCreate: _create,
            onUpgrade: upgradeSchema,
          );
          final integrity = await legacy.rawQuery('PRAGMA integrity_check');
          if (integrity.isNotEmpty &&
              integrity.first.values.first.toString().toLowerCase() == 'ok') {
            legacyCounts = await _tableCounts(legacy);
            legacyReadable = true;
          }
        } catch (_) {
          // Keep an unreadable legacy file as a recovery artifact. It must
          // never be used as a reason to delete a possibly valid encrypted DB.
        } finally {
          await legacy?.close();
        }
      }

      // Verify cipher availability, SQLite integrity, schema version and,
      // when possible, row counts before treating this file as authoritative.
      // Rebuild only when a readable plaintext source is available. If both
      // copies are suspect, preserve them and surface the error for recovery.
      Database? recoveredDatabase;
      try {
        await _verifyEncryptedDatabase(
          encryptedPath,
          encryptionKey,
          expectedCounts: legacyReadable ? legacyCounts : null,
        );
        recoveredDatabase = await _openEncrypted(encryptedPath, encryptionKey);
      } catch (_) {
        if (!legacyReadable) rethrow;
        await database_files.deleteDatabaseFiles(encryptedPath);
      }
      if (recoveredDatabase != null) {
        if (legacyExists && legacyReadable) {
          // Remove plaintext only after the encrypted copy passes integrity
          // and row-count verification. An unreadable copy is retained.
          await database_files.deleteDatabaseFiles(legacyPath);
        }
        if (temporaryExists) {
          await database_files.deleteDatabaseFiles(temporaryPath);
        }
        return recoveredDatabase;
      }
    }

    if (!hasKey && !legacyExists) {
      if (temporaryExists) {
        throw StateError(
          'An interrupted encrypted database migration was found, but its '
          'Keystore key is unavailable. The files were preserved for recovery.',
        );
      }
      key = _newDatabaseKey();
      await _secureStorage.write(key: _databaseKeyName, value: key);
      try {
        return await _openEncrypted(encryptedPath, key);
      } catch (_) {
        // No legacy data exists on a fresh install, so a failed partial
        // create can be safely removed and retried on the next launch.
        try {
          await database_files.deleteDatabaseFiles(encryptedPath);
          await _secureStorage.delete(key: _databaseKeyName);
        } catch (_) {}
        rethrow;
      }
    }

    if (!hasKey && legacyExists) {
      key = _newDatabaseKey();
      await _secureStorage.write(key: _databaseKeyName, value: key);
    }

    if (legacyExists) {
      await _migratePlaintextDatabase(
        legacyPath: legacyPath,
        encryptedPath: encryptedPath,
        temporaryPath: temporaryPath,
        key: key!,
      );
      return _openEncrypted(encryptedPath, key);
    }

    if (temporaryExists && hasKey) {
      // Recovery for a process interruption after export but before the
      // atomic rename. Validate the complete temporary database first.
      await _verifyEncryptedDatabase(temporaryPath, key!);
      await database_files.renameDatabaseFile(
        temporaryPath,
        encryptedPath,
      );
      return _openEncrypted(encryptedPath, key);
    }

    throw StateError(
      'OmaSales has a saved local database key but no database file. '
      'The app will not create an empty database over potentially recoverable '
      'business data.',
    );
  }

  Future<Database> _openEncrypted(String path, String key) async {
    final database = await sqlcipher.openDatabase(
      path,
      password: key,
      version: 12,
      onCreate: _create,
      onUpgrade: upgradeSchema,
    );
    try {
      final cipher = await database.rawQuery('PRAGMA cipher_version');
      if (cipher.isEmpty ||
          cipher.first.values.first.toString().trim().isEmpty) {
        throw StateError('SQLCipher is not active for the local database.');
      }
      return database;
    } catch (_) {
      await database.close();
      rethrow;
    }
  }

  Future<void> _migratePlaintextDatabase({
    required String legacyPath,
    required String encryptedPath,
    required String temporaryPath,
    required String key,
  }) async {
    if (await database_files.databaseFileExists(temporaryPath)) {
      await database_files.deleteDatabaseFiles(temporaryPath);
    }

    Database? legacy;
    Database? encrypted;
    try {
      // SQLCipher can read an unkeyed/plaintext SQLite database. Open it
      // without a password so the existing versioned schema migrations run
      // before export, then capture counts from the fully upgraded source.
      legacy = await sqlcipher.openDatabase(
        legacyPath,
        // SQLCipher's documented plaintext-database passphrase is empty.
        // Passing null/omitting it is not equivalent on every native build.
        password: '',
        version: 12,
        onCreate: _create,
        onUpgrade: upgradeSchema,
      );
      final sourceCounts = await _tableCounts(legacy);

      // Export in the documented direction: create a new encrypted main
      // database, attach the existing plaintext file with an empty key, and
      // copy the attached source into the encrypted main database. This avoids
      // trying to open the plaintext file as though it were password-encrypted.
      encrypted = await sqlcipher.openDatabase(
        temporaryPath,
        password: key,
      );
      final escapedPath = legacyPath.replaceAll("'", "''");
      await encrypted.execute(
        "ATTACH DATABASE '$escapedPath' AS legacy KEY ''",
      );
      await encrypted.rawQuery(
        "SELECT sqlcipher_export('main', 'legacy')",
      );
      await encrypted.execute('PRAGMA user_version = 12');
      await encrypted.execute('DETACH DATABASE legacy');
      await encrypted.close();
      encrypted = null;
      await legacy.close();
      legacy = null;

      await _verifyEncryptedDatabase(
        temporaryPath,
        key,
        expectedCounts: sourceCounts,
      );

      // Both files are in the same private database directory, so this rename
      // is atomic on the supported mobile filesystems.
      await database_files.renameDatabaseFile(
        temporaryPath,
        encryptedPath,
      );

      // Never remove the only copy until the encrypted export has passed
      // integrity and row-count checks and has been atomically promoted.
      await database_files.deleteDatabaseFiles(legacyPath);
    } catch (_) {
      try {
        await encrypted?.close();
      } catch (_) {}
      try {
        await legacy?.close();
      } catch (_) {}
      // Preserve the original plaintext database on every failed attempt.
      // The temporary export can be safely rebuilt on the next launch.
      try {
        await database_files.deleteDatabaseFiles(temporaryPath);
      } catch (_) {}
      rethrow;
    }
  }

  Future<Map<String, int>> _tableCounts(Database database) async {
    const tables = [
      'products',
      'sales',
      'sale_items',
      'sync_queue',
      'sync_meta',
      'batches',
      'deliveries',
      'shipping',
    ];
    final counts = <String, int>{};
    for (final table in tables) {
      final rows = await database.rawQuery(
        'SELECT COUNT(*) AS row_count FROM $table',
      );
      counts[table] = (rows.first['row_count'] as num).toInt();
    }
    return counts;
  }

  Future<void> _verifyEncryptedDatabase(
    String path,
    String key, {
    Map<String, int>? expectedCounts,
  }) async {
    final database = await sqlcipher.openDatabase(path, password: key);
    try {
      final cipher = await database.rawQuery('PRAGMA cipher_version');
      if (cipher.isEmpty ||
          cipher.first.values.first.toString().trim().isEmpty) {
        throw StateError('SQLCipher did not report an active cipher.');
      }

      final integrity = await database.rawQuery('PRAGMA integrity_check');
      if (integrity.isEmpty ||
          integrity.first.values.first.toString().toLowerCase() != 'ok') {
        throw StateError('Encrypted local database integrity check failed.');
      }

      final version = await database.rawQuery('PRAGMA user_version');
      final userVersion = (version.first.values.first as num).toInt();
      if (userVersion != 12) {
        throw StateError('Encrypted local database schema version is invalid.');
      }

      final actualCounts = await _tableCounts(database);
      if (expectedCounts != null) {
        for (final entry in expectedCounts.entries) {
          if (actualCounts[entry.key] != entry.value) {
            throw StateError(
              'Encrypted local database verification failed for '
              '${entry.key}; original data has been retained.',
            );
          }
        }
      }
    } finally {
      await database.close();
    }
  }

  /// Applies every supported local SQLite schema upgrade in order.
  ///
  /// Kept as a named method so migration paths can be exercised against a
  /// real SQLite engine in automated tests.
  Future<void> upgradeSchema(
    Database database,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await database.execute('ALTER TABLE products ADD COLUMN cost TEXT');
      await database.execute('ALTER TABLE sales ADD COLUMN notes TEXT');
    }
    if (oldVersion < 3) {
      await database.execute(
        "ALTER TABLE sales ADD COLUMN local_only INTEGER NOT NULL DEFAULT 0",
      );
      await database.execute("ALTER TABLE sales ADD COLUMN sync_error TEXT");
      await database.execute(
        "ALTER TABLE sync_queue ADD COLUMN local_sale_id INTEGER",
      );
    }
    if (oldVersion < 4) {
      await database.execute(
        '''CREATE TABLE IF NOT EXISTS batches (id INTEGER PRIMARY KEY, name TEXT, status TEXT, departed_at TEXT, arrived_at TEXT, notes TEXT, created_at TEXT)''',
      );
      await database.execute(
        '''CREATE TABLE IF NOT EXISTS deliveries (id INTEGER PRIMARY KEY, method TEXT, status TEXT, is_consolidated INTEGER DEFAULT 0, consolidation_type TEXT, delivery_address TEXT, notes TEXT, created_at TEXT, shipped_at TEXT, delivered_at TEXT, package_weight_kg TEXT, package_dimensions TEXT, remarks TEXT, sale_ids_json TEXT)''',
      );
      await database.execute(
        '''CREATE TABLE IF NOT EXISTS shipping (id INTEGER PRIMARY KEY, sale_id INTEGER, courier TEXT, tracking_number TEXT, chargeable_weight_kg TEXT, total_cbm TEXT, shipping_status TEXT, shipped_at TEXT, delivered_at TEXT, notes TEXT)''',
      );
    }
    if (oldVersion < 5) {
      await database.execute(
        "ALTER TABLE sync_queue ADD COLUMN depends_on_operation_id TEXT",
      );
      await database.execute(
        "ALTER TABLE sync_queue ADD COLUMN next_attempt_at TEXT",
      );
      await database.execute(
        "ALTER TABLE sync_queue ADD COLUMN response_json TEXT",
      );
    }
    // Preserve the legacy version 6 and 7 schema upgrades. These were
    // present before SQLCipher was introduced; omitting them from the current
    // upgrade chain leaves older installations without columns used by
    // product pricing and sale workflows after an app update.
    if (oldVersion < 6) {
      await database.execute(
        "ALTER TABLE sales ADD COLUMN sale_type TEXT NOT NULL DEFAULT 'preorder'",
      );
    }
    if (oldVersion < 7) {
      await database.execute(
        'ALTER TABLE products ADD COLUMN supplier_cost TEXT',
      );
      await database.execute(
        'ALTER TABLE products ADD COLUMN inbound_shipping_cost TEXT',
      );
      await database.execute(
        'ALTER TABLE products ADD COLUMN markup_percent TEXT',
      );
      await database.execute(
        'ALTER TABLE products ADD COLUMN selling_price TEXT',
      );
    }
    if (oldVersion < 10) {
      await database.execute(
        'ALTER TABLE sale_items ADD COLUMN shared_space_eligible INTEGER NOT NULL DEFAULT 0',
      );
      await database.execute(
        'ALTER TABLE sale_items ADD COLUMN shared_space_discount_percent TEXT',
      );
      await database.execute(
        'ALTER TABLE sale_items ADD COLUMN shipping_cost_before_discount TEXT',
      );
      await database.execute(
        'ALTER TABLE sale_items ADD COLUMN shipping_discount_amount TEXT',
      );
      await database.execute(
        'ALTER TABLE sale_items ADD COLUMN actual_shipping_cost TEXT',
      );
    }
    if (oldVersion < 11) {
      for (final statement in [
        'ALTER TABLE batches ADD COLUMN transport_mode TEXT',
        'ALTER TABLE batches ADD COLUMN payment_settled_at TEXT',
        'ALTER TABLE batches ADD COLUMN sale_ids_json TEXT',
        'ALTER TABLE batches ADD COLUMN raw_json TEXT',
        'ALTER TABLE deliveries ADD COLUMN returned_at TEXT',
        'ALTER TABLE deliveries ADD COLUMN courier_name TEXT',
        'ALTER TABLE deliveries ADD COLUMN courier_phone TEXT',
        'ALTER TABLE deliveries ADD COLUMN recipient_name TEXT',
        'ALTER TABLE deliveries ADD COLUMN proof_reference TEXT',
        'ALTER TABLE deliveries ADD COLUMN failure_reason TEXT',
        'ALTER TABLE deliveries ADD COLUMN raw_json TEXT',
      ]) {
        try {
          await database.execute(statement);
        } catch (error) {
          // Older installs may already contain a column added by a partially
          // completed legacy upgrade. Ignore only that idempotent condition;
          // every other schema error must abort migration and preserve data.
          if (!error.toString().toLowerCase().contains('duplicate column name')) {
            rethrow;
          }
        }
      }
    }
    if (oldVersion < 9) {
      await database.execute(
        "ALTER TABLE products ADD COLUMN has_image INTEGER NOT NULL DEFAULT 0",
      );
    }
    if (oldVersion < 12) {
      await _createPerformanceIndexes(database);
    }
  }

  Future<void> _create(Database database, int version) async {
    await database.execute('''CREATE TABLE products (
      id INTEGER PRIMARY KEY, name TEXT NOT NULL, sku TEXT, cost TEXT,
      supplier_cost TEXT, inbound_shipping_cost TEXT, markup_percent TEXT, selling_price TEXT,
      length_cm REAL, width_cm REAL, height_cm REAL, cbm REAL,
      volumetric_kg REAL, actual_weight_kg REAL, stock INTEGER NOT NULL DEFAULT 0,
      created_at TEXT, updated_at TEXT, has_image INTEGER NOT NULL DEFAULT 0)''');
    await database.execute('''CREATE TABLE sales (
      id INTEGER PRIMARY KEY, order_id TEXT, client_operation_id TEXT,
      sale_date TEXT, customer_name TEXT, customer_phone TEXT, customer_address TEXT,
      customer_state TEXT, order_status TEXT, payment_status TEXT, notes TEXT,
      subtotal_amount TEXT, estimated_shipping_cost TEXT, actual_shipping_cost TEXT,
      shipping_payment_settled INTEGER NOT NULL DEFAULT 0, total_amount TEXT,
      batch_id INTEGER, delivery_id INTEGER, raw_json TEXT, updated_at TEXT,
      local_only INTEGER NOT NULL DEFAULT 0, sync_error TEXT,
      sale_type TEXT NOT NULL DEFAULT 'preorder')''');
    await database.execute('''CREATE TABLE sale_items (
      id INTEGER PRIMARY KEY, sale_id INTEGER NOT NULL, product_id INTEGER NOT NULL,
      product_name TEXT, qty INTEGER NOT NULL, unit_cost TEXT, unit_price TEXT,
      variant_note TEXT, line_cbm TEXT, line_volumetric_kg TEXT,
      shared_space_eligible INTEGER NOT NULL DEFAULT 0, shared_space_discount_percent TEXT,
      shipping_cost_before_discount TEXT, shipping_discount_amount TEXT, actual_shipping_cost TEXT)''');
    await database.execute('''CREATE TABLE sync_queue (
      local_id INTEGER PRIMARY KEY AUTOINCREMENT, operation_id TEXT NOT NULL UNIQUE,
      operation_type TEXT NOT NULL, payload_json TEXT NOT NULL, local_sale_id INTEGER,
      status TEXT NOT NULL DEFAULT 'pending', attempts INTEGER NOT NULL DEFAULT 0,
      last_error TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
      depends_on_operation_id TEXT, next_attempt_at TEXT, response_json TEXT)''');
    await database.execute('''CREATE TABLE sync_meta (key TEXT PRIMARY KEY, value TEXT)''');
    await database.execute('''CREATE TABLE batches (id INTEGER PRIMARY KEY, name TEXT, status TEXT, transport_mode TEXT, departed_at TEXT, arrived_at TEXT, payment_settled_at TEXT, notes TEXT, created_at TEXT, sale_ids_json TEXT, raw_json TEXT)''');
    await database.execute('''CREATE TABLE deliveries (id INTEGER PRIMARY KEY, method TEXT, status TEXT, is_consolidated INTEGER DEFAULT 0, consolidation_type TEXT, delivery_address TEXT, notes TEXT, created_at TEXT, shipped_at TEXT, delivered_at TEXT, returned_at TEXT, courier_name TEXT, courier_phone TEXT, recipient_name TEXT, proof_reference TEXT, failure_reason TEXT, package_weight_kg TEXT, package_dimensions TEXT, remarks TEXT, sale_ids_json TEXT, raw_json TEXT)''');
    await database.execute('''CREATE TABLE shipping (id INTEGER PRIMARY KEY, sale_id INTEGER, courier TEXT, tracking_number TEXT, chargeable_weight_kg TEXT, total_cbm TEXT, shipping_status TEXT, shipped_at TEXT, delivered_at TEXT, notes TEXT)''');
    await _createPerformanceIndexes(database);
  }

  Future<void> _createPerformanceIndexes(Database database) async {
    await database.execute('CREATE INDEX IF NOT EXISTS idx_products_stock ON products(stock)');
    await database.execute('CREATE INDEX IF NOT EXISTS idx_products_name ON products(name COLLATE NOCASE)');
    await database.execute('CREATE INDEX IF NOT EXISTS idx_products_sku ON products(sku)');
    await database.execute('CREATE INDEX IF NOT EXISTS idx_sales_sale_date ON sales(sale_date)');
    await database.execute('CREATE INDEX IF NOT EXISTS idx_sales_order_status ON sales(order_status)');
    await database.execute('CREATE INDEX IF NOT EXISTS idx_sales_payment_status ON sales(payment_status)');
    await database.execute('CREATE INDEX IF NOT EXISTS idx_sales_customer_phone ON sales(customer_phone)');
    await database.execute('CREATE INDEX IF NOT EXISTS idx_sales_batch_id ON sales(batch_id)');
    await database.execute('CREATE INDEX IF NOT EXISTS idx_sales_delivery_id ON sales(delivery_id)');
    await database.execute('CREATE INDEX IF NOT EXISTS idx_sale_items_sale_id ON sale_items(sale_id)');
    await database.execute('CREATE INDEX IF NOT EXISTS idx_sync_queue_status_next_attempt ON sync_queue(status, next_attempt_at)');
    await database.execute('CREATE INDEX IF NOT EXISTS idx_sync_queue_status_created ON sync_queue(status, created_at)');
  }

  Future<String?> getMeta(String key) async {
    final rows = await (await db).query('sync_meta', where: 'key = ?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : rows.first['value']?.toString();
  }

  Future<void> setMeta(String key, String value) async {
    await (await db).insert('sync_meta', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> cacheFulfilmentSnapshots({
    List<dynamic> batches = const [],
    List<dynamic> deliveries = const [],
  }) async {
    final database = await db;
    await database.transaction((txn) async {
      for (final raw in batches) {
        if (raw is Map) await _upsertBatch(txn, Map<String, dynamic>.from(raw));
      }
      for (final raw in deliveries) {
        if (raw is Map) await _upsertDelivery(txn, Map<String, dynamic>.from(raw));
      }
    });
  }

  Future<void> cacheSalesSnapshot(List<dynamic> sales) async {
    final database = await db;
    await database.transaction((txn) async {
      for (final raw in sales) {
        if (raw is! Map) continue;
        final sale = Map<String, dynamic>.from(raw);
        if (sale['id'] == null) continue;
        await _upsertSale(txn, sale);
      }
    });
  }

  Future<List<Map<String, dynamic>>> cachedSales() async {
    final rows = await (await db).query(
      'sales',
      where: 'id > 0 AND local_only = 0',
      orderBy: 'id DESC',
    );
    return rows.map((row) {
      final raw = row['raw_json']?.toString();
      if (raw != null && raw.isNotEmpty) {
        try { return Map<String, dynamic>.from(jsonDecode(raw) as Map); } catch (_) {}
      }
      return Map<String, dynamic>.from(row);
    }).toList();
  }

  Future<List<Map<String, dynamic>>> cachedBatches() async {
    final rows = await (await db).query('batches', orderBy: 'id DESC');
    return rows.map((row) {
      final raw = row['raw_json']?.toString();
      if (raw != null && raw.isNotEmpty) {
        try { return Map<String, dynamic>.from(jsonDecode(raw) as Map); } catch (_) {}
      }
      return Map<String, dynamic>.from(row);
    }).toList();
  }

  Future<List<Map<String, dynamic>>> cachedDeliveries() async {
    final rows = await (await db).query('deliveries', orderBy: 'id DESC');
    return rows.map((row) {
      final raw = row['raw_json']?.toString();
      if (raw != null && raw.isNotEmpty) {
        try { return Map<String, dynamic>.from(jsonDecode(raw) as Map); } catch (_) {}
      }
      return Map<String, dynamic>.from(row);
    }).toList();
  }

  Future<void> clearAllData() async {
    final database = await db;
    await database.transaction((txn) async {
      for (final table in ['sale_items', 'sales', 'products', 'batches', 'deliveries', 'shipping']) await txn.delete(table);
      await txn.delete('sync_queue');
      await txn.delete('sync_meta');
    });
  }

  /// Mirrors the backend's "Clear test data" tool: sales, sale items,
  /// shipping, batches and deliveries are wiped locally too, straight after
  /// a successful server-side clear. Products are left untouched (as on the
  /// server), and this does NOT touch sync_queue/sync_meta — unlike
  /// [clearAllData], this isn't a logout wipe. Needed because the server
  /// deletion doesn't reach an already-cached local copy on its own; the
  /// phone has to be told directly.
  Future<void> clearTestDataLocally() async {
    final database = await db;
    await database.transaction((txn) async {
      for (final table in ['sale_items', 'sales', 'shipping', 'deliveries', 'batches']) {
        await txn.delete(table);
      }
    });
  }

  Future<void> applyBootstrap(Map<String, dynamic> data) async {
    final database = await db;
    await database.transaction((txn) async {
      // Defensive guard: a bootstrap replaces the server-owned snapshot.
      // Never allow it to run while local operations are still queued.
      final pending = await txn.query(
        'sync_queue',
        columns: ['local_id'],
        where: "status IN ('pending', 'retry', 'failed')",
        limit: 1,
      );
      if (pending.isNotEmpty) {
        throw StateError(
          'Cannot bootstrap while offline operations are pending.',
        );
      }

      // Never wipe unsynced work during a bootstrap.
      await txn.delete('sale_items', where: 'sale_id >= 0');
      await txn.delete('sales', where: 'id >= 0');
      await txn.delete('products');
      await txn.delete('batches');
      await txn.delete('deliveries');
      await txn.delete('shipping');
      for (final raw in (data['products'] as List? ?? const [])) {
        await _upsertProduct(txn, Map<String, dynamic>.from(raw as Map));
      }
      for (final raw in (data['sales'] as List? ?? const [])) {
        await _upsertSale(txn, Map<String, dynamic>.from(raw as Map));
      }
      for (final raw in (data['batches'] as List? ?? const [])) { await _upsertBatch(txn, Map<String, dynamic>.from(raw as Map)); }
      for (final raw in (data['deliveries'] as List? ?? const [])) { await _upsertDelivery(txn, Map<String, dynamic>.from(raw as Map)); }
      for (final raw in (data['shipping'] as List? ?? const [])) { await _upsertShipping(txn, Map<String, dynamic>.from(raw as Map)); }
    });
    final cursor = data['cursor']?.toString();
    if (cursor != null) await setMeta('sync_cursor', cursor);
  }

  Future<int> nextLocalSaleId() async {
    final rows = await (await db).rawQuery('SELECT MIN(id) AS min_id FROM sales WHERE id < 0');
    final minId = rows.first['min_id'] as int?;
    return (minId ?? 0) - 1;
  }

  Future<int> createLocalSale(
    Map<String, dynamic> sale,
    List<Map<String, dynamic>> items, {
    Map<String, dynamic>? queuePayload,
    String? queueOperationType,
  }) async {
    final database = await db;
    final localId = await nextLocalSaleId();
    final now = DateTime.now().toUtc().toIso8601String();
    final isStock = sale['sale_type'] == 'stock';
    await database.transaction((txn) async {
      if (isStock) {
        // Only stocked sales are constrained by (and deduct) local stock —
        // preorders don't care what's on hand.
        // A product can be on several lines (e.g. two colours), so check the combined quantity.
        final needed = <int, int>{};
        for (final item in items) {
          final pid = item['product_id'] as int;
          needed[pid] = (needed[pid] ?? 0) + (item['qty'] as int);
        }
        for (final entry in needed.entries) {
          final rows = await txn.query('products', columns: ['stock'], where: 'id = ?', whereArgs: [entry.key], limit: 1);
          if (rows.isEmpty) throw Exception('Product no longer exists locally.');
          final stock = rows.first['stock'] as int? ?? 0;
          if (stock < entry.value) throw Exception('Not enough local stock for product #${entry.key}.');
        }
      }
      final prefix = isStock ? 'OFFSTK-' : 'OFF-';
      await txn.insert('sales', {
        'id': localId, 'order_id': '$prefix${(-localId).toString().padLeft(6, '0')}',
        'client_operation_id': sale['operation_id'], 'sale_date': now.substring(0, 10),
        'customer_name': sale['customer_name'], 'customer_phone': sale['customer_phone'],
        'customer_address': sale['customer_address'], 'customer_state': sale['customer_state'],
        'order_status': 'Pending Sync', 'payment_status': sale['payment_status'] ?? 'Paid',
        'notes': sale['notes'], 'subtotal_amount': sale['subtotal_amount']?.toString(),
        'total_amount': sale['subtotal_amount']?.toString(), 'raw_json': jsonEncode(sale),
        'updated_at': now, 'local_only': 1, 'sale_type': sale['sale_type'] ?? 'preorder',
      });
      final itemIdRows = await txn.rawQuery('SELECT MIN(id) AS min_id FROM sale_items WHERE id < 0');
      var itemId = ((itemIdRows.first['min_id'] as int?) ?? 0) - 1;
      for (final item in items) {
        final productRows = await txn.query('products', columns: ['name'], where: 'id = ?', whereArgs: [item['product_id']], limit: 1);
        final name = productRows.isEmpty ? '' : productRows.first['name'];
        await txn.insert('sale_items', {
          'id': itemId--, 'sale_id': localId, 'product_id': item['product_id'], 'product_name': name,
          'qty': item['qty'], 'unit_price': item['unit_price']?.toString(), 'variant_note': item['variant_note'],
          'shared_space_eligible': item['shared_space_eligible'] == true ? 1 : 0,
        });
        if (isStock) {
          await txn.rawUpdate('UPDATE products SET stock = stock - ? WHERE id = ?', [item['qty'], item['product_id']]);
        }
      }
      if (queuePayload != null && queueOperationType != null) {
        final op = queuePayload['operation_id']?.toString();
        if (op == null || op.isEmpty) {
          throw StateError('Queued local sales require an operation_id.');
        }
        final queuedPayload = <String, dynamic>{
          ...queuePayload,
          'operation_id': op,
          'offline_origin': true,
        };
        await txn.insert('sync_queue', {
          'operation_id': op,
          'operation_type': queueOperationType,
          'payload_json': jsonEncode(queuedPayload),
          'local_sale_id': localId,
          'status': 'pending',
          'attempts': 0,
          'created_at': now,
          'updated_at': now,
        });
      }
    });
    return localId;
  }

  Future<void> markLocalSaleError(int localSaleId, String error) async {
    await (await db).update('sales', {'sync_error': error, 'order_status': 'Sync Error'}, where: 'id = ?', whereArgs: [localSaleId]);
  }

  Future<void> removeLocalSaleAndRestoreStock(int localSaleId) async {
    final database = await db;
    await database.transaction((txn) async {
      final saleRows = await txn.query(
        'sales',
        columns: ['sale_type'],
        where: 'id = ?',
        whereArgs: [localSaleId],
        limit: 1,
      );
      final saleType = saleRows.isEmpty ? null : saleRows.first['sale_type']?.toString();
      final items = await txn.query(
        'sale_items',
        where: 'sale_id = ?',
        whereArgs: [localSaleId],
      );

      // Only a stocked sale deducted inventory locally. A preorder must not
      // add its quantities back when a failed local sale is discarded.
      if (saleType == 'stock') {
        for (final item in items) {
          await txn.rawUpdate(
            'UPDATE products SET stock = stock + ? WHERE id = ?',
            [item['qty'], item['product_id']],
          );
        }
      }

      await txn.delete('sale_items', where: 'sale_id = ?', whereArgs: [localSaleId]);
      await txn.delete('sales', where: 'id = ?', whereArgs: [localSaleId]);
    });
  }

  Future<void> deleteSyncOperation(String operationId) async {
    await (await db).delete(
      'sync_queue',
      where: 'operation_id = ?',
      whereArgs: [operationId],
    );
  }

  /// Inserts/updates one sale straight from a plain API response (e.g. the
  /// body of a successful POST /v1/sales), as opposed to [applyChanges]
  /// which expects the /v1/sync change-log envelope. Used on the web build,
  /// which creates sales directly online instead of queuing them — see
  /// SyncRepository.createSaleOnline.
  Future<void> upsertSaleFromResponse(Map<String, dynamic> sale) async {
    final database = await db;
    await database.transaction((txn) async {
      await _upsertSale(txn, sale);
      final items = sale['items'];
      if (items is List) {
        for (final raw in items) {
          if (raw is Map) {
            await _upsertSaleItem(txn, {
              ...Map<String, dynamic>.from(raw),
              'sale_id': sale['id'],
            });
          }
        }
      }
    });
  }

  Future<void> applyChanges(List<dynamic> changes) async {
    final database = await db;
    await database.transaction((txn) async {
      for (final raw in changes) {
        final change = Map<String, dynamic>.from(raw as Map);
        final type = change['entity_type']?.toString();
        final operation = change['operation']?.toString();
        final entityId = int.tryParse('${change['entity_id']}');
        final payload = change['payload'] is Map ? Map<String, dynamic>.from(change['payload']) : <String, dynamic>{};
        if (type == 'product') {
          if (operation == 'delete') await txn.delete('products', where: 'id = ?', whereArgs: [entityId]);
          else await _upsertProduct(txn, payload);
        } else if (type == 'sale') {
          if (operation == 'delete') await txn.delete('sales', where: 'id = ?', whereArgs: [entityId]);
          else await _upsertSale(txn, payload);
        } else if (type == 'sale_item') {
          if (operation == 'delete') await txn.delete('sale_items', where: 'id = ?', whereArgs: [entityId]);
          else await _upsertSaleItem(txn, payload);
        } else if (type == 'shipment_batch') {
          if (operation == 'delete') await txn.delete('batches', where: 'id = ?', whereArgs: [entityId]);
          else await _upsertBatch(txn, payload);
        } else if (type == 'delivery') {
          if (operation == 'delete') await txn.delete('deliveries', where: 'id = ?', whereArgs: [entityId]);
          else await _upsertDelivery(txn, payload);
        } else if (type == 'shipping') {
          if (operation == 'delete') await txn.delete('shipping', where: 'id = ?', whereArgs: [entityId]);
          else await _upsertShipping(txn, payload);
        }
      }
    });
  }

  Future<void> _upsertProduct(Transaction txn, Map<String, dynamic> p) async {
    await txn.insert('products', {
      'id': p['id'], 'name': p['name'] ?? '', 'sku': p['sku'], 'cost': p['cost']?.toString(),
      'supplier_cost': p['supplier_cost']?.toString() ?? p['cost']?.toString(),
      'inbound_shipping_cost': p['inbound_shipping_cost']?.toString() ?? '0',
      'markup_percent': p['markup_percent']?.toString() ?? '0',
      'selling_price': p['selling_price']?.toString() ?? '0',
      'length_cm': _num(p['length_cm']), 'width_cm': _num(p['width_cm']), 'height_cm': _num(p['height_cm']),
      'cbm': _num(p['cbm']), 'volumetric_kg': _num(p['volumetric_kg']), 'actual_weight_kg': _num(p['actual_weight_kg']),
      'stock': p['stock'] ?? 0, 'created_at': p['created_at'], 'updated_at': p['updated_at'],
      'has_image': (p['has_image'] == true || p['has_image'] == 1 || '${p['has_image']}'.toLowerCase() == 'true') ? 1 : 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _upsertSale(Transaction txn, Map<String, dynamic> s) async {
    final serverId = int.tryParse('${s['id']}');
    if (serverId == null || serverId <= 0) return;
    // A successful sync replaces the matching negative local sale by operation id.
    final opId = s['client_operation_id']?.toString();
    if (opId != null && opId.isNotEmpty) {
      final locals = await txn.query(
        'sales',
        columns: ['id'],
        where: 'client_operation_id = ? AND id < 0',
        whereArgs: [opId],
      );
      for (final row in locals) {
        final localId = row['id'] as int;

        // Rebind every queued child operation before removing the temporary
        // sale row. This is what makes "create sale offline -> change status
        // offline -> reconnect" safe: the child must use the real server ID.
        final queued = await txn.query(
          'sync_queue',
          columns: ['operation_id', 'payload_json'],
          where: 'local_sale_id = ?',
          whereArgs: [localId],
        );
        for (final queueRow in queued) {
          Map<String, dynamic> payload = {};
          try {
            payload = Map<String, dynamic>.from(
              jsonDecode(queueRow['payload_json'] as String) as Map,
            );
          } catch (_) {
            // A malformed queue entry must remain visible for the normal
            // retry/error path rather than being silently discarded.
            continue;
          }

          if (payload['sale_id'] == localId) {
            payload['sale_id'] = serverId;
          }

          final saleIds = payload['sale_ids'];
          if (saleIds is List) {
            payload['sale_ids'] = saleIds
                .map((value) => value is int && value == localId ? serverId : value)
                .toList();
          }

          await txn.update(
            'sync_queue',
            {
              'payload_json': jsonEncode(payload),
              'local_sale_id': null,
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            },
            where: 'operation_id = ?',
            whereArgs: [queueRow['operation_id']],
          );
        }

        await txn.delete('sale_items', where: 'sale_id = ?', whereArgs: [localId]);
        await txn.delete('sales', where: 'id = ?', whereArgs: [localId]);
      }
    }
    await txn.insert('sales', {
      'id': serverId, 'order_id': s['order_id'], 'client_operation_id': s['client_operation_id'],
      'sale_date': s['sale_date'], 'customer_name': s['customer_name'], 'customer_phone': s['customer_phone'],
      'customer_address': s['customer_address'], 'customer_state': s['customer_state'], 'order_status': s['order_status'],
      'payment_status': s['payment_status'], 'notes': s['notes'], 'subtotal_amount': s['subtotal_amount']?.toString(),
      'estimated_shipping_cost': s['estimated_shipping_cost']?.toString(), 'actual_shipping_cost': s['actual_shipping_cost']?.toString(),
      'shipping_payment_settled': s['shipping_payment_settled'] == true ? 1 : 0, 'total_amount': s['total_amount']?.toString(),
      'batch_id': s['batch_id'], 'delivery_id': s['delivery_id'], 'raw_json': jsonEncode(s), 'updated_at': s['created_at'], 'local_only': 0, 'sync_error': null,
      'sale_type': s['sale_type'] ?? 'preorder',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await txn.delete('sale_items', where: 'sale_id = ?', whereArgs: [serverId]);
    for (final raw in (s['items'] as List? ?? const [])) {
      final item = Map<String, dynamic>.from(raw as Map);
      await _upsertSaleItem(txn, {...item, 'sale_id': serverId});
    }
  }

  Future<void> _upsertSaleItem(Transaction txn, Map<String, dynamic> i) async {
    await txn.insert('sale_items', {
      'id': i['id'], 'sale_id': i['sale_id'], 'product_id': i['product_id'], 'product_name': i['product_name'],
      'qty': i['qty'] ?? 0, 'unit_cost': i['unit_cost']?.toString(), 'unit_price': i['unit_price']?.toString(),
      'variant_note': i['variant_note'], 'line_cbm': i['line_cbm']?.toString(), 'line_volumetric_kg': i['line_volumetric_kg']?.toString(),
      'shared_space_eligible': i['shared_space_eligible'] == true ? 1 : 0,
      'shared_space_discount_percent': i['shared_space_discount_percent']?.toString(),
      'shipping_cost_before_discount': i['shipping_cost_before_discount']?.toString(),
      'shipping_discount_amount': i['shipping_discount_amount']?.toString(),
      'actual_shipping_cost': i['actual_shipping_cost']?.toString(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _upsertBatch(Transaction txn, Map<String, dynamic> b) async {
    await txn.insert('batches', {
      'id': b['id'], 'name': b['name'], 'status': b['status'],
      'transport_mode': b['transport_mode'], 'departed_at': b['departed_at'],
      'arrived_at': b['arrived_at'], 'payment_settled_at': b['payment_settled_at'],
      'notes': b['notes'], 'created_at': b['created_at'],
      'sale_ids_json': jsonEncode(b['sale_ids'] ?? const []),
      'raw_json': jsonEncode(b),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _upsertDelivery(Transaction txn, Map<String, dynamic> d) async {
    await txn.insert('deliveries', {
      'id': d['id'], 'method': d['method'], 'status': d['status'], 'is_consolidated': d['is_consolidated'] == true ? 1 : 0,
      'consolidation_type': d['consolidation_type'], 'delivery_address': d['delivery_address'], 'notes': d['notes'],
      'created_at': d['created_at'], 'shipped_at': d['shipped_at'], 'delivered_at': d['delivered_at'],
      'returned_at': d['returned_at'], 'courier_name': d['courier_name'], 'courier_phone': d['courier_phone'],
      'recipient_name': d['recipient_name'], 'proof_reference': d['proof_reference'],
      'failure_reason': d['failure_reason'],
      'package_weight_kg': d['package_weight_kg']?.toString(), 'package_dimensions': d['package_dimensions'],
      'remarks': d['remarks'], 'sale_ids_json': jsonEncode(d['sale_ids'] ?? const []),
      'raw_json': jsonEncode(d),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> _upsertShipping(Transaction txn, Map<String, dynamic> s) async {
    await txn.insert('shipping', {
      'id': s['id'], 'sale_id': s['sale_id'], 'courier': s['courier'], 'tracking_number': s['tracking_number'],
      'chargeable_weight_kg': s['chargeable_weight_kg']?.toString(), 'total_cbm': s['total_cbm']?.toString(),
      'shipping_status': s['shipping_status'], 'shipped_at': s['shipped_at'], 'delivered_at': s['delivered_at'], 'notes': s['notes'],
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  double? _num(dynamic value) => value == null ? null : double.tryParse(value.toString());
}

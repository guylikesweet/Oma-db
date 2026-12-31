import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:oma_mobile/data/local_database.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  test('upgrades a version 1 database to version 20 without losing rows', () async {
    final database = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    try {
      await database.execute('''
        CREATE TABLE products (
          id INTEGER PRIMARY KEY,
          name TEXT NOT NULL,
          sku TEXT,
          length_cm REAL,
          width_cm REAL,
          height_cm REAL,
          cbm REAL,
          volumetric_kg REAL,
          actual_weight_kg REAL,
          stock INTEGER NOT NULL DEFAULT 0,
          created_at TEXT,
          updated_at TEXT
        )
      ''');
      await database.execute('''
        CREATE TABLE sales (
          id INTEGER PRIMARY KEY,
          order_id TEXT,
          client_operation_id TEXT,
          sale_date TEXT,
          customer_name TEXT,
          customer_phone TEXT,
          customer_address TEXT,
          customer_state TEXT,
          order_status TEXT,
          payment_status TEXT,
          subtotal_amount TEXT,
          estimated_shipping_cost TEXT,
          actual_shipping_cost TEXT,
          shipping_payment_settled INTEGER NOT NULL DEFAULT 0,
          total_amount TEXT,
          batch_id INTEGER,
          delivery_id INTEGER,
          raw_json TEXT,
          updated_at TEXT
        )
      ''');
      await database.execute('''
        CREATE TABLE sale_items (
          id INTEGER PRIMARY KEY,
          sale_id INTEGER NOT NULL,
          product_id INTEGER NOT NULL,
          product_name TEXT,
          qty INTEGER NOT NULL,
          unit_cost TEXT,
          unit_price TEXT,
          variant_note TEXT,
          line_cbm TEXT,
          line_volumetric_kg TEXT
        )
      ''');
      await database.execute('''
        CREATE TABLE sync_queue (
          local_id INTEGER PRIMARY KEY AUTOINCREMENT,
          operation_id TEXT NOT NULL UNIQUE,
          operation_type TEXT NOT NULL,
          payload_json TEXT NOT NULL,
          status TEXT NOT NULL DEFAULT 'pending',
          attempts INTEGER NOT NULL DEFAULT 0,
          last_error TEXT,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        )
      ''');
      await database.execute(
        'CREATE TABLE sync_meta (key TEXT PRIMARY KEY, value TEXT)',
      );

      await database.insert('products', {
        'id': 1,
        'name': 'Legacy product',
        'stock': 7,
      });
      await database.insert('sales', {
        'id': 21,
        'order_id': 'OLD-21',
        'sale_date': '2026-01-01',
        'customer_name': 'Legacy customer',
        'order_status': 'Pending',
        'batch_id': null,
        'delivery_id': null,
      });
      await database.insert('sale_items', {
        'id': 31,
        'sale_id': 21,
        'product_id': 1,
        'product_name': 'Legacy item',
        'qty': 2,
        'unit_price': '1200',
      });
      await database.insert('sync_queue', {
        'operation_id': 'legacy-op-1',
        'operation_type': 'create_sale',
        'payload_json': '{}',
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
      });

      await LocalDatabase.instance.upgradeSchema(database, 1, 20);

      Future<Set<String>> columns(String table) async {
        final rows = await database.rawQuery('PRAGMA table_info($table)');
        return rows.map((row) => row['name'].toString()).toSet();
      }

      final productColumns = await columns('products');
      expect(
        productColumns,
        containsAll([
          'cost',
          'supplier_cost',
          'inbound_shipping_cost',
          'markup_percent',
          'target_margin_percent',
          'selling_price',
          'has_image',
          'barcode',\n          'retired_skus_json',
        ]),
      );
      final saleColumns = await columns('sales');
      expect(
        saleColumns,
        containsAll(['notes', 'local_only', 'sync_error', 'sale_type']),
      );
      final itemColumns = await columns('sale_items');
      expect(
        itemColumns,
        containsAll([
          'shared_space_eligible',
          'shared_space_discount_percent',
          'shared_space_usable_space_percent',
          'shared_space_discount_reason',
          'shipping_cost_before_discount',
          'shipping_discount_amount',
          'actual_shipping_cost',
          'raw_json',
        ]),
      );
      final itemInfo = await database.rawQuery('PRAGMA table_info(sale_items)');
      final productIdInfo = itemInfo.singleWhere((row) => row['name'] == 'product_id');
      expect(productIdInfo['notnull'], 0);
      final queueColumns = await columns('sync_queue');
      expect(
        queueColumns,
        containsAll([
          'local_sale_id',
          'depends_on_operation_id',
          'next_attempt_at',
          'response_json',
          'rollback_applied',
          'account_id',
        ]),
      );
      expect(
        await columns('batches'),
        containsAll([
          'transport_mode',
          'payment_settled_at',
          'sale_ids_json',
          'raw_json',
        ]),
      );
      expect(
        await columns('deliveries'),
        containsAll([
          'returned_at',
          'courier_name',
          'courier_phone',
          'recipient_name',
          'proof_reference',
          'failure_reason',
          'raw_json',
        ]),
      );

      expect(
        await columns('stock_purchases_cache'),
        containsAll(['id', 'raw_json', 'updated_at']),
      );
      expect(
        await columns('inventory_lots_cache'),
        containsAll(['id', 'product_id', 'raw_json', 'updated_at']),
      );
      final product = await database.query('products', where: 'id = 1');
      final sale = await database.query('sales', where: 'id = 21');
      final item = await database.query('sale_items', where: 'id = 31');
      final queued = await database.query(
        'sync_queue',
        where: "operation_id = 'legacy-op-1'",
      );
      expect(product.single['name'], 'Legacy product');
      expect(product.single['stock'], 7);
      expect(sale.single['customer_name'], 'Legacy customer');
      expect(sale.single['sale_type'], 'preorder');
      expect(item.single['product_name'], 'Legacy item');
      expect(item.single['product_id'], 1);
      expect(queued.single['operation_id'], 'legacy-op-1');

      final indexes = await database.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index'",
      );
      final indexNames = indexes.map((row) => row['name'].toString()).toSet();
      expect(
        indexNames,
        containsAll([
          'idx_products_stock',
          'idx_products_barcode',
          'idx_sales_sale_date',
          'idx_sales_order_status',
          'idx_sales_batch_id',
          'idx_sales_delivery_id',
          'idx_sync_queue_status_next_attempt',
        ]),
      );
    } finally {
      await database.close();
    }
  });
}

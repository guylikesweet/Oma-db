import 'dart:convert';

import 'package:uuid/uuid.dart';

import 'api_client.dart';
import 'app_session.dart';
import 'local_database.dart';
import 'sync_policy.dart';
import 'package:sqflite_common/sqflite.dart';

class SyncRepository {
  SyncRepository(this.api, this.local);

  final ApiClient api;
  final LocalDatabase local;
  final _uuid = const Uuid();

  Future<int> _accountIdForQueue() async {
    final id = AppSession.userId ??
        int.tryParse(await local.getMeta('sync_account_id') ?? '');
    if (id == null || id <= 0) {
      throw StateError('Your staff account has not been verified on this device.');
    }
    return id;
  }

  Future<String> enqueue(
    String type,
    Map<String, dynamic> payload, {
    String? localSaleId,
    String? dependsOn,
  }) async {
    final op =
        (payload['operation_id']?.toString().isNotEmpty ?? false)
            ? payload['operation_id'].toString()
            : _uuid.v4();

    payload = {
      ...payload,
      'operation_id': op,
      // This marker is sent only by queued offline writes. The server uses it
      // to send a confirmation push after the operation is committed.
      'offline_origin': true,
    };

    final accountId = await _accountIdForQueue();
    final db = await local.db;
    final now = DateTime.now().toUtc().toIso8601String();

    await db.insert('sync_queue', {
      'operation_id': op,
      'account_id': accountId,
      'operation_type': type,
      'payload_json': jsonEncode(payload),
      'local_sale_id':
          localSaleId == null ? null : int.tryParse(localSaleId),
      'status': 'pending',
      'attempts': 0,
      'created_at': now,
      'updated_at': now,
      'depends_on_operation_id': dependsOn,
    });

    return op;
  }

  Future<void> bootstrapIfNeeded() async {
    if (await local.getMeta('bootstrapped') == '1') {
      return;
    }

    // A bootstrap replaces the server-owned local snapshot. Never do that
    // while offline work is queued: doing so can erase local sales/stock
    // state before those operations reach the server.
    final db = await local.db;
    final accountId = int.tryParse(await local.getMeta('sync_account_id') ?? '');
    final pending = await db.query(
      'sync_queue',
      columns: ['local_id'],
      where: "status IN ('pending', 'retry', 'failed', 'auth_required') AND account_id = ?",
      whereArgs: [accountId ?? -1],
      limit: 1,
    );
    if (pending.isNotEmpty) {
      return;
    }

    final data = await api.bootstrap();

    // applyBootstrap is transactional and advances the cursor only after the
    // snapshot has been committed successfully.
    await local.applyBootstrap(data);
    await local.setMeta('bootstrapped', '1');
  }

  Future<int> saveSaleOffline({
    required String customerName,
    required String customerPhone,
    required String customerAddress,
    String customerCity = '',
    required String customerState,
    required String paymentStatus,
    required String notes,
    required List<Map<String, dynamic>> items,
    String saleType = 'preorder',
  }) async {
    final op = _uuid.v4();
    final accountId = await _accountIdForQueue();

    var subtotal = 0.0;

    for (final item in items) {
      subtotal +=
          (double.tryParse('${item['unit_price']}') ?? 0) *
          (item['qty'] as int);
    }

    final payload = {
      'operation_id': op,
      'customer_name': customerName.trim(),
      'customer_phone': customerPhone.trim(),
      'customer_address': customerAddress.trim(),
      'customer_city': customerCity.trim(),
      'customer_state': customerState.trim(),
      'payment_status': paymentStatus,
      'notes': notes.trim(),
      'subtotal_amount': subtotal.toStringAsFixed(2),
      'sale_type': saleType,
      'items': items,
    };

    // Persist the optimistic sale and its durable sync operation in the
    // same SQLite transaction. A process kill between two separate writes
    // must never leave a local sale without a queue entry.
    final localId = await local.createLocalSale(
      payload,
      items,
      queuePayload: payload,
      queueOperationType: 'create_sale',
      accountId: accountId,
    );

    return localId;
  }

  /// Used on the web build instead of [saveSaleOffline]. The web app has no
  /// real offline mode — every "local" write there just lives in the
  /// browser tab's IndexedDB, which isn't a database anyone should rely on,
  /// so instead of queuing a placeholder sale (OFF-/OFFSTK-) and reconciling
  /// it later, this posts straight to the server and writes the real,
  /// final sale record locally the moment it comes back — nothing
  /// placeholder-shaped ever exists on screen.
  Future<Map<String, dynamic>> createSaleOnline({
    required String customerName,
    required String customerPhone,
    required String customerAddress,
    String customerCity = '',
    required String customerState,
    required String paymentStatus,
    required String notes,
    required List<Map<String, dynamic>> items,
    String saleType = 'preorder',
  }) async {
    final payload = {
      'operation_id': _uuid.v4(),
      'customer_name': customerName.trim(),
      'customer_phone': customerPhone.trim(),
      'customer_address': customerAddress.trim(),
      'customer_city': customerCity.trim(),
      'customer_state': customerState.trim(),
      'payment_status': paymentStatus,
      'notes': notes.trim(),
      'sale_type': saleType,
      'items': items,
    };

    final sale = await api.createSale(payload);
    await local.upsertSaleFromResponse(sale);
    return sale;
  }

  Future<void> saveStockAdjustment({
    required int productId,
    required int changeQty,
    required String reason,
  }) async {
    final op = _uuid.v4();
    final accountId = await _accountIdForQueue();

    final payload = {
      'operation_id': op,
      'product_id': productId,
      'change_qty': changeQty,
      'reason': reason.trim(),
      'offline_origin': true,
    };

    final db = await local.db;

    await db.transaction((txn) async {
      final rows = await txn.query(
        'products',
        columns: ['stock'],
        where: 'id = ?',
        whereArgs: [productId],
        limit: 1,
      );

      if (rows.isEmpty) {
        throw Exception('Product not found locally.');
      }

      final current = rows.first['stock'] as int? ?? 0;

      if (current + changeQty < 0) {
        throw Exception('Stock cannot go below zero.');
      }

      await txn.rawUpdate(
        'UPDATE products SET stock = stock + ? WHERE id = ?',
        [
          changeQty,
          productId,
        ],
      );

      final now = DateTime.now().toUtc().toIso8601String();

      await txn.insert(
        'sync_queue',
        {
          'operation_id': op,
          'account_id': accountId,
          'operation_type': 'stock_adjust',
          'payload_json': jsonEncode(payload),
          'status': 'pending',
          'attempts': 0,
          'created_at': now,
          'updated_at': now,
        },
      );
    });
  }

  Future<String> queueCreateBatch(
    String name,
    String notes, {
    String transportMode = 'sea',
  }) {
    return enqueue(
      'create_batch',
      {
        'name': name.trim(),
        'notes': notes.trim(),
        'transport_mode': transportMode,
      },
    );
  }

  Future<String> queueBatchSale(
    int batchId,
    int saleId,
  ) {
    return enqueue(
      'batch_sale',
      {
        'batch_id': batchId,
        'sale_id': saleId,
      },
    );
  }

  Future<String> queueBatchArrive(
    int batchId,
  ) {
    return enqueue(
      'batch_arrive',
      {
        'batch_id': batchId,
      },
    );
  }

  Future<String> queueSaleStatus(
    int saleId,
    String status,
  ) async {
    return _queueSaleMutation(
      saleId,
      {
        'sale_id': saleId,
        'status': status,
      },
      localFields: {'order_status': status},
    );
  }

  Future<String> queuePaymentStatus(
    int saleId,
    String paymentStatus,
  ) async {
    // Payment status is part of the same server mutation endpoint, but it
    // must also be reflected locally immediately when the sale has not
    // reached the server yet.
    return _queueSaleMutation(
      saleId,
      {
        'sale_id': saleId,
        'payment_status': paymentStatus,
      },
      localFields: {'payment_status': paymentStatus},
    );
  }

  Future<String> queueSettleShipping(
    int saleId,
  ) async {
    return _queueSaleMutation(
      saleId,
      {
        'sale_id': saleId,
      },
      localFields: {'shipping_payment_settled': 1},
    );
  }

  /// Queue a sale mutation against a possibly-temporary negative local sale
  /// ID. The create_sale operation is recorded as a dependency so the child
  /// operation cannot reach the server until its parent has produced a real
  /// sale ID. The payload is rebound to that real ID during reconciliation.
  Future<String> _queueSaleMutation(
    int saleId,
    Map<String, dynamic> payload, {
    required Map<String, dynamic> localFields,
  }) async {
    String? dependency;
    int? localSaleId;

    final db = await local.db;
    if (saleId < 0) {
      final rows = await db.query(
        'sales',
        columns: ['client_operation_id'],
        where: 'id = ?',
        whereArgs: [saleId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('The local sale no longer exists.');
      }
      dependency = rows.first['client_operation_id']?.toString();
      if (dependency == null || dependency.isEmpty) {
        throw StateError('The local sale has no sync operation.');
      }
      localSaleId = saleId;
    }

    // The optimistic local mutation and its durable queue entry are one
    // SQLite transaction. A process kill cannot leave a changed sale with no
    // corresponding server operation (or a queue entry with no local state).
    final op = _uuid.v4();
    final accountId = await _accountIdForQueue();
    final queuedPayload = <String, dynamic>{
      ...payload,
      'operation_id': op,
      'offline_origin': true,
    };
    final now = DateTime.now().toUtc().toIso8601String();

    await db.transaction((txn) async {
      final exists = await txn.query(
        'sales',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [saleId],
        limit: 1,
      );
      if (exists.isEmpty) {
        throw StateError('The sale no longer exists locally.');
      }

      await txn.update(
        'sales',
        localFields,
        where: 'id = ?',
        whereArgs: [saleId],
      );

      await txn.insert('sync_queue', {
        'operation_id': op,
        'account_id': accountId,
        'operation_type': 'sale_status',
        'payload_json': jsonEncode(queuedPayload),
        'local_sale_id': localSaleId,
        'status': 'pending',
        'attempts': 0,
        'created_at': now,
        'updated_at': now,
        'depends_on_operation_id': dependency,
      });
    });

    return op;
  }

  Future<String> queueCreateDelivery({
    required List<int> saleIds,
    required String method,
    String? consolidationType,
    String? address,
    String? notes,
  }) async {
    final dependencies = <String>[];
    final db = await local.db;

    for (final saleId in saleIds) {
      if (saleId >= 0) continue;
      final rows = await db.query(
        'sales',
        columns: ['client_operation_id'],
        where: 'id = ?',
        whereArgs: [saleId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('A selected local sale no longer exists.');
      }
      final dep = rows.first['client_operation_id']?.toString();
      if (dep == null || dep.isEmpty) {
        throw StateError('A selected local sale has no sync operation.');
      }
      dependencies.add(dep);
    }

    // The queue schema has one explicit dependency slot. Keep the last
    // parent there, while LocalDatabase independently rebinds every negative
    // sale ID in sale_ids as each parent syncs. _hasUnresolvedSaleReference
    // prevents this delivery from being sent until every parent is reconciled.
    final dependency = dependencies.isEmpty ? null : dependencies.last;
    return enqueue(
      'create_delivery',
      {
        'sale_ids': saleIds,
        'method': method,
        'consolidation_type': consolidationType,
        'delivery_address': address,
        'notes': notes,
      },
      dependsOn: dependency,
    );
  }

  Future<String> queueDeliveryStatus(
    int deliveryId,
    String status, {
    Map<String, dynamic> fields = const {},
  }) {
    return enqueue(
      'delivery_status',
      {
        'delivery_id': deliveryId,
        'status': status,
        ...fields,
      },
    );
  }

  Future<String> queueCreateShipping({
    required int saleId,
    required String courier,
    required String trackingNumber,
    String? notes,
  }) {
    return enqueue(
      'create_shipping',
      {
        'sale_id': saleId,
        'courier': courier,
        'tracking_number': trackingNumber,
        'notes': notes,
      },
    );
  }

  Future<String> queueUpdateShipping(
    int shippingId,
    Map<String, dynamic> fields,
  ) {
    return enqueue(
      'update_shipping',
      {
        'shipping_id': shippingId,
        ...fields,
      },
    );
  }

  Future<Map<String, dynamic>> createProductOnline({
    required String name,
    String? sku,
    String? barcode,
    String? cost,
    String? supplierCost,
    String? inboundShippingCost,
    String? markupPercent,
    String? targetMarginPercent,
    String? sellingPrice,
    String? lengthCm,
    String? widthCm,
    String? heightCm,
    String? actualWeightKg,
    int stock = 0,
  }) async {
    final payload = {
      'operation_id': _uuid.v4(),
      'name': name.trim(),
      'sku': sku?.trim(),
      'barcode': barcode?.trim(),
      'cost': cost,
      'supplier_cost': supplierCost ?? cost,
      'inbound_shipping_cost': inboundShippingCost ?? '0',
      'markup_percent': markupPercent ?? '0',
      'target_margin_percent': targetMarginPercent,
      'selling_price': sellingPrice ?? '0',
      'length_cm': lengthCm,
      'width_cm': widthCm,
      'height_cm': heightCm,
      'actual_weight_kg': actualWeightKg,
      'stock': stock,
    };

    final result = await api.createProduct(payload);

    await local.applyChanges([
      {
        'entity_type': 'product',
        'entity_id': result['id']?.toString() ?? '',
        'operation': 'upsert',
        'payload': result,
      },
    ]);

    return result;
  }

  Future<Map<String, dynamic>> updateProductOnline(
    int id,
    Map<String, dynamic> fields,
  ) async {
    final result = await api.updateProduct(
      id,
      {
        'operation_id': _uuid.v4(),
        ...fields,
      },
    );

    await local.applyChanges([
      {
        'entity_type': 'product',
        'entity_id': result['id']?.toString() ?? '',
        'operation': 'upsert',
        'payload': result,
      },
    ]);

    return result;
  }


  Future<Map<String, dynamic>> generateOmaSkuOnline(int id) async {
    final result = await api.generateOmaSku(
      id,
      operationId: _uuid.v4(),
    );
    await local.applyChanges([
      {
        'entity_type': 'product',
        'entity_id': result['id']?.toString() ?? '',
        'operation': 'upsert',
        'payload': result,
      },
    ]);
    return result;
  }

  Future<void> recoverServerConfirmedUnownedOperations(int accountId) async {
    final db = await local.db;
    while (true) {
      final rows = await db.query(
        'sync_queue',
        columns: ['operation_id'],
        where: "account_id IS NULL AND status != 'synced'",
        orderBy: 'local_id ASC',
        limit: 100,
      );
      final operationIds = rows
          .map((row) => row['operation_id']?.toString() ?? '')
          .where((value) => value.isNotEmpty)
          .toList();
      if (operationIds.isEmpty) return;

      final confirmed = await api.completedOperationIds(operationIds);
      if (confirmed.isEmpty) return;

      final placeholders = List.filled(confirmed.length, '?').join(',');
      await db.update(
        'sync_queue',
        {
          'account_id': accountId,
          'status': 'retry',
          'last_error': null,
          'next_attempt_at': null,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: "account_id IS NULL AND operation_id IN ($placeholders)",
        whereArgs: confirmed.toList(),
      );
    }
  }

  Future<SyncResult> syncOnce() async {
    final lease = await _acquireSyncLease();
    if (!lease.acquired) {
      return SyncResult(completed: 0, downloaded: 0, cursor: lease.cursor);
    }
    try {
      return await _syncOnceUnlocked();
    } finally {
      await _releaseSyncLease(lease.token);
    }
  }

  Future<SyncResult> _syncOnceUnlocked() async {
    late Map<String, dynamic> identity;
    try {
      identity = await api.me();
    } on ApiException catch (error) {
      if (SyncPolicy.isAuthenticationError(error)) {
        final savedAccountId = AppSession.userId ??
            int.tryParse(await local.getMeta('sync_account_id') ?? '');
        if (savedAccountId != null) {
          final db = await local.db;
          await db.update(
            'sync_queue',
            {
              'status': 'auth_required',
              'last_error': error.toString(),
              'next_attempt_at': null,
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            },
            where: "status IN ('pending','retry') AND account_id = ?",
            whereArgs: [savedAccountId],
          );
        }
      }
      rethrow;
    }
    final accountId = int.tryParse('${identity['id'] ?? ''}');
    if (accountId == null || accountId <= 0) {
      throw StateError('The authenticated staff account could not be identified.');
    }
    // A prior request may have committed on the server while its response
    // was lost. Ask the authenticated user's idempotency ledger before treating
    // ownerless legacy queue rows as unsynced. Only server-confirmed operations
    // are assigned to this account; they are retried normally so the existing
    // idempotent replay path can reconcile local IDs and cached records.
    await recoverServerConfirmedUnownedOperations(accountId);

    final accountReady = await local.ensureAccountScope(accountId);
    if (!accountReady) {
      // Keep this account's workspace usable. Do not sync or bootstrap over
      // ambiguous queued work, and never delete/reassign those records here.
      // The sign-in lockout was removed in AppShell; this is now a sync-only
      // safety boundary rather than an authentication or navigation blocker.
      throw StateError(
        'Background sync is paused because some queued work needs account ownership review. '
        'Your local records have been retained. Contact the administrator to reconcile the queue.',
      );
    }
    await bootstrapIfNeeded();

    final db = await local.db;

    // Operations rejected only because the bearer session expired are held
    // safely until a fresh authenticated session is available. Do not retry
    // them in a tight background loop with a known-invalid token.
    final authBlocked = await db.query(
      'sync_queue',
      columns: ['local_id'],
      where: "status = 'auth_required' AND account_id = ?",
      whereArgs: [accountId],
      limit: 1,
    );
    if (authBlocked.isNotEmpty) {
      await api.me();
      await db.update(
        'sync_queue',
        {
          'status': 'retry',
          'last_error': null,
          'next_attempt_at': null,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: "status = 'auth_required' AND account_id = ?",
        whereArgs: [accountId],
      );
    }

    final now = DateTime.now().toUtc();

    final rows = await db.query(
      'sync_queue',
      where:
          "status IN ('pending','retry') "
          "AND account_id = ? "
          "AND (next_attempt_at IS NULL OR next_attempt_at <= ?)",
      whereArgs: [
        accountId,
        now.toIso8601String(),
      ],
      orderBy: 'local_id ASC',
      limit: 50,
    );

    int completed = 0;

    for (final queuedRow in rows) {
      final op = queuedRow['operation_id'].toString();

      final currentRows = await db.query(
        'sync_queue',
        where: 'operation_id = ?',
        whereArgs: [op],
        limit: 1,
      );
      if (currentRows.isEmpty) continue;
      final row = currentRows.first;
      if (row['status'] == 'synced') continue;

      final dependency =
          row['depends_on_operation_id']?.toString();

      if (dependency != null && dependency.isNotEmpty) {
        final dep = await db.query(
          'sync_queue',
          columns: ['status'],
          where: 'operation_id = ?',
          whereArgs: [dependency],
          limit: 1,
        );

        // A dependent operation must never be sent if its prerequisite is
        // missing or has not completed. A missing prerequisite is normally
        // only possible after local data was cleared, and sending the child
        // anyway could create a server-side record with invalid references.
        if (dep.isEmpty || dep.first['status'] != 'synced') {
          continue;
        }
      }

      final type = row['operation_type'].toString();
      Map<String, dynamic> payload = {};

      try {
        final decodedPayload = jsonDecode(row['payload_json'] as String);
        if (decodedPayload is! Map) {
          throw const FormatException('Queued operation payload is not a JSON object.');
        }
        payload = Map<String, dynamic>.from(decodedPayload);

        // Temporary negative sale IDs are local-only. Even when an
        // operation has a dependency marker, inspect the actual payload too:
        // this prevents a multi-sale delivery or any malformed dependent
        // operation from reaching the server before every referenced sale has
        // been reconciled to a real server ID.
        if (_hasUnresolvedSaleReference(payload)) {
          continue;
        }

        dynamic response;

        if (type == 'create_sale') {
          response = await api.createSale(payload);
        } else if (type == 'stock_adjust') {
          response = await api.stockAdjust(payload);
        } else if (type == 'create_batch') {
          response = await api.createBatch(payload);
                } else if (type == 'batch_sale') {
          response = await api.addSaleToBatch(
            payload['batch_id'] as int,
            payload['sale_id'] as int,
            {
              'operation_id': op,
            },
          );
        } else if (type == 'batch_arrive') {
          response = await api.arriveBatch(
            payload['batch_id'] as int,
            {
              'operation_id': op,
            },
          );
        } else if (type == 'sale_status') {
          response = await api.updateSaleStatus(
            payload['sale_id'] as int,
            payload,
          );
        } else if (type == 'settle_shipping') {
          response = await api.settleShipping(
            payload['sale_id'] as int,
            {
              'operation_id': op,
            },
          );
        } else if (type == 'create_delivery') {
          response = await api.createDelivery(payload);
        } else if (type == 'delivery_status') {
          response = await api.updateDeliveryStatus(
            payload['delivery_id'] as int,
            payload,
          );
        } else if (type == 'create_shipping') {
          response = await api.createShipping(payload);
        } else if (type == 'update_shipping') {
          response = await api.updateShipping(
            payload['shipping_id'] as int,
            payload,
          );
        } else {
          throw Exception(
            'Unsupported queued operation: $type',
          );
        }

        if (response is Map) {
          final m = Map<String, dynamic>.from(response);

          final entityType =
              type.contains('delivery')
                  ? 'delivery'
                  : type.contains('shipping') ||
                          type.contains('settle_shipping')
                      ? (type == 'settle_shipping'
                          ? 'sale'
                          : 'shipping')
                      : type.contains('batch')
                          ? 'shipment_batch'
                          : type == 'stock_adjust'
                              ? 'product'
                              : type.contains('sale')
                                  ? 'sale'
                                  : null;

          if (entityType != null) {
            await local.applyChanges([
              {
                'entity_type': entityType,
                'entity_id':
                    m['id']?.toString() ?? '',
                'operation': 'upsert',
                'payload': m,
              },
            ]);
          }

          await db.update(
            'sync_queue',
            {
              'status': 'synced',
              'last_error': null,
              'response_json': jsonEncode(m),
              'updated_at':
                  DateTime.now()
                      .toUtc()
                      .toIso8601String(),
            },
            where: 'operation_id = ?',
            whereArgs: [op],
          );
        } else {
          await db.update(
            'sync_queue',
            {
              'status': 'synced',
              'last_error': null,
              'updated_at':
                  DateTime.now()
                      .toUtc()
                      .toIso8601String(),
            },
            where: 'operation_id = ?',
            whereArgs: [op],
          );
        }

        completed++;
      } catch (e) {
        final attempts =
            (row['attempts'] as int? ?? 0) + 1;

        final errorText = e.toString();

        final authenticationRequired = SyncPolicy.isAuthenticationError(e);
        final permanent = SyncPolicy.isPermanentError(e);
        final delay = SyncPolicy.retryDelay(attempts).inSeconds;

        await db.update(
          'sync_queue',
          {
            'status': authenticationRequired
                ? 'auth_required'
                : permanent ? 'failed' : 'retry',
            'attempts': attempts,
            'last_error': errorText,
            'next_attempt_at': authenticationRequired
                ? null
                : DateTime.now()
                    .toUtc()
                    .add(Duration(seconds: delay))
                    .toIso8601String(),
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
          where: 'operation_id = ?',
          whereArgs: [op],
        );

        final localSaleId =
            row['local_sale_id'] as int?;

        if (permanent && localSaleId != null) {
          await local.markLocalSaleError(
            localSaleId,
            errorText,
          );
        }

        // A queued stock adjustment is applied optimistically to the local
        // inventory before it reaches the server. If the server permanently
        // rejects it, undo that optimistic change; otherwise local stock can
        // remain wrong until a later full bootstrap.
        if (permanent && type == 'stock_adjust') {
          await rollbackFailedStockAdjustment(payload, operationId: op);
        }

        if (!permanent || authenticationRequired) {
          break;
        }
      }
    }

    var cursor =
        int.tryParse(
              await local.getMeta('sync_cursor') ?? '',
            ) ??
            0;

    var downloaded = 0;
    var more = true;
    var syncPages = 0;

    while (more) {
      syncPages++;
      if (syncPages > 100) {
        throw StateError('The server returned too many sync pages without completing reconciliation.');
      }
      final result = await api.sync(cursor);

      final changes = List<dynamic>.from(
        result['changes'] as List? ?? const [],
      );

      if (changes.isNotEmpty) {
        await local.applyChanges(changes);
        downloaded += changes.length;
      }

      final nextCursor = int.tryParse(
            '${result['next_cursor'] ?? result['cursor'] ?? cursor}',
          ) ?? cursor;
      more = result['has_more'] == true;
      if (!SyncPolicy.hasValidCursorProgress(cursor, nextCursor, more)) {
        throw StateError('The server sync cursor did not advance while more changes were reported.');
      }
      cursor = nextCursor;

      await local.setMeta(
        'sync_cursor',
        '$cursor',
      );
    }

    return SyncResult(
      completed: completed,
      downloaded: downloaded,
      cursor: cursor,
    );
  }

  Future<_SyncLease> _acquireSyncLease() async {
    final db = await local.db;
    final now = DateTime.now().millisecondsSinceEpoch;
    final until = now + const Duration(minutes: 10).inMilliseconds;
    final token = now.toString() + '-' + _uuid.v4();

    await db.transaction((txn) async {
      await txn.insert(
        'sync_meta',
        {'key': 'sync_lease_until', 'value': '0'},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      await txn.insert(
        'sync_meta',
        {'key': 'sync_lease_token', 'value': ''},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    });

    final claimed = await db.rawUpdate(
      'UPDATE sync_meta SET value = ? WHERE key = ? AND CAST(value AS INTEGER) < ?',
      [until.toString(), 'sync_lease_until', now],
    );
    if (claimed == 0) {
      final cursor = int.tryParse(await local.getMeta('sync_cursor') ?? '') ?? 0;
      return _SyncLease(acquired: false, token: token, cursor: cursor);
    }

    await db.update(
      'sync_meta',
      {'value': token},
      where: 'key = ?',
      whereArgs: ['sync_lease_token'],
    );
    return _SyncLease(acquired: true, token: token, cursor: 0);
  }

  Future<void> _releaseSyncLease(String token) async {
    final db = await local.db;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'sync_meta',
        columns: ['value'],
        where: 'key = ?',
        whereArgs: ['sync_lease_token'],
        limit: 1,
      );
      if (rows.isEmpty || rows.first['value']?.toString() != token) return;
      await txn.update(
        'sync_meta',
        {'value': '0'},
        where: 'key = ?',
        whereArgs: ['sync_lease_until'],
      );
      await txn.update(
        'sync_meta',
        {'value': ''},
        where: 'key = ?',
        whereArgs: ['sync_lease_token'],
      );
    });
  }

  Future<int> pendingCount() async {
    final accountId = await _accountIdForQueue();
    return _count("status IN ('pending','retry','auth_required')", accountId);
  }

  Future<int> failedCount() async {
    final accountId = await _accountIdForQueue();
    return _count("status = 'failed'", accountId);
  }

  Future<int> _count(String where, int accountId) async {
    final db = await local.db;

    final result = await db.rawQuery(
      'SELECT COUNT(*) c FROM sync_queue WHERE $where AND account_id = ?',
      [accountId],
    );

    return (result.first['c'] as int?) ?? 0;
  }

  bool _hasUnresolvedSaleReference(Map<String, dynamic> payload) {
    final saleId = int.tryParse('${payload['sale_id'] ?? ''}');
    if (saleId != null && saleId < 0) return true;

    final saleIds = payload['sale_ids'];
    if (saleIds is List) {
      for (final value in saleIds) {
        final id = int.tryParse('$value');
        if (id != null && id < 0) return true;
      }
    }

    return false;
  }

  Future<void> rollbackFailedStockAdjustment(
    Map<String, dynamic> payload, {
    required String operationId,
  }) async {
    final productId = int.tryParse('${payload['product_id']}');
    final changeQty = int.tryParse('${payload['change_qty']}');
    if (productId == null || changeQty == null || changeQty == 0) return;

    final db = await local.db;
    await db.transaction((txn) async {
      final queued = await txn.query(
        'sync_queue',
        columns: ['rollback_applied'],
        where: 'operation_id = ?',
        whereArgs: [operationId],
        limit: 1,
      );
      if (queued.isEmpty || (queued.first['rollback_applied'] as int? ?? 0) == 1) {
        return;
      }

      // Undo the optimistic stock delta once. Persist the marker in the same
      // transaction so a crash or manual retry cannot apply the reversal twice.
      final products = await txn.query(
        'products',
        columns: ['stock'],
        where: 'id = ?',
        whereArgs: [productId],
        limit: 1,
      );
      if (products.isNotEmpty) {
        final currentStock = products.first['stock'] as int? ?? 0;
        await txn.update(
          'products',
          {'stock': SyncPolicy.stockAfterRollback(currentStock, changeQty)},
          where: 'id = ?',
          whereArgs: [productId],
        );
      }
      await txn.update(
        'sync_queue',
        {'rollback_applied': 1, 'updated_at': DateTime.now().toUtc().toIso8601String()},
        where: 'operation_id = ?',
        whereArgs: [operationId],
      );
    });
  }

  Future<void> retryFailed() async {
    final accountId = await _accountIdForQueue();
    final db = await local.db;
    await db.transaction((txn) async {
      final failed = await txn.query(
        'sync_queue',
        where: "status = 'failed' AND account_id = ?",
        whereArgs: [accountId],
        orderBy: 'local_id ASC',
      );
      for (final row in failed) {
        final operationId = row['operation_id'].toString();
        final type = row['operation_type']?.toString();
        var rollbackApplied = row['rollback_applied'] as int? ?? 0;

        if (type == 'stock_adjust' && rollbackApplied == 1) {
          final payload = Map<String, dynamic>.from(
            jsonDecode(row['payload_json'] as String) as Map,
          );
          final productId = int.tryParse('${payload['product_id']}');
          final changeQty = int.tryParse('${payload['change_qty']}');
          if (productId == null || changeQty == null || changeQty == 0) continue;

          final products = await txn.query(
            'products',
            columns: ['stock'],
            where: 'id = ?',
            whereArgs: [productId],
            limit: 1,
          );
          if (products.isEmpty) continue;
          final currentStock = products.first['stock'] as int? ?? 0;
          // Reapply the optimistic delta before retrying. If it is no longer
          // valid against current cached stock, leave the operation failed.
          if (!SyncPolicy.canReapplyStockChange(currentStock, changeQty)) continue;
          await txn.rawUpdate(
            'UPDATE products SET stock = stock + ? WHERE id = ?',
            [changeQty, productId],
          );
          rollbackApplied = 0;
        }

        await txn.update(
          'sync_queue',
          {
            'status': 'pending',
            'attempts': 0,
            'last_error': null,
            'next_attempt_at': null,
            'rollback_applied': rollbackApplied,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
          where: 'operation_id = ?',
          whereArgs: [operationId],
        );
      }
    });
  }

}

class _SyncLease {
  const _SyncLease({required this.acquired, required this.token, required this.cursor});
  final bool acquired;
  final String token;
  final int cursor;
}

class SyncResult {
  const SyncResult({
    required this.completed,
    required this.downloaded,
    required this.cursor,
  });

  final int completed;
  final int downloaded;
  final int cursor;
}

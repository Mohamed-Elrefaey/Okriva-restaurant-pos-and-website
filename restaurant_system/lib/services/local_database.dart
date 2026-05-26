import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Sync-queue layer on top of [OfflineDatabaseService].
///
/// Tracks which local records need to be pushed to the server and records
/// conflict history.  All actual data storage (products, orders, etc.) is
/// still handled by [OfflineDatabaseService]; this class only manages the
/// extra tables required for bi-directional sync.
class LocalDatabase {
  static bool _initialized = false;

  // ─── Init ──────────────────────────────────────────────────

  static Future<void> init() async {
    if (_initialized) return;
    await OfflineDatabaseService.init();
    await _migrate();
    _initialized = true;
    debugPrint('LocalDatabase initialized');
  }

  static Future<Database> get _db async => OfflineDatabaseService.database;

  static Future<void> _migrate() async {
    final db = await _db;

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_queue (
        id           INTEGER PRIMARY KEY AUTOINCREMENT,
        entity       TEXT    NOT NULL,
        entity_id    TEXT    NOT NULL,
        local_id     TEXT    NOT NULL,
        server_id    TEXT,
        sync_action  TEXT    NOT NULL,
        data         TEXT    NOT NULL,
        version      INTEGER DEFAULT 1,
        last_modified TEXT,
        is_synced    INTEGER DEFAULT 0,
        retry_count  INTEGER DEFAULT 0,
        last_attempt TEXT,
        created_at   TEXT,
        synced_at    TEXT
      )
    ''');
    // إضافة أعمدة إعادة المحاولة للجداول القديمة
    try { await db.execute('ALTER TABLE sync_queue ADD COLUMN retry_count INTEGER DEFAULT 0'); } catch (_) {}
    try { await db.execute('ALTER TABLE sync_queue ADD COLUMN last_attempt TEXT'); } catch (_) {}

    // Stores ALL orders from every branch, received by the main branch via Socket.io
    await db.execute('''
      CREATE TABLE IF NOT EXISTS branch_orders (
        id                 TEXT PRIMARY KEY,
        order_number       TEXT,
        source_branch_id   TEXT,
        source_branch_name TEXT,
        customer_name      TEXT,
        customer_phone     TEXT,
        delivery_address   TEXT,
        items              TEXT,
        subtotal           REAL DEFAULT 0,
        delivery_fee       REAL DEFAULT 0,
        total              REAL DEFAULT 0,
        order_type         TEXT,
        status             TEXT DEFAULT 'pending',
        payment_status     TEXT DEFAULT 'unpaid',
        is_from_web        INTEGER DEFAULT 0,
        is_deleted         INTEGER DEFAULT 0,
        table_number       TEXT,
        updated_at         TEXT,
        created_at         TEXT,
        accepted_at        TEXT,
        completed_at       TEXT,
        cashier_id         TEXT,
        cashier_name       TEXT
      )
    ''');
    // Add new columns to existing branch_orders tables (safe no-ops if already present)
    try { await db.execute('ALTER TABLE branch_orders ADD COLUMN is_deleted INTEGER DEFAULT 0'); } catch (_) {}
    try { await db.execute('ALTER TABLE branch_orders ADD COLUMN table_number TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE branch_orders ADD COLUMN updated_at TEXT'); } catch (_) {}

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_conflicts (
        id          INTEGER PRIMARY KEY AUTOINCREMENT,
        entity      TEXT,
        local_id    TEXT,
        server_id   TEXT,
        local_data  TEXT,
        server_data TEXT,
        resolved_at TEXT,
        created_at  TEXT
      )
    ''');

    // Per-branch counter for offline order numbers (ORD-001, ORD-002, …)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_serial_counter (
        branch_id    TEXT PRIMARY KEY,
        counter      INTEGER DEFAULT 0,
        last_updated TEXT
      )
    ''');

    // Per-branch counter for WEB orders (1000 → 2000, wraps back to 1000)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS web_order_counter (
        branch_id    TEXT PRIMARY KEY,
        counter      INTEGER DEFAULT 999,
        last_updated TEXT
      )
    ''');

    // Add missing columns to the shared "user" table (safe no-ops if already present)
    try { await db.execute('ALTER TABLE "user" ADD COLUMN branch_id TEXT'); } catch (_) {}
    try { await db.execute('ALTER TABLE "user" ADD COLUMN phone TEXT'); } catch (_) {}

    // Branch table for offline device setup (Phase 1 of 3-phase login flow)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS branch (
        id            TEXT PRIMARY KEY,
        restaurant_id TEXT,
        name          TEXT,
        name_ar       TEXT,
        slug          TEXT,
        is_main       INTEGER DEFAULT 0,
        is_active     INTEGER DEFAULT 1
      )
    ''');
  }

  // ─── Restaurant / Branch upserts ──────────────────────────

  /// Upserts a restaurant row using its slug as the lookup key.
  /// Uses ConflictAlgorithm.replace so repeat calls (e.g. each online login)
  /// update the row rather than failing.
  static Future<void> upsertRestaurant(Map<String, dynamic> data) async {
    await OfflineDatabaseService.syncRestaurant({
      'id':                  data['id']                ?? '',
      'slug':                data['slug']               ?? '',
      'name':                data['name']               ?? '',
      'nameAr':              data['nameAr']             ?? '',
      'isActive':            data['isActive']           ?? true,
      'acceptingWebOrders':  data['acceptingWebOrders'] ?? true,
      'currentSerialNumber': data['currentSerialNumber'] ?? 0,
    });
  }

  /// Upserts a branch row.
  static Future<void> upsertBranch(Map<String, dynamic> data) async {
    final db = await _db;
    await db.insert('branch', data, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Upserts a single user into the shared "user" table.
  /// Only persists the PIN when the server returns a non-empty value.
  static Future<void> upsertUser(Map<String, dynamic> data) async {
    final db = await _db;
    final pin = (data['pin'] as String? ?? '').trim();
    await db.insert('"user"', {
      'id':            data['id']           ?? '',
      'restaurant_id': data['restaurantId'] ?? '',
      'name':          data['name']         ?? '',
      'username':      data['username']     ?? '',
      if (pin.isNotEmpty) 'pin': pin,
      'role':          data['role']         ?? '',
      'is_active':     (data['isActive'] == true) ? 1 : 0,
      'branch_id':     data['branchId'],
      'phone':         data['phone']        ?? '',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ─── Offline Order Numbers ─────────────────────────────────

  /// Atomically increment the per-branch counter and return the next
  /// order number (1 → 1000, then wraps back to 1). Safe across app restarts.
  /// Each branch has its own independent counter stored in local_serial_counter.
  static Future<String> getNextLocalOrderNumber(String branchId) async {
    final db = await _db;
    int counter = 0;
    await db.transaction((txn) async {
      final rows = await txn.query('local_serial_counter',
          where: 'branch_id = ?', whereArgs: [branchId], limit: 1);
      if (rows.isEmpty) {
        counter = 1;
        await txn.insert('local_serial_counter', {
          'branch_id': branchId,
          'counter': counter,
          'last_updated': DateTime.now().toIso8601String(),
        });
      } else {
        final previous = rows.first['counter'] as int? ?? 0;
        // Wrap: after 1000 the next order starts back at 1.
        counter = previous >= 1000 ? 1 : previous + 1;
        await txn.update(
          'local_serial_counter',
          {
            'counter': counter,
            'last_updated': DateTime.now().toIso8601String(),
          },
          where: 'branch_id = ?',
          whereArgs: [branchId],
        );
      }
    });
    return counter.toString();
  }

  /// Atomically increment the per-branch WEB order counter and return
  /// the next number formatted as "WEB-NNNN" (1000 → 2000, then wraps to 1000).
  static Future<String> getNextWebOrderNumber(String branchId) async {
    final db = await _db;
    int counter = 0;
    await db.transaction((txn) async {
      final rows = await txn.query('web_order_counter',
          where: 'branch_id = ?', whereArgs: [branchId], limit: 1);
      if (rows.isEmpty) {
        counter = 1000;
        await txn.insert('web_order_counter', {
          'branch_id': branchId,
          'counter': counter,
          'last_updated': DateTime.now().toIso8601String(),
        });
      } else {
        final previous = rows.first['counter'] as int? ?? 999;
        counter = previous >= 2000 ? 1000 : previous + 1;
        await txn.update(
          'web_order_counter',
          {
            'counter': counter,
            'last_updated': DateTime.now().toIso8601String(),
          },
          where: 'branch_id = ?',
          whereArgs: [branchId],
        );
      }
    });
    return 'WEB-$counter';
  }

  // ─── Sync Queue ────────────────────────────────────────────

  /// Add or replace an item in the sync queue.
  static Future<void> enqueue({
    required String entity,
    required String entityId,
    required String action,    // 'INSERT' | 'UPDATE' | 'DELETE'
    required Map<String, dynamic> data,
    String? serverId,
    int version = 1,
  }) async {
    final db = await _db;
    await db.insert(
      'sync_queue',
      {
        'entity': entity,
        'entity_id': entityId,
        'local_id': entityId,
        'server_id': serverId,
        'sync_action': action,
        'data': jsonEncode(data),
        'version': version,
        'last_modified': DateTime.now().toIso8601String(),
        'is_synced': 0,
        'created_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    debugPrint('Sync enqueued: $action $entity:$entityId');
  }

  /// All pending (unsynced) queue items, optionally filtered by [entity].
  static Future<List<Map<String, dynamic>>> getPendingSync({String? entity}) async {
    final db = await _db;
    if (entity != null) {
      return db.query(
        'sync_queue',
        where: 'is_synced = 0 AND entity = ?',
        whereArgs: [entity],
        orderBy: 'created_at ASC',
      );
    }
    return db.query(
      'sync_queue',
      where: 'is_synced = 0',
      orderBy: 'entity ASC, created_at ASC',
    );
  }

  /// Mark a queue row as successfully synced.
  static Future<void> markSynced(int queueId, {String? serverId}) async {
    final db = await _db;
    await db.update(
      'sync_queue',
      {
        'is_synced': 1,
        'synced_at': DateTime.now().toIso8601String(),
        if (serverId != null) 'server_id': serverId,
      },
      where: 'id = ?',
      whereArgs: [queueId],
    );
  }

  /// Update the server_id mapping for a local record after first push.
  static Future<void> saveSyncResult(String localId, String serverId) async {
    final db = await _db;
    await db.update(
      'sync_queue',
      {
        'server_id': serverId,
        'is_synced': 1,
        'synced_at': DateTime.now().toIso8601String(),
      },
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  /// Remove all already-synced rows to keep the queue lean.
  static Future<void> clearSynced() async {
    final db = await _db;
    await db.delete('sync_queue', where: 'is_synced = 1');
  }

  /// Remove any pending sync queue entries for a deleted order.
  static Future<void> cancelOrderFromQueue(String orderId) async {
    final db = await _db;
    await db.delete(
      'sync_queue',
      where: "entity = 'orders' AND local_id = ? AND is_synced = 0",
      whereArgs: [orderId],
    );
  }

  /// العناصر المعلقة التي لم تتجاوز الحد الأقصى لعدد المحاولات.
  /// Applies exponential backoff: items with retry_count > 0 are only returned
  /// once enough time has elapsed since last_attempt (10s * 2^retry_count, max 160s).
  static Future<List<Map<String, dynamic>>> getPendingRetryable({int maxRetries = 5}) async {
    final db = await _db;
    final all = await db.query(
      'sync_queue',
      where: 'is_synced = 0 AND retry_count < ?',
      whereArgs: [maxRetries],
      orderBy: 'created_at ASC',
    );
    final now = DateTime.now();
    return all.where((row) {
      final retryCount = (row['retry_count'] as int?) ?? 0;
      if (retryCount == 0) return true;
      final lastAttemptStr = row['last_attempt'] as String?;
      if (lastAttemptStr == null) return true;
      final lastAttempt = DateTime.tryParse(lastAttemptStr);
      if (lastAttempt == null) return true;
      final waitSeconds = 10 * (1 << retryCount.clamp(0, 4)); // 20,40,80,160 max
      return now.difference(lastAttempt).inSeconds >= waitSeconds;
    }).toList();
  }

  /// Items that have exhausted all retry attempts and need manual recovery.
  static Future<List<Map<String, dynamic>>> getStuckItems({int maxRetries = 5}) async {
    final db = await _db;
    return db.query(
      'sync_queue',
      where: 'is_synced = 0 AND retry_count >= ?',
      whereArgs: [maxRetries],
      orderBy: 'created_at ASC',
    );
  }

  /// زيادة عداد المحاولات لعنصر في قائمة الانتظار.
  static Future<void> incrementRetry(int queueId) async {
    final db = await _db;
    await db.rawUpdate(
      'UPDATE sync_queue SET retry_count = retry_count + 1, last_attempt = ? WHERE id = ?',
      [DateTime.now().toIso8601String(), queueId],
    );
  }

  /// تعليم عنصر كمتزامن بناءً على entity + entity_id (بدون الحاجة لمعرّف قائمة الانتظار).
  static Future<void> markSyncedByEntityId(
    String entity,
    String entityId, {
    String? serverId,
  }) async {
    final db = await _db;
    await db.update(
      'sync_queue',
      {
        'is_synced': 1,
        'synced_at': DateTime.now().toIso8601String(),
        if (serverId != null) 'server_id': serverId,
      },
      where: 'entity = ? AND entity_id = ? AND is_synced = 0',
      whereArgs: [entity, entityId],
    );
  }

  /// Finds the local entity_id for a given server_id in the sync queue.
  /// Used by merge logic to avoid creating duplicate rows for POS orders that
  /// were pushed to the server and received back a different server UUID.
  static Future<String?> getLocalIdByServerId(
      String entity, String serverId) async {
    final db = await _db;
    final rows = await db.query(
      'sync_queue',
      columns: ['local_id'],
      where: 'entity = ? AND server_id = ?',
      whereArgs: [entity, serverId],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['local_id'] as String?;
  }

  /// Returns the server_id for a given local_id in the sync queue.
  /// Used to get the server-assigned UUID before calling API endpoints that
  /// require it (e.g. markOrderPaid) — POS orders are stored locally with a
  /// UUID that differs from the server-assigned one.
  static Future<String?> getServerIdForLocalId(
      String entity, String localId) async {
    final db = await _db;
    final rows = await db.query(
      'sync_queue',
      columns: ['server_id'],
      where: 'entity = ? AND local_id = ? AND server_id IS NOT NULL',
      whereArgs: [entity, localId],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['server_id'] as String?;
  }

  /// Updates the stored data of an unsynced INSERT entry so it carries the
  /// payment information when it is eventually pushed.  Called when
  /// markOrderPaid fails (e.g. server unreachable) and the order hasn't been
  /// synced yet — the INSERT push will then create the order as already paid.
  static Future<void> updateQueueAsPaid(
      String localId, String paymentMethod) async {
    final db = await _db;
    final rows = await db.query(
      'sync_queue',
      where:
          "entity = 'orders' AND local_id = ? AND sync_action = 'INSERT' AND is_synced = 0",
      whereArgs: [localId],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return;
    final existing = rows.first;
    Map<String, dynamic> data = {};
    try {
      data = jsonDecode(existing['data'] as String) as Map<String, dynamic>;
    } catch (_) {}
    data['isPaid'] = true;
    data['status'] = 'COMPLETED';
    data['paymentMethod'] = paymentMethod;
    await db.update(
      'sync_queue',
      {
        'data': jsonEncode(data),
        'last_modified': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [existing['id']],
    );
    debugPrint('LocalDatabase: updated INSERT queue to paid for order $localId');
  }

  /// Count of pending items (useful for UI badge).
  static Future<int> pendingCount() async {
    final db = await _db;
    final result = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM sync_queue WHERE is_synced = 0',
    );
    return (result.first['cnt'] as int?) ?? 0;
  }

  // ─── Sync Metadata ─────────────────────────────────────────

  /// Last time [entity] was successfully pulled from server.
  static Future<DateTime?> getLastSync(String entity) =>
      OfflineDatabaseService.getLastSync(entity);

  /// Update the last-sync timestamp for [entity].
  static Future<void> updateLastSync(String entity) =>
      OfflineDatabaseService.updateLastSync(entity);

  // ─── Conflict Log ──────────────────────────────────────────

  static Future<void> logConflict({
    required String entity,
    required String localId,
    String? serverId,
    required Map<String, dynamic> localData,
    required Map<String, dynamic> serverData,
  }) async {
    final db = await _db;
    await db.insert('sync_conflicts', {
      'entity': entity,
      'local_id': localId,
      'server_id': serverId,
      'local_data': jsonEncode(localData),
      'server_data': jsonEncode(serverData),
      'created_at': DateTime.now().toIso8601String(),
    });
    debugPrint('Conflict logged: $entity localId=$localId serverId=$serverId');
  }

  // ─── Generic CRUD (with sync tracking) ────────────────────

  /// Save an order to the local DB and enqueue it for sync.
  static Future<String> saveOrderAndEnqueue(Map<String, dynamic> orderData) async {
    final id = await OfflineDatabaseService.saveOrder(orderData);
    await enqueue(
      entity: 'orders',
      entityId: id,
      action: 'INSERT',
      data: orderData,
    );
    return id;
  }

  /// Update an order status locally and enqueue the change.
  static Future<void> updateOrderStatusAndEnqueue(
    String orderId,
    String status, {
    String? serverId,
  }) async {
    await OfflineDatabaseService.updateOrderStatus(orderId, status);
    await enqueue(
      entity: 'orders',
      entityId: orderId,
      action: 'UPDATE',
      data: {'status': status},
      serverId: serverId,
    );
  }

  /// Mark an order as paid locally and enqueue the change.
  static Future<void> payOrderAndEnqueue(
    String orderId,
    String paymentMethod, {
    String? serverId,
  }) async {
    await OfflineDatabaseService.updateOrderPayment(orderId, true);
    await enqueue(
      entity: 'orders',
      entityId: orderId,
      action: 'UPDATE',
      data: {'isPaid': true, 'paymentMethod': paymentMethod},
      serverId: serverId,
    );
  }

  // ─── Branch Orders (main branch receives from all branches) ────────────────

  /// Upsert an order received from another branch via Socket.io.
  static Future<void> insertBranchOrder(Map<String, dynamic> order) async {
    final db = await _db;

    dynamic itemsField = order['items'];
    final String itemsJson = itemsField is String
        ? itemsField
        : jsonEncode(itemsField ?? []);

    final row = <String, dynamic>{
      'id': order['id'] ?? order['orderId'] ?? 'unknown_${DateTime.now().millisecondsSinceEpoch}',
      'order_number': order['orderNumber'],
      'source_branch_id': order['sourceBranchId'] ?? order['branchId'],
      'source_branch_name': order['sourceBranchName'] ?? order['branchName'],
      'customer_name': order['customerName'],
      'customer_phone': order['customerPhone'],
      'delivery_address': order['deliveryAddress'],
      'items': itemsJson,
      'subtotal': (order['subtotal'] as num?)?.toDouble() ?? 0.0,
      'delivery_fee': (order['deliveryFee'] as num?)?.toDouble() ?? 0.0,
      'total': (order['total'] as num?)?.toDouble() ?? 0.0,
      'order_type': order['type'] ?? order['orderType'],
      'status': order['status'] ?? 'pending',
      'payment_status': (order['isPaid'] == true) ? 'paid' : 'unpaid',
      'is_from_web': (order['isFromWeb'] == true || order['source'] == 'WEB') ? 1 : 0,
      'created_at': order['createdAt']?.toString() ?? DateTime.now().toIso8601String(),
      'cashier_id': order['createdById'],
      'cashier_name': order['cashierName'],
    };

    final inserted = await db.insert('branch_orders', row, conflictAlgorithm: ConflictAlgorithm.ignore);
    if (inserted > 0) {
      debugPrint('✅ Branch order stored: ${row['order_number']} from ${row['source_branch_id']}');
    } else {
      debugPrint('ℹ️ Branch order already exists (dedup): ${row['order_number']}');
    }
  }

  /// Query branch orders, optionally filtering by branch or status.
  static Future<List<Map<String, dynamic>>> getBranchOrders({
    String? sourceBranchId,
    String? status,
    int limit = 500,
  }) async {
    final db = await _db;

    // Base filter always excludes soft-deleted rows.
    String where = '(is_deleted IS NULL OR is_deleted = 0)';
    final args = <Object?>[];

    if (sourceBranchId != null) {
      where += ' AND source_branch_id = ?';
      args.add(sourceBranchId);
    }
    if (status != null) {
      where += ' AND status = ?';
      args.add(status);
    }

    return db.query(
      'branch_orders',
      where: where,
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'created_at DESC',
      limit: limit,
    );
  }

  /// Soft-delete a branch order and cancel its sync queue entry.
  static Future<void> deleteBranchOrder(String orderId) async {
    final db = await _db;
    await db.update(
      'branch_orders',
      {
        'is_deleted': 1,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [orderId],
    );
  }

  /// Update the status of a branch order (e.g., accepted, completed, cancelled).
  static Future<void> updateBranchOrderStatus(String orderId, String status) async {
    final db = await _db;
    final update = <String, dynamic>{'status': status};
    if (status == 'accepted') update['accepted_at'] = DateTime.now().toIso8601String();
    if (status == 'completed') update['completed_at'] = DateTime.now().toIso8601String();
    await db.update('branch_orders', update, where: 'id = ?', whereArgs: [orderId]);
  }

  /// Count of branch orders by status (useful for UI badge).
  static Future<int> branchOrdersCount({String? status}) async {
    final db = await _db;
    final where = status != null ? 'WHERE status = ?' : '';
    final args = status != null ? [status] : null;
    final result = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM branch_orders $where',
      args,
    );
    return (result.first['cnt'] as int?) ?? 0;
  }

  // ─── Restaurant resolver ──────────────────────────────────────────────────

  /// Resolves the active restaurant's UUID from local SQLite preferences.
  /// Returns null if no restaurant has been synced yet (first offline launch).
  static Future<String?> resolveRestaurantId() async {
    final slug = await OfflineDatabaseService.getPreference('last_restaurant_slug');
    if (slug == null) return null;
    final restaurant = await OfflineDatabaseService.getRestaurant(slug);
    return restaurant?['id'] as String?;
  }

  // ─── Users (offline-first) ────────────────────────────────────────────────

  /// Returns all users for [restaurantId] from local SQLite, sorted by name.
  static Future<List<Map<String, dynamic>>> getLocalUsers(String restaurantId) async {
    final db = await _db;
    return db.query(
      '"user"',
      where: 'restaurant_id = ?',
      whereArgs: [restaurantId],
      orderBy: 'name ASC',
    );
  }

  /// Upserts a single user into local SQLite (used after create/update via API).
  static Future<void> saveUser(Map<String, dynamic> user, String restaurantId) async {
    final db = await _db;
    await db.insert('"user"', {
      'id': user['id'],
      'restaurant_id': restaurantId,
      'name': user['name'],
      'username': user['username'],
      'pin': user['pin'],
      'role': user['role'],
      'is_active': user['isActive'] == true ? 1 : 0,
      'branch_id': user['branchId'],
      'phone': user['phone'],
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Removes a user from local SQLite by [id].
  static Future<void> deleteLocalUser(String id) async {
    final db = await _db;
    await db.delete('"user"', where: 'id = ?', whereArgs: [id]);
  }

  // ─── Areas / Customers / Drivers / Extras (offline-first reads) ──────────

  static Future<List<Map<String, dynamic>>> getLocalAreas(String restaurantId) async {
    final db = await _db;
    return db.query('area',
        where: 'restaurant_id = ?',
        whereArgs: [restaurantId],
        orderBy: 'name_ar ASC');
  }

  static Future<List<Map<String, dynamic>>> getLocalCustomers(String restaurantId) async {
    final db = await _db;
    return db.query('customer',
        where: 'restaurant_id = ?',
        whereArgs: [restaurantId],
        orderBy: 'name ASC');
  }

  static Future<List<Map<String, dynamic>>> getLocalDrivers(String restaurantId) async {
    final db = await _db;
    return db.query('driver',
        where: 'restaurant_id = ?',
        whereArgs: [restaurantId],
        orderBy: 'name ASC');
  }

  static Future<List<Map<String, dynamic>>> getLocalGlobalExtras(String restaurantId) async {
    final db = await _db;
    return db.query('global_extra',
        where: 'restaurant_id = ?',
        whereArgs: [restaurantId],
        orderBy: 'name_ar ASC');
  }

  // ─── Reports (offline-only, no API) ───────────────────────────────────────

  static String _startOf(DateTime d) =>
      '${d.toIso8601String().split('T')[0]}T00:00:00.000';
  static String _endOf(DateTime d) =>
      '${d.toIso8601String().split('T')[0]}T23:59:59.999';

  /// All non-deleted orders for [restaurantId] within the date window.
  /// Deduplicates by order_number (keeps highest last_modified) — mirrors
  /// OrdersProvider.loadLocalOrders so reports match the All Orders screen.
  static Future<List<Map<String, dynamic>>> getOrdersByDateRange(
    String restaurantId,
    DateTime startDate,
    DateTime endDate,
  ) async {
    final db = await _db;
    final raw = await db.query(
      '"order"',
      where: 'restaurant_id = ? AND created_at >= ? AND created_at <= ? '
          'AND (deleted IS NULL OR deleted = 0)',
      whereArgs: [restaurantId, _startOf(startDate), _endOf(endDate)],
      orderBy: 'created_at ASC',
    );
    // Deduplicate: same order_number → keep row with highest last_modified.
    // Rows with no order_number are kept as-is (unique by id).
    final seen = <String, Map<String, dynamic>>{};
    for (final row in raw) {
      final num = (row['order_number'] as String?)?.trim() ?? '';
      final key = num.isNotEmpty ? 'num_$num' : 'id_${row['id']}';
      if (!seen.containsKey(key)) {
        seen[key] = row;
      } else {
        final existingTs = seen[key]!['last_modified'] as int? ?? 0;
        final newTs = row['last_modified'] as int? ?? 0;
        if (newTs > existingTs) seen[key] = row;
      }
    }
    return seen.values.toList()..sort(
      (a, b) => ((a['created_at'] as String?) ?? '')
          .compareTo((b['created_at'] as String?) ?? ''),
    );
  }

  /// Dashboard: summary cards + hourly/daily breakdown + type/status tables.
  static Future<Map<String, dynamic>> getReportsDashboard(
    String restaurantId,
    DateTime startDate,
    DateTime endDate,
  ) async {
    final orders = await getOrdersByDateRange(restaurantId, startDate, endDate);

    int totalOrders = 0;
    double totalRevenue = 0, totalPaid = 0, totalUnpaid = 0;
    final hourlyMap  = <String, double>{};
    final dailyMap   = <String, double>{};
    final typeCount  = <String, int>{};
    final statusInfo = <String, Map<String, dynamic>>{};

    for (final o in orders) {
      final total  = (o['total']  as num?)?.toDouble() ?? 0;
      final status = (o['status'] as String? ?? 'غير معروف').toUpperCase();
      final isCancelled = status == 'CANCELLED' || status == 'REJECTED';

      totalOrders++;

      // CANCELLED/REJECTED orders don't contribute to revenue or paid/unpaid totals.
      if (!isCancelled) {
        totalRevenue += total;
        // COMPLETED orders are considered paid even if is_paid flag is stale.
        final isPaid = (o['is_paid'] as int?) == 1 || status == 'COMPLETED';
        if (isPaid) {
          totalPaid += total;
        } else {
          totalUnpaid += total;
        }

        final raw  = o['created_at'] as String? ?? '';
        final hour = raw.length >= 13 ? raw.substring(11, 13) : '00';
        final date = raw.length >= 10 ? raw.substring(0, 10) : '';
        hourlyMap[hour] = (hourlyMap[hour] ?? 0) + total;
        dailyMap[date]  = (dailyMap[date]  ?? 0) + total;
      }

      final type = (o['type'] as String? ?? 'غير معروف').toUpperCase();
      typeCount[type] = (typeCount[type] ?? 0) + 1;
      statusInfo.putIfAbsent(status, () => {'count': 0, 'total': 0.0});
      statusInfo[status]!['count'] =
          (statusInfo[status]!['count'] as int) + 1;
      statusInfo[status]!['total'] =
          (statusInfo[status]!['total'] as double) + total;
    }

    final hourlySales = (hourlyMap.keys.toList()..sort())
        .map((h) => {'hour': h, 'revenue': hourlyMap[h]})
        .toList();

    final dailySales = (dailyMap.keys.toList()..sort())
        .map((d) => {'date': d, 'revenue': dailyMap[d]})
        .toList();

    final ordersByType = typeCount.entries
        .map((e) => {'type': e.key, '_count': e.value})
        .toList();

    final ordersByStatus = statusInfo.entries.map((e) => {
          'status': e.key,
          '_count': e.value['count'],
          '_sum': {'total': e.value['total']},
        }).toList();

    return {
      'summary': {
        'totalOrders':   totalOrders,
        'totalRevenue':  totalRevenue,
        'totalPaid':     totalPaid,
        'totalUnpaid':   totalUnpaid,
        'avgOrderValue': totalOrders > 0 ? totalRevenue / totalOrders : 0.0,
      },
      'hourlySales':    hourlySales,
      'dailySales':     dailySales,
      'ordersByType':   ordersByType,
      'ordersByStatus': ordersByStatus,
    };
  }

  /// Product sales: quantity sold + revenue per product name, sorted by qty.
  static Future<Map<String, dynamic>> getReportsProducts(
    String restaurantId,
    DateTime startDate,
    DateTime endDate,
  ) async {
    final db = await _db;
    final rows = await db.rawQuery('''
      SELECT oi.product_name,
             SUM(oi.quantity)    AS total_qty,
             SUM(oi.total_price) AS total_price
      FROM   order_item oi
      JOIN   "order" o ON o.id = oi.order_id
      WHERE  o.restaurant_id = ?
        AND  o.created_at   >= ?
        AND  o.created_at   <= ?
        AND  (o.deleted IS NULL OR o.deleted = 0)
        AND  UPPER(o.status) NOT IN ('CANCELLED', 'REJECTED')
        AND  (
          o.order_number IS NULL OR TRIM(o.order_number) = ''
          OR NOT EXISTS (
            SELECT 1 FROM "order" o2
            WHERE  o2.restaurant_id = o.restaurant_id
              AND  o2.order_number  = o.order_number
              AND  (o2.deleted IS NULL OR o2.deleted = 0)
              AND  (o2.last_modified > o.last_modified
                    OR (o2.last_modified = o.last_modified AND o2.id > o.id))
          )
        )
      GROUP  BY oi.product_name
      ORDER  BY total_qty DESC
    ''', [restaurantId, _startOf(startDate), _endOf(endDate)]);

    final products = rows
        .map((r) => {
              'productName': r['product_name'] as String? ?? '',
              '_sum': {
                'quantity':   (r['total_qty']   as num?)?.toInt()    ?? 0,
                'totalPrice': (r['total_price'] as num?)?.toDouble() ?? 0.0,
              },
            })
        .toList();

    return {'products': products};
  }

  /// Customer spending aggregated from orders in range (real named customers only).
  static Future<Map<String, dynamic>> getReportsCustomers(
    String restaurantId,
    DateTime startDate,
    DateTime endDate,
  ) async {
    final db = await _db;
    final rows = await db.rawQuery('''
      SELECT o.customer_name,
             o.customer_phone,
             COUNT(*)      AS total_orders,
             SUM(o.total)  AS total_spent
      FROM   "order" o
      WHERE  o.restaurant_id = ?
        AND  o.created_at   >= ?
        AND  o.created_at   <= ?
        AND  (o.deleted IS NULL OR o.deleted = 0)
        AND  UPPER(o.status) NOT IN ('CANCELLED', 'REJECTED')
        AND  o.customer_name  IS NOT NULL
        AND  o.customer_name  != ''
        AND  o.customer_phone IS NOT NULL
        AND  o.customer_phone != ''
        AND  (
          o.order_number IS NULL OR TRIM(o.order_number) = ''
          OR NOT EXISTS (
            SELECT 1 FROM "order" o2
            WHERE  o2.restaurant_id = o.restaurant_id
              AND  o2.order_number  = o.order_number
              AND  (o2.deleted IS NULL OR o2.deleted = 0)
              AND  (o2.last_modified > o.last_modified
                    OR (o2.last_modified = o.last_modified AND o2.id > o.id))
          )
        )
      GROUP  BY o.customer_phone
      ORDER  BY total_spent DESC
    ''', [restaurantId, _startOf(startDate), _endOf(endDate)]);

    final customers = rows
        .map((r) => {
              'name':        r['customer_name']  as String? ?? '',
              'phone':       r['customer_phone'] as String? ?? '',
              'totalOrders': (r['total_orders']  as num?)?.toInt()    ?? 0,
              'totalSpent':  (r['total_spent']   as num?)?.toDouble() ?? 0.0,
            })
        .toList();

    return {'customers': customers};
  }

  /// Area revenue from delivery orders in range (joined with area table for names).
  static Future<Map<String, dynamic>> getReportsAreas(
    String restaurantId,
    DateTime startDate,
    DateTime endDate,
  ) async {
    final db = await _db;
    final rows = await db.rawQuery('''
      SELECT COALESCE(a.name_ar, a.name, 'منطقة غير محددة') AS area_name,
             COUNT(o.id)         AS total_orders,
             SUM(o.total)        AS total_revenue,
             SUM(o.delivery_fee) AS total_delivery_fees
      FROM   "order" o
      LEFT   JOIN area a ON a.id = o.area_id
      WHERE  o.restaurant_id = ?
        AND  o.created_at   >= ?
        AND  o.created_at   <= ?
        AND  (o.deleted IS NULL OR o.deleted = 0)
        AND  UPPER(o.status) NOT IN ('CANCELLED', 'REJECTED')
        AND  o.area_id IS NOT NULL
        AND  o.area_id != ''
        AND  (
          o.order_number IS NULL OR TRIM(o.order_number) = ''
          OR NOT EXISTS (
            SELECT 1 FROM "order" o2
            WHERE  o2.restaurant_id = o.restaurant_id
              AND  o2.order_number  = o.order_number
              AND  (o2.deleted IS NULL OR o2.deleted = 0)
              AND  (o2.last_modified > o.last_modified
                    OR (o2.last_modified = o.last_modified AND o2.id > o.id))
          )
        )
      GROUP  BY o.area_id
      ORDER  BY total_revenue DESC
    ''', [restaurantId, _startOf(startDate), _endOf(endDate)]);

    final areas = rows
        .map((r) => {
              'name':              r['area_name']           as String? ?? '',
              'totalOrders':       (r['total_orders']       as num?)?.toInt()    ?? 0,
              'totalRevenue':      (r['total_revenue']      as num?)?.toDouble() ?? 0.0,
              'totalDeliveryFees': (r['total_delivery_fees'] as num?)?.toDouble() ?? 0.0,
            })
        .toList();

    return {'areas': areas};
  }
}

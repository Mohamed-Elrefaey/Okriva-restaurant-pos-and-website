import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:sqflite/sqflite.dart';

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
        created_at   TEXT,
        synced_at    TEXT
      )
    ''');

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
}

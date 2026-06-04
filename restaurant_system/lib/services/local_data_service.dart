import 'package:flutter/foundation.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:uuid/uuid.dart';

import 'local_database.dart';

/// Single service for all local CRUD operations.
///
/// All reads/writes go to the local SQLite database only.
///
/// KEY CONVENTION:
///   - Categories / Products:  stored with restaurant_id = branchId
///     (matches ProductsProvider.loadData(branchId: ...) which queries by branchId)
///   - Areas / Extras / Customers / Drivers / Users: stored with restaurant_id = restaurantId
///     (matches BackgroundSyncService and the AllAreas/AllDrivers query helpers)
///
/// Call [saveCategory] / [saveProduct] with the branchId from BranchAwareScaffold.
class LocalDataService {
  static const _uuid = Uuid();

  // ── Restaurant ID resolution ──────────────────────────────────────────────

  /// Returns the restaurant UUID (used for extras, areas, customers, drivers).
  static Future<String> _rid() async {
    final id = await LocalDatabase.resolveRestaurantId();
    return id ?? '';
  }

  // ── Categories ────────────────────────────────────────────────────────────

  /// [branchId] must match what ProductsProvider.loadData(branchId:) uses.
  static Future<String> saveCategory(Map<String, dynamic> data,
      {required String branchId}) async {
    final key = branchId.isNotEmpty ? branchId : await _rid();
    final id = (data['id'] as String?)?.isNotEmpty == true
        ? data['id'] as String
        : _uuid.v4();
    await OfflineDatabaseService.upsertCategory({...data, 'id': id}, key);
    debugPrint('LocalDataService: saved category $id (key=$key)');
    return id;
  }

  static Future<void> deleteCategory(String id) =>
      OfflineDatabaseService.deleteCategory(id);

  // ── Products ──────────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getProductSizes(
          String productId) =>
      OfflineDatabaseService.getProductSizes(productId);

  /// [branchId] must match what ProductsProvider.loadData(branchId:) uses.
  static Future<String> saveProduct(Map<String, dynamic> data,
      {required String branchId}) async {
    final key = branchId.isNotEmpty ? branchId : await _rid();
    final id = (data['id'] as String?)?.isNotEmpty == true
        ? data['id'] as String
        : _uuid.v4();
    await OfflineDatabaseService.upsertProduct({...data, 'id': id}, key);
    debugPrint('LocalDataService: saved product $id (key=$key)');
    return id;
  }

  static Future<void> deleteProduct(String id) =>
      OfflineDatabaseService.deleteProduct(id);

  // ── Global Extras ─────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getExtras() async =>
      OfflineDatabaseService.getAllGlobalExtras(await _rid());

  static Future<String> saveExtra(Map<String, dynamic> data) async {
    final rid = await _rid();
    final id = (data['id'] as String?)?.isNotEmpty == true
        ? data['id'] as String
        : _uuid.v4();
    await OfflineDatabaseService.upsertGlobalExtra({...data, 'id': id}, rid);
    debugPrint('LocalDataService: saved extra $id');
    return id;
  }

  static Future<void> deleteExtra(String id) =>
      OfflineDatabaseService.deleteGlobalExtra(id);

  // ── Areas ─────────────────────────────────────────────────────────────────

  /// Returns all areas regardless of which UUID was used to store them.
  /// Areas may be stored with the restaurant UUID (admin-created / BackgroundSync)
  /// or a branch UUID (older sync paths). Query covers both to prevent empty screens.
  static Future<List<Map<String, dynamic>>> getAreas() async {
    final restaurantId = await _rid();
    final db = await LocalDatabase.database;
    final branchRows = await db.query('branch', columns: ['id']);
    final ids = <String>{
      if (restaurantId.isNotEmpty) restaurantId,
      for (final r in branchRows)
        if ((r['id'] as String?)?.isNotEmpty == true) r['id'] as String,
    };
    if (ids.isEmpty) return [];
    final placeholders = List.filled(ids.length, '?').join(',');
    return db.rawQuery(
      'SELECT * FROM area WHERE restaurant_id IN ($placeholders) ORDER BY name_ar ASC',
      ids.toList(),
    );
  }

  static Future<String> saveArea(Map<String, dynamic> data) async {
    final rid = await _rid();
    final id = (data['id'] as String?)?.isNotEmpty == true
        ? data['id'] as String
        : _uuid.v4();
    await OfflineDatabaseService.upsertArea({...data, 'id': id}, rid);
    debugPrint('LocalDataService: saved area $id');
    return id;
  }

  static Future<void> deleteArea(String id) =>
      OfflineDatabaseService.deleteArea(id);

  // ── Customers ─────────────────────────────────────────────────────────────

  /// Returns all customers visible to the admin screen.
  ///
  /// Customers may have been saved with either the restaurant UUID (correct) or
  /// a branch UUID (legacy: when BranchProvider.restaurantId was null the cart
  /// fell back to currentBranchId). Querying by both avoids empty results.
  static Future<List<Map<String, dynamic>>> getCustomers({
    String? search,
  }) async {
    final restaurantId = await _rid();
    final db = await LocalDatabase.database;

    // Collect all IDs that customers may have been stored under.
    final branchRows = await db.query('branch', columns: ['id']);
    final ids = <String>{
      if (restaurantId.isNotEmpty) restaurantId,
      for (final r in branchRows)
        if ((r['id'] as String?)?.isNotEmpty == true) r['id'] as String,
    };

    if (ids.isEmpty) return [];

    final placeholders = List.filled(ids.length, '?').join(',');
    final args = ids.toList();

    if (search != null && search.isNotEmpty) {
      return db.rawQuery(
        'SELECT * FROM customer '
        'WHERE restaurant_id IN ($placeholders) '
        '  AND (name LIKE ? OR phone LIKE ?) '
        'ORDER BY last_order_at DESC',
        [...args, '%$search%', '%$search%'],
      );
    }
    return db.rawQuery(
      'SELECT * FROM customer '
      'WHERE restaurant_id IN ($placeholders) '
      'ORDER BY last_order_at DESC',
      args,
    );
  }

  static Future<String> saveCustomer(Map<String, dynamic> data) async {
    final rid = await _rid();
    final id = (data['id'] as String?)?.isNotEmpty == true
        ? data['id'] as String
        : _uuid.v4();
    await OfflineDatabaseService.saveCustomer({...data, 'id': id}, rid);
    debugPrint('LocalDataService: saved customer $id');
    return id;
  }

  static Future<void> deleteCustomer(String id) =>
      OfflineDatabaseService.deleteCustomer(id);

  // ── Drivers ───────────────────────────────────────────────────────────────

  /// Returns all drivers regardless of which UUID was used to store them.
  /// SyncService._mergeDrivers saves with restaurant_id = branchId (server
  /// returns branchId), so we must query across all known IDs to avoid empty screens.
  static Future<List<Map<String, dynamic>>> getDrivers() async {
    final restaurantId = await _rid();
    final db = await LocalDatabase.database;
    final branchRows = await db.query('branch', columns: ['id']);
    final ids = <String>{
      if (restaurantId.isNotEmpty) restaurantId,
      for (final r in branchRows)
        if ((r['id'] as String?)?.isNotEmpty == true) r['id'] as String,
    };
    if (ids.isEmpty) return [];
    final placeholders = List.filled(ids.length, '?').join(',');
    return db.rawQuery(
      'SELECT * FROM driver WHERE restaurant_id IN ($placeholders) ORDER BY name ASC',
      ids.toList(),
    );
  }

  /// Saves or updates a driver. When the data has no `id`, checks for an
  /// existing driver with the same phone number to prevent duplicates.
  /// Provide [restaurantId] to override the auto-resolved restaurant ID.
  static Future<String> saveDriver(Map<String, dynamic> data, {String? restaurantId}) async {
    final rid = restaurantId ?? await _rid();
    final phone = (data['phone'] as String?)?.trim() ?? '';

    // If no explicit ID, try to find existing driver by phone to reuse
    String id;
    if ((data['id'] as String?)?.isNotEmpty == true) {
      id = data['id'] as String;
    } else if (phone.isNotEmpty) {
      final existing = await _findDriverByPhone(rid, phone);
      id = existing ?? _uuid.v4();
    } else {
      id = _uuid.v4();
    }

    await OfflineDatabaseService.saveDriver({...data, 'id': id}, rid);
    debugPrint('LocalDataService: saved driver $id (phone=$phone)');
    return id;
  }

  /// Finds an existing active driver by phone number. Returns the driver id
  /// or null if not found.
  static Future<String?> _findDriverByPhone(String restaurantId, String phone) async {
    if (phone.isEmpty) return null;
    try {
      final db = await OfflineDatabaseService.database;
      final rows = await db.query('driver',
          where: 'restaurant_id = ? AND phone = ?',
          whereArgs: [restaurantId, phone],
          limit: 1);
      if (rows.isNotEmpty) return rows.first['id'] as String?;
    } catch (_) {}
    return null;
  }

  static Future<void> deleteDriver(String id) =>
      OfflineDatabaseService.deleteDriver(id);

  // ── Users ─────────────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getUsers() async =>
      OfflineDatabaseService.getUsers(await _rid());

  static Future<String> saveUser(Map<String, dynamic> data) async {
    final rid = await _rid();
    final id = (data['id'] as String?)?.isNotEmpty == true
        ? data['id'] as String
        : _uuid.v4();
    await OfflineDatabaseService.upsertUser({...data, 'id': id}, rid);
    debugPrint('LocalDataService: saved user $id');
    return id;
  }

  static Future<void> deleteUser(String id) =>
      OfflineDatabaseService.deleteUser(id);
}

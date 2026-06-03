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

  static Future<List<Map<String, dynamic>>> getAreas() async =>
      OfflineDatabaseService.getAllAreas(await _rid());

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

  static Future<List<Map<String, dynamic>>> getCustomers({
    String? search,
  }) async =>
      OfflineDatabaseService.searchCustomers(await _rid(), query: search);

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

  static Future<List<Map<String, dynamic>>> getDrivers() async =>
      OfflineDatabaseService.getAllDrivers(await _rid());

  /// Saves or updates a driver. When the data has no `id`, checks for an
  /// existing driver with the same phone number to prevent duplicates.
  static Future<String> saveDriver(Map<String, dynamic> data) async {
    final rid = await _rid();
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

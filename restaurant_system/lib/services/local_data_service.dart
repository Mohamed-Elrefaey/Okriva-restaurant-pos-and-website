import 'package:flutter/foundation.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:uuid/uuid.dart';

import 'local_auth_service.dart';

/// Single service for all local CRUD operations.
///
/// All reads/writes go to the local SQLite database only.
/// The server is never contacted here.
class LocalDataService {
  static const _uuid = Uuid();

  // ── Branch resolution ─────────────────────────────────────────────────────

  static String get _branchId =>
      LocalAuthService.currentUser?.branchId ?? '';

  // ── Categories ────────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getCategories() =>
      OfflineDatabaseService.getAllCategories(_branchId);

  static Future<String> saveCategory(Map<String, dynamic> data) async {
    final id = (data['id'] as String?)?.isNotEmpty == true
        ? data['id'] as String
        : _uuid.v4();
    await OfflineDatabaseService.upsertCategory(
      {...data, 'id': id},
      _branchId,
    );
    debugPrint('LocalDataService: saved category $id');
    return id;
  }

  static Future<void> deleteCategory(String id) =>
      OfflineDatabaseService.deleteCategory(id);

  // ── Products ──────────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getProducts({
    String? categoryId,
  }) =>
      categoryId != null
          ? OfflineDatabaseService.getProducts(_branchId,
              categoryId: categoryId)
          : OfflineDatabaseService.getAllProducts(_branchId);

  static Future<List<Map<String, dynamic>>> getProductSizes(
          String productId) =>
      OfflineDatabaseService.getProductSizes(productId);

  static Future<String> saveProduct(Map<String, dynamic> data) async {
    final id = (data['id'] as String?)?.isNotEmpty == true
        ? data['id'] as String
        : _uuid.v4();
    await OfflineDatabaseService.upsertProduct(
      {...data, 'id': id},
      _branchId,
    );
    debugPrint('LocalDataService: saved product $id');
    return id;
  }

  static Future<void> deleteProduct(String id) =>
      OfflineDatabaseService.deleteProduct(id);

  // ── Global Extras ─────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getExtras() =>
      OfflineDatabaseService.getAllGlobalExtras(_branchId);

  static Future<String> saveExtra(Map<String, dynamic> data) async {
    final id = (data['id'] as String?)?.isNotEmpty == true
        ? data['id'] as String
        : _uuid.v4();
    await OfflineDatabaseService.upsertGlobalExtra(
      {...data, 'id': id},
      _branchId,
    );
    debugPrint('LocalDataService: saved extra $id');
    return id;
  }

  static Future<void> deleteExtra(String id) =>
      OfflineDatabaseService.deleteGlobalExtra(id);

  // ── Areas ─────────────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getAreas() =>
      OfflineDatabaseService.getAllAreas(_branchId);

  static Future<String> saveArea(Map<String, dynamic> data) async {
    final id = (data['id'] as String?)?.isNotEmpty == true
        ? data['id'] as String
        : _uuid.v4();
    await OfflineDatabaseService.upsertArea(
      {...data, 'id': id},
      _branchId,
    );
    debugPrint('LocalDataService: saved area $id');
    return id;
  }

  static Future<void> deleteArea(String id) =>
      OfflineDatabaseService.deleteArea(id);

  // ── Customers ─────────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getCustomers({
    String? search,
  }) =>
      OfflineDatabaseService.searchCustomers(_branchId, query: search);

  static Future<String> saveCustomer(Map<String, dynamic> data) async {
    final id = (data['id'] as String?)?.isNotEmpty == true
        ? data['id'] as String
        : _uuid.v4();
    await OfflineDatabaseService.saveCustomer(
      {...data, 'id': id},
      _branchId,
    );
    debugPrint('LocalDataService: saved customer $id');
    return id;
  }

  static Future<void> deleteCustomer(String id) =>
      OfflineDatabaseService.deleteCustomer(id);

  // ── Drivers ───────────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getDrivers() =>
      OfflineDatabaseService.getAllDrivers(_branchId);

  static Future<String> saveDriver(Map<String, dynamic> data) async {
    final id = (data['id'] as String?)?.isNotEmpty == true
        ? data['id'] as String
        : _uuid.v4();
    await OfflineDatabaseService.saveDriver(
      {...data, 'id': id},
      _branchId,
    );
    debugPrint('LocalDataService: saved driver $id');
    return id;
  }

  static Future<void> deleteDriver(String id) =>
      OfflineDatabaseService.deleteDriver(id);

  // ── Users ─────────────────────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> getUsers() =>
      OfflineDatabaseService.getUsers(_branchId);

  static Future<String> saveUser(Map<String, dynamic> data) async {
    final id = (data['id'] as String?)?.isNotEmpty == true
        ? data['id'] as String
        : _uuid.v4();
    await OfflineDatabaseService.upsertUser(
      {...data, 'id': id},
      _branchId,
    );
    debugPrint('LocalDataService: saved user $id');
    return id;
  }

  static Future<void> deleteUser(String id) =>
      OfflineDatabaseService.deleteUser(id);
}

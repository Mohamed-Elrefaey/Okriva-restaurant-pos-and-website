import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import '../local_database.dart';
import '../local_auth_service.dart';
import '../local_data_service.dart'; // broadened ID queries for areas/drivers

/// Fire-and-forget background push of catalog data to server.
///
/// Purpose: keep the server copy updated so the web customer site
/// (which reads from the server) always reflects the latest menu.
///
/// This is NEVER required for the POS to work — it is purely optional.
/// All failures are silently caught.  Never blocks the UI.
class CatalogServerSync {
  // Singleton guard: only one sync may run at a time.
  static bool _running = false;

  /// Push all catalog tables for the current branch to the server.
  /// Should be called after any catalog write (fire-and-forget) and
  /// from SyncScheduler every 5 minutes.
  static Future<void> pushCatalogToServer() async {
    if (_running) return;
    _running = true;
    try {
      await _doPush();
    } catch (e) {
      debugPrint('CatalogServerSync: failed (ok): $e');
    } finally {
      _running = false;
    }
  }

  static Future<void> _doPush() async {
    // Resolve identifiers
    final restaurantId = await LocalDatabase.resolveRestaurantId() ?? '';
    if (restaurantId.isEmpty) return;

    // Get the saved server base URL
    final baseUrl = UrlHelper.getApiUrl();
    if (baseUrl.isEmpty) return;

    // Get auth token (best-effort)
    final token = await _getToken();
    if (token == null || token.isEmpty) return;

    // Determine branchId — try the branch table first, fall back to restaurantId
    final branchId = await _resolveBranchId(restaurantId);
    if (branchId.isEmpty) return;

    // Gather catalog data from local SQLite.
    //
    // Categories, products and extras are stored with the *branchId* (server
    // cuid) in their restaurant_id column — not the restaurant row's own id.
    // CatalogService.syncFromServer passes branchId as the restaurantId arg to
    // syncCategories/syncProducts/syncGlobalExtras, so we must read them back
    // the same way.  Using restaurantId here returns 0 rows.
    //
    // Areas and drivers use LocalDataService (broadened IN-clause across all
    // known branch/restaurant UUIDs) so data is found regardless of which ID
    // was used when originally saved — critical after branchId migrations.
    final categories = await OfflineDatabaseService.getAllCategories(branchId);
    final products   = await OfflineDatabaseService.getAllProducts(branchId);
    final extras     = await OfflineDatabaseService.getAllGlobalExtras(branchId);
    final areas      = await LocalDataService.getAreas();    // broadened query
    final drivers    = await LocalDataService.getDrivers();  // broadened query
    final branches   = await _getLocalBranches();

    final headers = {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };
    const timeout = Duration(seconds: 15);

    // Push categories
    if (categories.isNotEmpty) {
      await http
          .post(
            Uri.parse('$baseUrl/branches/$branchId/categories/bulk-sync'),
            headers: headers,
            body: jsonEncode({'items': categories}),
          )
          .timeout(timeout);
    }

    // Push products
    if (products.isNotEmpty) {
      await http
          .post(
            Uri.parse('$baseUrl/branches/$branchId/products/bulk-sync'),
            headers: headers,
            body: jsonEncode({'items': products}),
          )
          .timeout(timeout);
    }

    // Push extras
    if (extras.isNotEmpty) {
      await http
          .post(
            Uri.parse('$baseUrl/global-extras/bulk-sync'),
            headers: headers,
            body: jsonEncode({'items': extras, 'restaurantId': restaurantId}),
          )
          .timeout(timeout);
    }

    // Push areas
    if (areas.isNotEmpty) {
      await http
          .post(
            Uri.parse('$baseUrl/branches/$branchId/areas/bulk-sync'),
            headers: headers,
            body: jsonEncode({'items': areas}),
          )
          .timeout(timeout);
    }

    // Push drivers
    if (drivers.isNotEmpty) {
      await http
          .post(
            Uri.parse('$baseUrl/branches/$branchId/drivers/bulk-sync'),
            headers: headers,
            body: jsonEncode({'items': drivers}),
          )
          .timeout(timeout);
    }

    // Push branches so the customer web sees all local branches
    if (branches.isNotEmpty) {
      await http
          .post(
            Uri.parse('$baseUrl/branches/bulk-sync'),
            headers: headers,
            body: jsonEncode({'items': branches}),
          )
          .timeout(timeout);
    }

    debugPrint('CatalogServerSync: pushed ${categories.length} categories, '
        '${products.length} products, ${extras.length} extras, '
        '${areas.length} areas, ${drivers.length} drivers, '
        '${branches.length} branches to server');
  }

  static Future<String> _resolveBranchId(String restaurantId) async {
    try {
      final db = await LocalDatabase.database;
      final rows = await db.query(
        'branch',
        where: 'restaurant_id = ? AND is_main = 1',
        whereArgs: [restaurantId],
        limit: 1,
      );
      if (rows.isNotEmpty) return rows.first['id'] as String? ?? '';
      // Fallback: first branch
      final all = await db.query(
        'branch',
        where: 'restaurant_id = ?',
        whereArgs: [restaurantId],
        limit: 1,
      );
      return all.isNotEmpty ? (all.first['id'] as String? ?? '') : restaurantId;
    } catch (_) {
      return restaurantId;
    }
  }

  static Future<List<Map<String, dynamic>>> _getLocalBranches() async {
    try {
      final db = await LocalDatabase.database;
      return await db.query('branch', where: 'is_active = 1');
    } catch (_) {
      return [];
    }
  }

  static Future<String?> _getToken() async {
    try {
      final fromAuth = await LocalAuthService.getDeviceToken();
      if (fromAuth != null && fromAuth.isNotEmpty) return fromAuth;
    } catch (_) {}
    try {
      final fromDb = await OfflineDatabaseService.getPreference('auth_token');
      if (fromDb != null && fromDb.isNotEmpty) return fromDb;
    } catch (_) {}
    return null;
  }
}

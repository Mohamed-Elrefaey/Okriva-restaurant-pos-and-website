import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';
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

    // Determine branchId — try the branch table first, fall back to restaurantId
    final branchId = await _resolveBranchId(restaurantId);
    if (branchId.isEmpty) return;

    // Send BOTH credentials when available:
    //   • X-Api-Key   — the branch key (never expires), preferred by the server.
    //   • Authorization: Bearer — the admin JWT, used by the server as a
    //     fallback when the stored API key is missing or stale.
    // Sending both means a fresh install that hasn't cached the API key yet
    // (only a JWT) still syncs, and a stale key never blocks the push.
    final apiKey = await _getApiKey(branchId);
    final token  = await _getToken();
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'X-Branch-Id': branchId,
    };

    if (apiKey != null && apiKey.isNotEmpty) {
      headers['X-Api-Key'] = apiKey;
    }
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }

    if (!headers.containsKey('X-Api-Key') &&
        !headers.containsKey('Authorization')) {
      debugPrint('CatalogServerSync: no credentials (api key or JWT) — skipping');
      return;
    }

    // Gather catalog data from local SQLite.
    //
    // Categories, products and extras may be stored under any of several IDs
    // depending on which session originally saved them:
    //   • cashier session  → uses the local UUID created at device setup
    //   • admin session    → uses the server-validated cuid stored by login
    //   • CatalogService   → uses whatever branchId the server returned
    //
    // Using a single branchId (even the "correct" one from the branch table)
    // returns 0 rows when the data was written under a different ID.  We use
    // LocalDataService.allKnownIds() — the same broadened IN-clause strategy
    // that LocalDataService.getAreas() already uses — to find data regardless
    // of which ID was originally used.
    //
    // Areas and drivers already use LocalDataService directly (same approach).
    final knownIds = await LocalDataService.allKnownIds();
    final categories = await _queryByKnownIds('category', knownIds);
    final products   = await _queryByKnownIds('product', knownIds);
    final extras     = await _queryByKnownIds('global_extra', knownIds);
    final areas      = await LocalDataService.getAreas();    // broadened query
    final drivers    = await LocalDataService.getDrivers();  // broadened query
    final branches   = await _getLocalBranches();

    const timeout = Duration(seconds: 15);

    await _post('$baseUrl/branches/$branchId/categories/bulk-sync',
        headers, {'items': categories}, timeout);
    await _post('$baseUrl/branches/$branchId/products/bulk-sync',
        headers, {'items': products}, timeout);
    await _post('$baseUrl/global-extras/bulk-sync',
        headers, {'items': extras, 'restaurantId': restaurantId}, timeout);
    await _post('$baseUrl/branches/$branchId/areas/bulk-sync',
        headers, {'items': areas}, timeout);
    await _post('$baseUrl/branches/$branchId/drivers/bulk-sync',
        headers, {'items': drivers}, timeout);
    await _post('$baseUrl/branches/bulk-sync',
        headers, {'items': branches}, timeout);

    debugPrint('CatalogServerSync: pushed ${categories.length} categories, '
        '${products.length} products, ${extras.length} extras, '
        '${areas.length} areas, ${drivers.length} drivers, '
        '${branches.length} branches to server');
  }

  /// Get the branch API key from local storage (never expires).
  /// The branch table does not have an api_key column; the key is saved to
  /// SharedPreferences + OfflineDatabaseService preferences by
  /// LocalDatabase.saveBranchConfig() during login.
  static Future<String?> _getApiKey(String branchId) async {
    // 1. Try OfflineDatabaseService SQLite preferences (survives reset)
    try {
      final fromDb = await OfflineDatabaseService.getPreference('api_key');
      if (fromDb != null && fromDb.isNotEmpty) return fromDb;
    } catch (_) {}
    // 2. Try SharedPreferences (shorter-lived but often set first)
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = prefs.getString('api_key');
      if (key != null && key.isNotEmpty) return key;
    } catch (_) {}
    return null;
  }

  /// POST helper — skips empty item lists, logs non-2xx responses so silent
  /// failures (expired token, wrong branchId, server error) are visible in
  /// the console instead of being swallowed.
  static Future<void> _post(
    String url,
    Map<String, String> headers,
    Map<String, dynamic> body,
    Duration timeout,
  ) async {
    final items = body['items'];
    if (items is List && items.isEmpty) return;
    try {
      final resp = await http
          .post(Uri.parse(url), headers: headers, body: jsonEncode(body))
          .timeout(timeout);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        debugPrint('CatalogServerSync: ❌ POST $url → ${resp.statusCode}: ${resp.body.substring(0, resp.body.length.clamp(0, 200))}');
      }
    } catch (e) {
      debugPrint('CatalogServerSync: ❌ POST $url → $e');
    }
  }

  /// Resolve the branchId to put in the bulk-sync URL path.
  ///
  /// This MUST be the SERVER branch id (the cuid returned by the login
  /// response, e.g. `cmpv755l...`), not the local device UUID
  /// (e.g. `009097ff...`) that catalog rows may be stored under. Using the
  /// local UUID forces the server's resolveSyncBranch fallback and historically
  /// produced 401/empty-menu symptoms. The login flow saves the server id via
  /// LocalDatabase.saveBranchConfig() to SharedPreferences `branch_id` and the
  /// SQLite preference `device_branch_id` — prefer those.
  ///
  /// Local data is still gathered with LocalDataService.allKnownIds() (a
  /// broadened query), so it is found regardless of which id it was stored under.
  ///
  /// The server id is persisted under several keys depending on the login path:
  ///   • SharedPreferences `device_branch_id` (set on every successful login)
  ///   • SharedPreferences `branch_id`        (set by saveBranchConfig)
  ///   • SQLite preference  `device_branch_id`
  /// Check all of them before falling back to the local branch table.
  static Future<String> _resolveBranchId(String restaurantId) async {
    // 1. SharedPreferences — the server branch id lives here in practice.
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in const ['device_branch_id', 'branch_id', 'main_branch_id']) {
        final v = prefs.getString(key);
        if (v != null && v.isNotEmpty) return v;
      }
    } catch (_) {}

    // 2. SQLite preferences (survive logout / SharedPreferences wipe).
    try {
      for (final key in const ['device_branch_id', 'branch_id']) {
        final v = await OfflineDatabaseService.getPreference(key);
        if (v != null && v.isNotEmpty) return v;
      }
    } catch (_) {}

    // 3. Fallback: the local branch table (may hold a device UUID; the server
    //    resolveSyncBranch will route it to the main branch).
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

  /// Query [table] for all rows whose restaurant_id is in [knownIds].
  /// Mirrors the broadened-IN-clause strategy in LocalDataService.getAreas()
  /// so we find data regardless of which session originally stored it.
  static Future<List<Map<String, dynamic>>> _queryByKnownIds(
      String table, Set<String> knownIds) async {
    if (knownIds.isEmpty) return [];
    try {
      final db = await LocalDatabase.database;
      final placeholders = List.filled(knownIds.length, '?').join(',');
      return db.rawQuery(
        'SELECT * FROM "$table" WHERE restaurant_id IN ($placeholders)',
        knownIds.toList(),
      );
    } catch (_) {
      return [];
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

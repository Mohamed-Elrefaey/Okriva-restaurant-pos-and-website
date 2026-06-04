import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../connectivity_service.dart';
import '../local_database.dart';
import '../restaurant_api_service.dart';

/// Result of a buffer push attempt.
class SyncPushResult {
  final bool success;
  final int  itemCount;
  final bool nothingToSync;

  const SyncPushResult._(this.success, this.itemCount, this.nothingToSync);

  factory SyncPushResult.success(int count) => SyncPushResult._(true, count, false);
  factory SyncPushResult.nothing()          => const SyncPushResult._(true, 0, true);
  factory SyncPushResult.failed()           => const SyncPushResult._(false, 0, false);
}

/// Pushes unsynced local operational data (orders, shifts, expenses) to the
/// server buffer. The server forwards live to the admin or stores it until the
/// admin reconnects.
///
/// Marks rows as `synced_at` only after a confirmed 200 from the server.
class SyncPushService {
  static RestaurantApiService? _api;
  static bool _isPushing = false;

  static void configure(RestaurantApiService api) => _api = api;

  /// NOTE: API key is saved under 'api_key' by LocalDatabase.saveBranchConfig().
  /// Must use the same key to find it. Fallback to old key for backward compat.
  static const _kApiKeyPref = 'api_key';

  /// Collects all unsynced data and pushes it in one batch.
  static Future<SyncPushResult> push() async {
    if (_isPushing) return SyncPushResult.nothing();
    final api = _api;
    if (api == null) return SyncPushResult.failed();

    if (!await ConnectivityService.isOnline()) return SyncPushResult.failed();

    _isPushing = true;
    try {
      final orders   = await LocalDatabase.getUnsyncedOrders();
      final shifts   = await LocalDatabase.getUnsyncedShifts();
      final expenses = await LocalDatabase.getUnsyncedExpenses();

      if (orders.isEmpty && shifts.isEmpty && expenses.isEmpty) {
        return SyncPushResult.nothing();
      }

      final branchId = await _resolveBranchId();
      final payload = <String, dynamic>{
        'branchId':  branchId,
        'timestamp': DateTime.now().millisecondsSinceEpoch,
        'orders':    orders,
        'shifts':    shifts,
        'expenses':  expenses,
      };

      final apiKey = await _getApiKey();
      final ok = await api.pushSyncBuffer(payload, dataType: 'mixed', apiKey: apiKey);

      if (!ok) {
        debugPrint('SyncPushService: server rejected push');
        return SyncPushResult.failed();
      }

      // Mark everything as synced
      await LocalDatabase.markOrdersSynced(
          orders.map((o) => o['id'] as String).toList());
      await LocalDatabase.markShiftsSynced(
          shifts.map((s) => s['id'] as String).toList());
      await LocalDatabase.markExpensesSynced(
          expenses.map((e) => e['id'] as String).toList());

      final total = orders.length + shifts.length + expenses.length;
      debugPrint('SyncPushService: pushed $total items to buffer');
      return SyncPushResult.success(total);
    } catch (e) {
      debugPrint('SyncPushService: push error: $e');
      return SyncPushResult.failed();
    } finally {
      _isPushing = false;
    }
  }

  /// Fire-and-forget triggers after important local actions.
  static void triggerAfterOrder()   => push().catchError((_) => SyncPushResult.failed());
  static void triggerAfterShift()   => push().catchError((_) => SyncPushResult.failed());
  static void triggerAfterExpense() => push().catchError((_) => SyncPushResult.failed());

  // ── Helpers ────────────────────────────────────────────────────────────────

  static Future<String> _resolveBranchId() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString('device_branch_id') ?? '';
    if (id.isNotEmpty) return id;
    final branches = await LocalDatabase.getLocalBranches();
    return branches.isNotEmpty ? branches.first['id'] as String? ?? '' : '';
  }

  static Future<String?> _getApiKey() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kApiKeyPref);
  }
}

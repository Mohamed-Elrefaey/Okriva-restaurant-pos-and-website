import 'package:flutter/foundation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../connectivity_service.dart';
import '../local_database.dart';
import '../restaurant_api_service.dart';

/// Admin-only: pulls buffered data (orders, shifts, expenses from all branches)
/// from the server, saves it locally, then confirms receipt so the server can
/// clear the buffer.
class SyncPullService {
  static RestaurantApiService? _api;
  static bool _isPulling = false;

  static void configure(RestaurantApiService api) => _api = api;

  /// Pulls and persists all pending buffered items. Returns the number applied.
  static Future<int> pullBufferedData() async {
    if (_isPulling) return 0;
    final api = _api;
    if (api == null) return 0;
    if (!await ConnectivityService.isOnline()) return 0;

    _isPulling = true;
    try {
      final data = await api.pullSyncBuffer();
      if (data == null) return 0;

      final items = (data['items'] as List?) ?? [];
      if (items.isEmpty) return 0;

      final confirmedIds = <String>[];
      for (final raw in items) {
        final item = Map<String, dynamic>.from(raw as Map);
        final bufferId = item['id'] as String? ?? '';
        final branchId = item['branchId'] as String? ?? '';
        final payload  = Map<String, dynamic>.from(
            (item['payload'] as Map?) ?? const {});

        try {
          await _saveToLocal(branchId, payload);
          if (bufferId.isNotEmpty) confirmedIds.add(bufferId);
        } catch (e) {
          debugPrint('SyncPullService: failed to apply item $bufferId: $e');
        }
      }

      // Confirm receipt → server deletes the buffer rows.
      if (confirmedIds.isNotEmpty) {
        await api.clearSyncBuffer(confirmedIds);
        debugPrint('SyncPullService: applied + cleared ${confirmedIds.length} items');
      }
      return confirmedIds.length;
    } catch (e) {
      debugPrint('SyncPullService: pull error: $e');
      return 0;
    } finally {
      _isPulling = false;
    }
  }

  /// Persists one branch's buffered payload (orders/shifts/expenses) locally.
  static Future<void> _saveToLocal(
      String branchId, Map<String, dynamic> payload) async {
    final orders   = (payload['orders']   as List?) ?? [];
    final shifts   = (payload['shifts']   as List?) ?? [];
    final expenses = (payload['expenses'] as List?) ?? [];

    for (final o in orders) {
      await LocalDatabase.saveBranchOrderFromBuffer(
          Map<String, dynamic>.from(o as Map), branchId);
    }

    final db = await LocalDatabase.database;
    for (final s in shifts) {
      final shift = Map<String, dynamic>.from(s as Map);
      await db.insert('cashier_shifts', {
        ...shift,
        'branch_id': branchId,
        'synced_at': DateTime.now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    for (final e in expenses) {
      final exp = Map<String, dynamic>.from(e as Map);
      await db.insert('expenses', {
        ...exp,
        'branch_id': branchId,
        'synced_at': DateTime.now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }
}

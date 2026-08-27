import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'local_database.dart';
import 'restaurant_api_service.dart';
import '../services/connectivity_service.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/utils/log.dart';

class BackgroundSyncService {
  final RestaurantApiService _api;
  Timer? _timer;
  bool _running = false;

  BackgroundSyncService(this._api);

  void start({Duration interval = const Duration(seconds: 10)}) {
    if (_running) return;
    _running = true;
    _timer = Timer.periodic(interval, (_) => processQueue());
    Log.d('BackgroundSync', 'started (interval=${interval.inSeconds}s)');
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _running = false;
    Log.d('BackgroundSync', 'stopped');
  }

  Future<void> processQueue() async {
    try {
      final online = await ConnectivityService.isOnline();
      if (!online) return;
      final pending = await LocalDatabase.getPendingSync();
      if (pending.isEmpty) return;
      Log.d('BackgroundSync', 'processing ${pending.length} pending item(s)');
      for (final row in pending) {
        await _processRow(row);
      }
      await LocalDatabase.clearSynced();
    } catch (e) {
      Log.e('BackgroundSync', 'processQueue error: $e');
    }
  }

  Future<void> _processRow(Map<String, dynamic> row) async {
    final id = row['id'] as int;
    final entity = row['entity'] as String;
    final action = row['sync_action'] as String;
    final data = jsonDecode(row['data'] as String) as Map<String, dynamic>;

    try {
      bool ok = false;
      switch ('$entity:$action') {
        case 'orders:INSERT':
          ok = await _syncOrderInsert(data);
          break;
        case 'orders:UPDATE':
          ok = await _syncOrderUpdate(data);
          break;
        case 'orders:DELETE':
          ok = await _syncOrderDelete(data);
          break;
        case 'shifts:INSERT':
          ok = await _syncShiftInsert(data);
          break;
        case 'shifts:UPDATE':
          ok = await _syncShiftUpdate(data);
          break;

        // Catalog deletes queued by LocalDatabase.delete*WithServer when the
        // server call failed. These used to fall into `default` and get marked
        // synced without ever being sent, so an offline delete vanished for good.
        case 'products:UPDATE':
          ok = await _syncProductUpdate(data);
          break;
        case 'products:DELETE':
          ok = await _syncDelete(data, _api.deleteProduct);
          break;
        case 'categories:DELETE':
          ok = await _syncDelete(data, _api.deleteCategory);
          break;
        case 'customers:DELETE':
          ok = await _syncDelete(data, _api.deleteCustomer);
          break;
        case 'drivers:DELETE':
          ok = await _syncDelete(data, _api.deleteDriver);
          break;
        case 'areas:DELETE':
          ok = await _syncDelete(data, _api.deleteArea);
          break;
        case 'global_extras:DELETE':
          ok = await _syncDelete(data, (extraId) async {
            await _api.deleteGlobalExtra(extraId); // returns void
            return true;
          });
          break;

        default:
          // Never mark an unknown row synced — that silently discards it.
          // Retrying keeps it visible until it either succeeds or exhausts
          // its attempts, which at least leaves a trace in the log.
          Log.w('BackgroundSync', 'unhandled $entity:$action — will retry');
          ok = false;
      }
      if (ok) {
        await LocalDatabase.markSynced(id);
      } else {
        await _incrementRetry(row);
      }
    } catch (e) {
      Log.e('BackgroundSync', '_processRow error: $e');
      await _incrementRetry(row);
    }
  }

  Future<bool> _syncOrderInsert(Map<String, dynamic> data) async {
    final result = await _api.createOrder(data);
    return result != null;
  }

  Future<bool> _syncOrderUpdate(Map<String, dynamic> data) async {
    final orderId = data['id'] as String?;
    if (orderId == null) return false;
    final result = await _api.updateOrder(orderId, data);
    return result != null;
  }

  Future<bool> _syncOrderDelete(Map<String, dynamic> data) async {
    final orderId = data['id'] as String?;
    if (orderId == null) return false;
    return _api.deleteOrder(orderId);
  }

  Future<bool> _syncShiftInsert(Map<String, dynamic> data) async {
    return _api.createShift(data);
  }

  /// Shared shape for the queued catalog deletes: every one of them carries
  /// just `{'id': ...}` and calls a `Future<bool> Function(String)` on the API.
  /// Push a product edit made while offline.
  ///
  /// On success the pending flag is cleared, which is what lets the next
  /// catalog sync overwrite the row again — until then it is protected so the
  /// server's older price cannot come back and undo the edit.
  Future<bool> _syncProductUpdate(Map<String, dynamic> data) async {
    final id = data['id'] as String?;
    if (id == null || id.isEmpty) return false;
    try {
      final payload = Map<String, dynamic>.from(data)..remove('id');
      final ok = await _api.updateProduct(id, payload);
      if (ok) {
        await OfflineDatabaseService.clearProductPendingFlag(id);
        Log.i('BackgroundSync', 'product $id updated on the server');
      }
      return ok;
    } catch (e) {
      Log.w('BackgroundSync', 'product $id update failed — will retry', e);
      return false;
    }
  }

  Future<bool> _syncDelete(
    Map<String, dynamic> data,
    Future<bool> Function(String id) call,
  ) async {
    final id = data['id'] as String?;
    if (id == null || id.isEmpty) {
      Log.d('BackgroundSync', 'delete row has no id, dropping');
      return true; // unrecoverable — retrying can never fix a missing id
    }
    return call(id);
  }

  Future<bool> _syncShiftUpdate(Map<String, dynamic> data) async {
    final shiftId = data['id'] as String?;
    if (shiftId == null) return false;
    return _api.updateShift(shiftId, data);
  }

  Future<void> _incrementRetry(Map<String, dynamic> row) async {
    final id = row['id'] as int;
    final retryCount = (row['retry_count'] as int?) ?? 0;
    if (retryCount >= 5) {
      // Giving up drops the change for good, so say so loudly rather than
      // logging it like routine progress — the queue can't grow unbounded,
      // but the operator needs to know something never reached the server.
      Log.w('BackgroundSync', 'GIVING UP after $retryCount retries — '
        'queue id=$id (${row['entity']}:${row['sync_action']}) '
        'was never sent to the server and is being discarded',
      );
      await LocalDatabase.markSynced(id);
    } else {
      await LocalDatabase.updateRetry(id, retryCount + 1);
    }
  }
}

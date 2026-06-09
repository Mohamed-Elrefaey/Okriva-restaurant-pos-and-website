import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'local_database.dart';
import 'restaurant_api_service.dart';
import '../services/connectivity_service.dart';

class BackgroundSyncService {
  final RestaurantApiService _api;
  Timer? _timer;
  bool _running = false;

  BackgroundSyncService(this._api);

  void start({Duration interval = const Duration(seconds: 10)}) {
    if (_running) return;
    _running = true;
    _timer = Timer.periodic(interval, (_) => processQueue());
    debugPrint('[BackgroundSync] started (interval=${interval.inSeconds}s)');
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _running = false;
    debugPrint('[BackgroundSync] stopped');
  }

  Future<void> processQueue() async {
    try {
      final online = await ConnectivityService.isOnline();
      if (!online) return;
      final pending = await LocalDatabase.getPendingSync();
      if (pending.isEmpty) return;
      debugPrint('[BackgroundSync] processing ${pending.length} pending item(s)');
      for (final row in pending) {
        await _processRow(row);
      }
      await LocalDatabase.clearSynced();
    } catch (e) {
      debugPrint('[BackgroundSync] processQueue error: $e');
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
        default:
          debugPrint('[BackgroundSync] unhandled $entity:$action, marking synced');
          ok = true;
      }
      if (ok) {
        await LocalDatabase.markSynced(id);
      } else {
        await _incrementRetry(row);
      }
    } catch (e) {
      debugPrint('[BackgroundSync] _processRow error: $e');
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

  Future<bool> _syncShiftUpdate(Map<String, dynamic> data) async {
    final shiftId = data['id'] as String?;
    if (shiftId == null) return false;
    return _api.updateShift(shiftId, data);
  }

  Future<void> _incrementRetry(Map<String, dynamic> row) async {
    final id = row['id'] as int;
    final retryCount = (row['retry_count'] as int?) ?? 0;
    if (retryCount >= 5) {
      debugPrint('[BackgroundSync] max retries reached for queue id=$id, skipping');
      await LocalDatabase.markSynced(id);
    } else {
      await LocalDatabase.updateRetry(id, retryCount + 1);
    }
  }
}

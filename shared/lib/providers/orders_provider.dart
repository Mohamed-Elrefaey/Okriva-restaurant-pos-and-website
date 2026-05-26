import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/order_model.dart';
import 'package:quickserve_shared/providers/time_settings_provider.dart';
import 'package:quickserve_shared/services/api_service.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';

class OrdersProvider extends ChangeNotifier {
  final ApiService _apiService;
  List<Order> _orders = [];
  List<Order> _webOrders = [];
  bool _isLoading = false;
  String? _error;

  OrdersProvider(this._apiService);

  List<Order> get orders => List.unmodifiable(_orders);
  List<Order> get webOrders => List.unmodifiable(_webOrders);
  bool get isLoading => _isLoading;
  String? get error => _error;

  int get webPendingCount => _webOrders.where((o) => o.status == 'NEW').length;

  List<Order> get todayOrders => _orders.where((o) {
    // Use TimeHelper.now() so manual-mode / offset adjustments are respected.
    final now = TimeHelper.now();
    return o.createdAt.year == now.year &&
        o.createdAt.month == now.month &&
        o.createdAt.day == now.day;
  }).toList();

  double get todayRevenue => todayOrders.fold(0, (sum, o) => sum + o.total);

  Future<void> loadOrders({String? restaurantId, String? status}) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final rid = restaurantId;

      if (rid != null && rid.isNotEmpty) {
        final ordersData = await OfflineDatabaseService.getAllOrders(
          rid,
          status: status,
        );

        if (ordersData.isNotEmpty) {
          _orders = ordersData.map((o) => Order.fromJson(o)).toList();
        } else {
          // Local DB empty — load from API directly
          _orders = await _apiService.getOrders(status: status);
        }

        // Background sync: merge server orders into local DB, purge stale
        // server rows, then re-read so unsynced offline orders are preserved.
        try {
          final serverOrders = await _apiService.getOrders(status: status);
          for (final order in serverOrders) {
            await OfflineDatabaseService.saveOrder(order.toJson());
          }
          final serverIds = serverOrders.map((o) => o.id).toSet();
          await OfflineDatabaseService.purgeStaleServerOrders(rid, serverIds);
          final merged = await OfflineDatabaseService.getAllOrders(rid, status: status);
          _orders = merged.map((o) => Order.fromJson(o)).toList();
        } catch (_) {}
      } else {
        _orders = await _apiService.getOrders(status: status);
      }
      _orders.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    } catch (e) {
      _error = e.toString();
    }

    _isLoading = false;
    notifyListeners();
  }

  Future<void> loadLocalOrders(String restaurantId, {String? status}) async {
    final ordersData = await OfflineDatabaseService.getAllOrders(
      restaurantId,
      status: status,
    );

    // Deduplicate: a POS order saved locally (local UUID) and later also saved
    // as a server order (server UUID) produces two rows with the same
    // order_number but different IDs.  Keep the row with the highest
    // last_modified so the freshest state wins.  Rows without an order_number
    // use their own ID as key and are always kept individually.
    final Map<String, Map<String, dynamic>> seen = {};
    for (final row in ordersData) {
      final num = (row['order_number'] as String?)?.trim() ?? '';
      final key = num.isNotEmpty ? 'num_$num' : 'id_${row['id']}';
      if (!seen.containsKey(key)) {
        seen[key] = row;
      } else {
        final existingTs = seen[key]!['last_modified'] as int? ?? 0;
        final newTs      = row['last_modified'] as int? ?? 0;
        if (newTs > existingTs) seen[key] = row;
      }
    }

    final parsed = <Order>[];
    for (final row in seen.values) {
      try { parsed.add(Order.fromJson(row)); } catch (_) {}
    }
    parsed.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    _orders = parsed;
    notifyListeners();
  }

  Future<void> loadWebOrders({String? restaurantId}) async {
    try {
      final rid = restaurantId;

      if (rid != null && rid.isNotEmpty) {
        final webData = await OfflineDatabaseService.getWebOrders(rid);

        if (webData.isNotEmpty) {
          _webOrders = webData.map((o) => Order.fromJson(o)).toList();
        } else {
          // Local DB empty — load from API directly
          _webOrders = await _apiService.getOrders(source: 'WEB');
          return;
        }

        try {
          final serverWeb = await _apiService.getOrders(source: 'WEB');
          for (final order in serverWeb) {
            await OfflineDatabaseService.saveOrder(order.toJson());
          }
          final refreshedData = await OfflineDatabaseService.getWebOrders(rid);
          _webOrders = refreshedData.map((o) => Order.fromJson(o)).toList();
        } catch (_) {}
      } else {
        _webOrders = await _apiService.getOrders(source: 'WEB');
      }
      _webOrders.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      notifyListeners();
    } catch (e) {
      _error = e.toString();
    }
  }

  Future<Order?> createOrder(Map<String, dynamic> data, {bool isOfflinePending = false}) async {
    try {
      // Save to local database first (always)
      final localId = data['id'] ?? DateTime.now().millisecondsSinceEpoch.toString();
      data['id'] = localId;
      data['isSynced'] = false;
      if (isOfflinePending) {
        data['is_synced'] = 0;
        data['source'] = 'POS';
      }
      await OfflineDatabaseService.saveOrder(data);

      // Return local order immediately
      final savedOrder = await OfflineDatabaseService.getOrderById(localId);
      if (savedOrder != null) {
        final order = Order.fromJson(savedOrder);
        _orders.insert(0, order);
        notifyListeners();
      }

      // Try to sync to backend (best-effort, non-blocking)
      if (!isOfflinePending) {
        try {
          final serverOrder = await _apiService.createOrder(data);
          if (serverOrder != null) {
            await OfflineDatabaseService.markOrderAsSynced(localId);
            // Update with server data
            await OfflineDatabaseService.saveOrder(serverOrder.toJson());
            final index = _orders.indexWhere((o) => o.id == localId);
            if (index != -1) {
              _orders[index] = serverOrder;
              notifyListeners();
            }
            return serverOrder;
          }
        } catch (_) {
          // Will be synced by BackgroundSyncService later
        }
      }

      return Order.fromJson(data);
    } catch (e) {
      _error = e.toString();
    }
    return null;
  }

  Future<bool> updateOrderStatus(String orderId, String status) async {
    // Update locally first
    await OfflineDatabaseService.updateOrderStatus(orderId, status);
    final index = _orders.indexWhere((o) => o.id == orderId);
    if (index != -1) {
      _orders[index] = Order.fromJson({
        ..._orders[index].toJson(),
        'status': status,
        'updatedAt': DateTime.now().toIso8601String(),
      });
    }
    final webIndex = _webOrders.indexWhere((o) => o.id == orderId);
    if (webIndex != -1) {
      _webOrders[webIndex] = Order.fromJson({
        ..._webOrders[webIndex].toJson(),
        'status': status,
        'updatedAt': DateTime.now().toIso8601String(),
      });
    }
    notifyListeners();

    // Try backend sync
    try {
      final updated = await _apiService.updateOrderStatus(orderId, status);
      if (updated != null) {
        if (index != -1) _orders[index] = updated;
        if (webIndex != -1) _webOrders[webIndex] = updated;
        notifyListeners();
      }
    } catch (_) {}
    return true;
  }

  Future<bool> acceptOrder(String orderId) async {
    await updateOrderStatus(orderId, 'ACCEPTED');
    try {
      final updated = await _apiService.acceptOrder(orderId);
      if (updated != null) {
        final index = _orders.indexWhere((o) => o.id == orderId);
        if (index != -1) _orders[index] = updated;
        _webOrders.removeWhere((o) => o.id == orderId);
        notifyListeners();
        return true;
      }
    } catch (_) {}
    return true;
  }

  Future<bool> rejectOrder(String orderId, {String? reason}) async {
    await updateOrderStatus(orderId, 'CANCELLED');
    try {
      final updated = await _apiService.rejectOrder(orderId, reason: reason);
      if (updated != null) {
        final index = _orders.indexWhere((o) => o.id == orderId);
        if (index != -1) _orders[index] = updated;
        _webOrders.removeWhere((o) => o.id == orderId);
        notifyListeners();
        return true;
      }
    } catch (_) {}
    return true;
  }

  Future<Order?> updateOrder(String orderId, Map<String, dynamic> data) async {
    try {
      final updated = await _apiService.updateOrder(orderId, data);
      if (updated != null) {
        final index = _orders.indexWhere((o) => o.id == orderId);
        if (index != -1) _orders[index] = updated;
        final webIndex = _webOrders.indexWhere((o) => o.id == orderId);
        if (webIndex != -1) _webOrders[webIndex] = updated;
        notifyListeners();
        return updated;
      }
    } catch (e) {
      _error = 'فشل تحديث الطلب';
    }
    return null;
  }

  Future<bool> deleteOrder(String orderId) async {
    // Delete locally first — works offline and for orders that never reached
    // the server (local UUID won't exist on server until synced).
    try {
      await OfflineDatabaseService.deleteOrder(orderId);
    } catch (_) {}
    _orders.removeWhere((o) => o.id == orderId);
    _webOrders.removeWhere((o) => o.id == orderId);
    notifyListeners();

    // Best-effort server delete — backend now also matches by offlineId so
    // POS-created orders are found even when Flutter holds the local UUID.
    try {
      await _apiService.deleteOrder(orderId);
    } catch (_) {}

    return true;
  }

  Future<bool> payWebOrder(String orderId, String paymentMethod) async {
    await OfflineDatabaseService.updateOrderPayment(orderId, true);
    try {
      final updated = await _apiService.payOrder(orderId, paymentMethod);
      if (updated != null) {
        final index = _orders.indexWhere((o) => o.id == orderId);
        if (index != -1) _orders[index] = updated;
        final webIndex = _webOrders.indexWhere((o) => o.id == orderId);
        if (webIndex != -1) _webOrders[webIndex] = updated;
        notifyListeners();
        return true;
      }
    } catch (_) {}
    return true;
  }

  void addOrUpdateWebOrder(Order order) {
    // Save to local database as well
    OfflineDatabaseService.saveOrder(order.toJson());
    final index = _webOrders.indexWhere((o) => o.id == order.id);
    if (index != -1) {
      _webOrders[index] = order;
    } else {
      _webOrders.insert(0, order);
    }
    notifyListeners();
  }
}

import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/order_model.dart';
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
    final now = DateTime.now();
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

        // Non-blocking background sync
        try {
          final serverOrders = await _apiService.getOrders(status: status);
          if (serverOrders.isNotEmpty) {
            for (final order in serverOrders) {
              await OfflineDatabaseService.saveOrder(order.toJson());
            }
            _orders = serverOrders;
          }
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
    _orders = ordersData.map((o) => Order.fromJson(o)).toList();
    _orders.sort((a, b) => b.createdAt.compareTo(a.createdAt));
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
    try {
      final success = await _apiService.deleteOrder(orderId);
      if (success) {
        _orders.removeWhere((o) => o.id == orderId);
        _webOrders.removeWhere((o) => o.id == orderId);
        notifyListeners();
        return true;
      }
    } catch (e) {
      _error = 'فشل حذف الطلب';
    }
    return false;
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

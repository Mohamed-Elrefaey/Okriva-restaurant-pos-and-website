import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/order_model.dart';
import 'package:quickserve_shared/providers/time_settings_provider.dart';
import 'package:quickserve_shared/services/api_service.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import '../utils/log.dart';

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

  double get todayRevenue => todayOrders
      .where((o) => o.contributesToRevenue)
      .fold(0, (sum, o) => sum + o.total);

  Future<void> loadOrders({String? restaurantId, String? status}) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final rid = restaurantId;

      if (rid != null && rid.isNotEmpty) {
        // Local-only: SQLite is the source of truth for orders.
        // No server fetch here — orders are created locally and synced to
        // server as a background push, never pulled back.
        await loadLocalOrders(rid, status: status);
        return; // loadLocalOrders already calls notifyListeners()
      }
      // No restaurantId — nothing to load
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
    //
    // The key includes the creation DATE so that orders from different
    // shifts that share the same order_number (e.g. '#1' resets each day
    // from the server's daily serial counter) are NOT collapsed together.
    // True duplicates of the same order always have the same creation date.
    final Map<String, Map<String, dynamic>> seen = {};
    for (var rowIndex = 0; rowIndex < ordersData.length; rowIndex++) {
      final row = ordersData[rowIndex];
      final num = (row['order_number'] as String?)?.trim() ?? '';
      if (num.isEmpty) {
        // No order number → always keep as individual row keyed by id.
        seen['id_${row['id']}'] = row;
        continue;
      }
      // Use the ISO date prefix (YYYY-MM-DD) so orders from different days
      // are never merged, even when they share the same order number.
      final createdAt = row['created_at'] as String? ?? '';
      final datePart =
          createdAt.length >= 10 ? createdAt.substring(0, 10) : createdAt;
      final key = 'num_${num}_$datePart';
      if (!seen.containsKey(key)) {
        seen[key] = row;
      } else {
        final existingTs = seen[key]!['last_modified'] as int? ?? 0;
        final newTs = row['last_modified'] as int? ?? 0;
        if (newTs > existingTs) seen[key] = row;
      }
      // Large local histories used to monopolize the UI isolate while the
      // user was navigating between cashier/admin. Yield periodically so
      // Windows can continue painting and receiving clicks.
      if (rowIndex > 0 && rowIndex % 250 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    final parsed = <Order>[];
    var parsedIndex = 0;
    for (final row in seen.values) {
      try {
        parsed.add(Order.fromJson(row));
      } catch (e) {
        Log.w('Orders', 'loadLocalOrders failed', e);
      }
      parsedIndex++;
      if (parsedIndex % 250 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    parsed.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    _orders = parsed;
    notifyListeners();
  }

  Future<void> loadWebOrders({String? restaurantId}) async {
    try {
      final rid = restaurantId;

      if (rid != null && rid.isNotEmpty) {
        // Local-only: BackgroundSyncService._fetchNewWebOrders() already
        // pulls new web orders from the server into local SQLite.
        // Reading from local DB here avoids double server calls and works offline.
        final webData = await OfflineDatabaseService.getWebOrders(rid);
        _webOrders = webData.map((o) => Order.fromJson(o)).toList();
      }
      _webOrders.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      notifyListeners();
    } catch (e) {
      _error = e.toString();
    }
  }

  Future<Order?> createOrder(Map<String, dynamic> data,
      {bool isOfflinePending = false}) async {
    try {
      // Save to local database first (always)
      final localId =
          data['id'] ?? DateTime.now().millisecondsSinceEpoch.toString();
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
    } catch (e) {
      Log.w('Orders', 'updateOrderStatus failed', e);
    }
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
    } catch (e) {
      Log.w('Orders', 'acceptOrder failed', e);
    }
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
    } catch (e) {
      Log.w('Orders', 'rejectOrder failed', e);
    }
    return true;
  }

  Future<Order?> updateOrder(String orderId, Map<String, dynamic> data) async {
    // Derive totals from items if provided
    final items = data['items'] as List?;
    final deliveryFee = (data['deliveryFee'] as num?)?.toDouble() ?? 0;
    final discount = (data['discount'] as num?)?.toDouble() ?? 0;
    final tax = (data['tax'] as num?)?.toDouble() ?? 0;
    double subtotal = 0;
    if (items != null) {
      subtotal = items.fold(
          0.0, (s, e) => s + (e['unitPrice'] as num) * (e['quantity'] as int));
    }
    final total = subtotal + deliveryFee + tax - discount;

    // 1 — Write locally first (always works offline / for unsynced orders)
    try {
      await OfflineDatabaseService.updateOrderLocally(orderId, {
        ...data,
        if (items != null) 'subtotal': subtotal,
        if (items != null) 'total': total,
      });
    } catch (e) {
      Log.w('Orders', '⚠️ updateOrder local write: $e');
    }

    // 2 — Build an updated Order from in-memory state + applied changes
    final index = _orders.indexWhere((o) => o.id == orderId);
    final webIndex = _webOrders.indexWhere((o) => o.id == orderId);
    Order? localResult;
    if (index != -1) {
      try {
        final json = Map<String, dynamic>.from(_orders[index].toJson());
        if (data.containsKey('type')) json['type'] = data['type'];
        if (data.containsKey('status')) json['status'] = data['status'];
        if (data.containsKey('isPaid')) json['isPaid'] = data['isPaid'];
        if (data.containsKey('paymentMethod')) {
          json['paymentMethod'] = data['paymentMethod'];
        }
        if (data.containsKey('customerName')) {
          json['customerName'] = data['customerName'];
        }
        if (data.containsKey('customerPhone')) {
          json['customerPhone'] = data['customerPhone'];
        }
        if (data.containsKey('deliveryAddress')) {
          json['deliveryAddress'] = data['deliveryAddress'];
        }
        if (data.containsKey('areaId')) json['areaId'] = data['areaId'];
        json['deliveryFee'] = deliveryFee;
        json['discount'] = discount;
        json['tax'] = tax;
        if (data.containsKey('notes')) json['notes'] = data['notes'];
        if (items != null) {
          json['items'] = items;
          json['subtotal'] = subtotal;
          json['total'] = total;
        }
        localResult = Order.fromJson(json);
        _orders[index] = localResult;
        if (webIndex != -1) _webOrders[webIndex] = localResult;
        notifyListeners();
      } catch (e) {
        Log.w('Orders', '⚠️ updateOrder reconstruct: $e');
      }
    }

    // 3 — Try server best-effort; use server result when available
    try {
      final apiResult = await _apiService.updateOrder(orderId, data);
      if (apiResult != null) {
        if (index != -1) _orders[index] = apiResult;
        if (webIndex != -1) _webOrders[webIndex] = apiResult;
        notifyListeners();
        return apiResult;
      }
    } catch (e) {
      Log.w('Orders', 'updateOrder failed', e);
    }

    return localResult;
  }

  Future<bool> deleteOrder(String orderId) async {
    // Delete locally first — works offline and for orders that never reached
    // the server (local UUID won't exist on server until synced).
    try {
      await OfflineDatabaseService.deleteOrder(orderId);
    } catch (e) {
      Log.w('Orders', 'deleteOrder failed', e);
    }
    _orders.removeWhere((o) => o.id == orderId);
    _webOrders.removeWhere((o) => o.id == orderId);
    notifyListeners();

    // Best-effort server delete — backend now also matches by offlineId so
    // POS-created orders are found even when Flutter holds the local UUID.
    try {
      await _apiService.deleteOrder(orderId);
    } catch (e) {
      Log.w('Orders', 'deleteOrder failed', e);
    }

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
    } catch (e) {
      Log.w('Orders', 'payWebOrder failed', e);
    }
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

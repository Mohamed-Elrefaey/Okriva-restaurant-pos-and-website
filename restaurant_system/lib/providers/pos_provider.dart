import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/providers/orders_provider.dart';
import 'package:quickserve_shared/models/area_model.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import '../services/pos_local_storage.dart';
import '../services/restaurant_api_service.dart';
import '../services/shift_service.dart';
import '../services/socket_service.dart';
import '../services/sync_service.dart';
import '../services/sync/sync_push_service.dart';

class PosProvider extends ChangeNotifier {
  final RestaurantApiService _apiService;

  ProductsProvider? _productsProvider;
  OrdersProvider? _ordersProvider;
  String _restaurantId = ''; // cached for local order reloads

  List<Area> _areas = [];
  bool _isLoading = true;
  bool _isOnline = true;
  String? _error;
  bool _socketConnected = false;
  int _webOrdersBadge = 0;
  int _unpaidOrdersBadge = 0;
  bool _isAcceptingWebOrders = true;
  bool _isToggling = false;
  bool _isServerReachable = false;
  // Incremented every time an order is saved to local DB so that
  // UnpaidOrdersScreen can react immediately (offline-first).
  int _localOrdersVersion = 0;
  bool _hasActiveShift = false;

  PosProvider(this._apiService);

  List<Area> get areas => _areas;
  bool get isLoading => _isLoading;
  bool get isOnline => _isOnline;
  String? get error => _error;
  bool get socketConnected => _socketConnected;
  int get webOrdersBadge => _webOrdersBadge;
  int get unpaidOrdersBadge => _unpaidOrdersBadge;
  bool get isAcceptingWebOrders => _isAcceptingWebOrders;
  bool get showWebOrdersPanel => _isServerReachable && _isAcceptingWebOrders && _hasActiveShift;
  bool get isToggling => _isToggling;
  bool get isServerReachable => _isServerReachable;
  int get localOrdersVersion => _localOrdersVersion;
  bool get hasActiveShift => _hasActiveShift;

  Future<void> checkActiveShift(String branchId) async {
    if (branchId.isEmpty) return;
    final shift = await ShiftService.getActiveShift(branchId);
    _hasActiveShift = shift != null;
    notifyListeners();
  }

  void setShiftActive(bool value) {
    _hasActiveShift = value;
    notifyListeners();
  }

  /// Called by CartPanel immediately after an order is saved to local DB.
  /// Causes UnpaidOrdersScreen to refresh without waiting for the poll timer.
  void notifyLocalOrderCreated() {
    _localOrdersVersion++;
    notifyListeners();
    // Push the new order to the server buffer (fire-and-forget).
    SyncPushService.triggerAfterOrder();
  }

  /// Expose SocketService's connection status for UI indicators
  Stream<bool> get socketConnectionStatus => SocketService.connectionStatus;

  Future<void> init(
    ProductsProvider productsProvider,
    OrdersProvider ordersProvider, {
    String? restaurantId,
    String? branchId,
  }) async {
    _productsProvider = productsProvider;
    _ordersProvider = ordersProvider;
    if (restaurantId != null && restaurantId.isNotEmpty) _restaurantId = restaurantId;
    await PosLocalStorage.init();
    await loadData(restaurantId: restaurantId, branchId: branchId);
  }

  Future<void> loadData({String? restaurantId, String? branchId}) async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      if (_productsProvider != null) {
        // Categories/products are stored under branchId as the key
        // (set by LocalDataService.saveCategory/saveProduct in admin screens).
        // Always use branchId for the products provider so the POS menu
        // shows the same data that the admin saved.
        final productKey = (branchId != null && branchId.isNotEmpty)
            ? branchId
            : restaurantId;
        if (productKey != null && productKey.isNotEmpty) {
          await _productsProvider!.loadData(branchId: productKey);
        } else {
          await _productsProvider!.loadData();
        }
      }

      // Load areas from local SQLite — no server call needed
      final areaKey = restaurantId ?? branchId ?? '';
      if (areaKey.isNotEmpty) {
        final localAreas = await OfflineDatabaseService.getAreas(areaKey);
        if (localAreas.isNotEmpty) {
          _areas = localAreas.map((a) => Area.fromJson({
            'id': a['id'],
            'name': a['name'],
            'nameAr': a['name_ar'],
            'deliveryFee': a['delivery_fee'],
            'minOrder': a['min_order'],
            'estimatedTime': a['estimated_time'],
            'isActive': a['is_active'] == 1,
            'createdAt': DateTime.now().toIso8601String(),
            'updatedAt': DateTime.now().toIso8601String(),
          })).toList();
        } else {
          _areas = await PosLocalStorage.getAreas();
        }
      } else {
        _areas = await PosLocalStorage.getAreas();
      }

      // Refresh areas from server in background only — never blocks the UI.
      syncFromServer().catchError((_) {});
    } catch (e) {
      _error = e.toString();
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<void> loadWebOrdersStatus() async {
    // Local-first: read cached value from SQLite before any network call
    try {
      final slug = await OfflineDatabaseService.getPreference('last_restaurant_slug');
      if (slug != null) {
        final row = await OfflineDatabaseService.getRestaurant(slug);
        if (row != null) {
          _isAcceptingWebOrders = row['accepting_web_orders'] == 1;
          notifyListeners();
        }
      }
    } catch (_) {}

    // Background refresh — skip when no token (offline session)
    if (_apiService.token == null) return;
    try {
      final status = await _apiService.getWebOrdersStatus();
      _isAcceptingWebOrders = status.acceptingWebOrders;
      debugPrint('📡 Web orders status loaded: ${_isAcceptingWebOrders ? "مفعل" : "متوقف"}');
      // Persist server value back to local DB
      final slug = await OfflineDatabaseService.getPreference('last_restaurant_slug');
      if (slug != null) {
        await OfflineDatabaseService.updateWebOrdersStatus(slug, _isAcceptingWebOrders);
      }
    } catch (e) {
      debugPrint('Error loading web orders status: $e');
    }
    notifyListeners();
  }

  void updateWebOrdersStatus(bool accepting) {
    _isAcceptingWebOrders = accepting;
    notifyListeners();
    debugPrint('📡 Web orders status updated: ${accepting ? "مفعل" : "متوقف"}');
    // Persist so the value survives a server restart
    OfflineDatabaseService.getPreference('last_restaurant_slug').then((slug) {
      if (slug != null) OfflineDatabaseService.updateWebOrdersStatus(slug, accepting);
    }).catchError((_) {});
  }

  Future<bool> toggleWebOrders(bool newValue) async {
    if (_isToggling) return false;

    // Optimistic update — instant UI feedback regardless of connectivity
    _isAcceptingWebOrders = newValue;
    notifyListeners();

    // Persist locally immediately so the value survives if the server call fails
    Future<void> persistLocally(bool value) async {
      try {
        final slug = await OfflineDatabaseService.getPreference('last_restaurant_slug');
        if (slug != null) await OfflineDatabaseService.updateWebOrdersStatus(slug, value);
      } catch (_) {}
    }
    await persistLocally(newValue);

    // Offline session: no token — local update is the only action
    if (_apiService.token == null) {
      debugPrint('⚠️ Web orders toggle saved locally — server offline');
      return true;
    }

    _isToggling = true;
    notifyListeners();

    try {
      final result = await _apiService.toggleWebOrders(newValue);

      if (result.success) {
        _isAcceptingWebOrders = result.acceptingWebOrders;
        await persistLocally(result.acceptingWebOrders);
        debugPrint('✅ Web orders toggled to: ${result.acceptingWebOrders ? "مفعل" : "متوقف"}');
        _isToggling = false;
        notifyListeners();
        return true;
      }

      // Server rejected the change — rollback
      _isAcceptingWebOrders = !newValue;
      await persistLocally(!newValue);
      _isToggling = false;
      notifyListeners();
      return false;
    } catch (e) {
      debugPrint('Toggle web orders error: $e');
      // Network error — rollback optimistic update
      _isAcceptingWebOrders = !newValue;
      await persistLocally(!newValue);
      _isToggling = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> syncFromServer() async {
    try {
      final serverAreas = await _apiService.getAreas();
      if (serverAreas.isNotEmpty) {
        _areas = serverAreas;
        await PosLocalStorage.saveAreas(_areas);
      }
      _isOnline = true;
    } catch (e) {
      _isOnline = false;
      _error = 'Offline mode - using cached data';
    }
    notifyListeners();
  }

  void connectSocket(String restaurantId) {
    // Guard: skip if we're already connecting/connected to this restaurant.
    // Without this, repeated calls before the socket finishes connecting
    // accumulate callbacks (onConnect, onNewOrder, …) and fire them N times.
    if (SocketService.currentRestaurantId == restaurantId) return;

    final token = _apiService.token ?? '';
    if (token.isEmpty) return;

    SocketService.connect(restaurantId, token, type: 'pos');
    SocketService.onConnect(() {
      _socketConnected = true;
      _isOnline = true;
      _ordersProvider?.loadWebOrders();
      if (_restaurantId.isNotEmpty) _ordersProvider?.loadLocalOrders(_restaurantId);
      notifyListeners();
    });
    SocketService.onDisconnect(() {
      _socketConnected = false;
      _isOnline = false;
      notifyListeners();
    });
    SocketService.onNewOrder((data) => _handleWebOrderNew(data));
    SocketService.onOrderStatus((data) => _handleOrderStatusUpdate(data));
    SocketService.onWebOrdersStatus((data) {
      final isAccepting = data['acceptingWebOrders'] == true;
      updateWebOrdersStatus(isAccepting);
    });
    SocketService.onAreasUpdated((_) => _handleAreasUpdated());
  }

  void _handleOrderStatusUpdate(Map<String, dynamic> data) {
    _ordersProvider?.loadWebOrders();
    _ordersProvider?.loadOrders();
    notifyListeners();
  }

  void _handleWebOrderNew(Map<String, dynamic> data) {
    _ordersProvider?.loadWebOrders();
    _ordersProvider?.loadOrders();
    SyncService.notifyOrdersChanged();
    notifyListeners();
  }

  /// Called when socket receives areas:updated event — refresh from server
  void _handleAreasUpdated() {
    refreshAreas();
  }

  /// Force-fetch areas from server and update local state
  Future<void> refreshAreas() async {
    try {
      final serverAreas = await _apiService.getAreas();
      if (serverAreas.isNotEmpty) {
        _areas = serverAreas;
        await PosLocalStorage.saveAreas(_areas);
      }
    } catch (e) {
      debugPrint('Error refreshing areas: $e');
    }
    notifyListeners();
  }

  Area? getArea(String id) {
    try {
      return _areas.firstWhere((a) => a.id == id);
    } catch (e) {
      return null;
    }
  }

  void setOnlineStatus(bool status) {
    _isOnline = status;
    notifyListeners();
  }

  void updateWebOrdersBadge(int count) {
    _webOrdersBadge = count;
    notifyListeners();
  }

  void updateUnpaidOrdersBadge(int count) {
    _unpaidOrdersBadge = count;
    notifyListeners();
  }

  /// Called by the periodic HTTP ping in PosLayout.
  /// Transitions offline→online trigger a background data refresh.
  void updateServerReachable(bool reachable) {
    final wasOffline = !_isServerReachable;
    _isServerReachable = reachable;
    notifyListeners();
    if (reachable && wasOffline) {
      loadWebOrdersStatus();
      _ordersProvider?.loadWebOrders();
      if (_restaurantId.isNotEmpty) _ordersProvider?.loadLocalOrders(_restaurantId);
    }
  }

}

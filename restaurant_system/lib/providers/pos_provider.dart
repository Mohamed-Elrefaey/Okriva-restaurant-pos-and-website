import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/providers/orders_provider.dart';
import 'package:quickserve_shared/models/area_model.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import '../services/pos_local_storage.dart';
import '../services/restaurant_api_service.dart';
import '../services/local_auth_service.dart';
import '../services/local_database.dart';
import '../services/shift_service.dart';
import '../services/socket_service.dart';
import 'package:quickserve_shared/utils/log.dart';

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
  bool _isAcceptingWebOrders = false;
  bool _isToggling = false;
  bool _isServerReachable = false;
  bool _isCashierScreenActive = false;
  Timer? _heartbeatTimer;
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
  bool get showWebOrdersPanel =>
      _isServerReachable && _isAcceptingWebOrders && _hasActiveShift;
  bool get isToggling => _isToggling;
  bool get isServerReachable => _isServerReachable;
  int get localOrdersVersion => _localOrdersVersion;
  bool get hasActiveShift => _hasActiveShift;
  bool get isCashierScreenActive => _isCashierScreenActive;

  Future<void> checkActiveShift(String branchId) async {
    try {
      if (branchId.isEmpty) {
        Log.d('Pos', 'checkActiveShift: branchId empty → no shift');
        _hasActiveShift = false;
        ShiftService.updateSyncStatus(false);
        notifyListeners();
        return;
      }
      final shift = await ShiftService.getActiveShift(branchId);
      final active = shift != null;
      Log.d('Pos', 'checkActiveShift(branch=$branchId): active=$active');
      _hasActiveShift = active;
      ShiftService.updateSyncStatus(active);
      notifyListeners();
    } catch (e) {
      Log.e('Pos', 'checkActiveShift error: $e');
      // On error, fall back to the ShiftService cached value as best-effort.
      _hasActiveShift = ShiftService.isShiftActiveSync();
      notifyListeners();
    }
  }

  void setShiftActive(bool value) {
    _hasActiveShift = value;
    ShiftService.updateSyncStatus(value);
    notifyListeners();
  }

  /// The website is allowed to send live orders only while the cashier view is
  /// actually open.  We intentionally keep the socket connected on admin
  /// screens, but announce that no cashier is currently available there.
  void setCashierScreenActive(bool active) {
    if (_isCashierScreenActive == active) return;
    _isCashierScreenActive = active;
    emitPosStatus();
    notifyListeners();
  }

  /// Called on logout to reset runtime state that must be re-queried on next login.
  /// Does NOT end the shift in the database — only clears the cached in-memory flag.
  /// On next login, checkActiveShift(branchId) will re-query the DB to find the
  /// still-active shift, allowing multiple users to share the same shift session.
  void resetShiftState() {
    _hasActiveShift = false;
    _isCashierScreenActive = false;
    ShiftService.updateSyncStatus(false);
    _socketConnected = false;
    _isServerReachable = false;
    _stopHeartbeat();
  }

  /// Called by CartPanel immediately after an order is saved to local DB.
  /// Causes UnpaidOrdersScreen to refresh without waiting for the poll timer.
  void notifyLocalOrderCreated() {
    _localOrdersVersion++;
    notifyListeners();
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
    if (restaurantId != null && restaurantId.isNotEmpty) {
      _restaurantId = restaurantId;
    }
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
          await _productsProvider!.loadData(preferLocal: true);
        } else {
          await _productsProvider!.loadData(preferLocal: true);
        }
      }

      // Load areas from local SQLite — no server call needed
      final areaKey = restaurantId ?? branchId ?? '';
      if (areaKey.isNotEmpty) {
        final localAreas = await OfflineDatabaseService.getAreas(areaKey);
        if (localAreas.isNotEmpty) {
          _areas = localAreas
              .map(
                (a) => Area.fromJson({
                  'id': a['id'],
                  'name': a['name'],
                  'nameAr': a['name_ar'],
                  'deliveryFee': a['delivery_fee'],
                  'minOrder': a['min_order'],
                  'estimatedTime': a['estimated_time'],
                  'isActive': a['is_active'] == 1,
                  'createdAt': DateTime.now().toIso8601String(),
                  'updatedAt': DateTime.now().toIso8601String(),
                }),
              )
              .toList();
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
      final slug = await OfflineDatabaseService.getPreference(
        'last_restaurant_slug',
      );
      if (slug != null) {
        final row = await OfflineDatabaseService.getRestaurant(slug);
        if (row != null) {
          _isAcceptingWebOrders = row['accepting_web_orders'] == 1;
          notifyListeners();
        }
      }
    } catch (e) {
      Log.w('Pos', 'loadWebOrdersStatus failed', e);
    }

    // Background refresh — skip when no token (offline session)
    if (_apiService.token == null) return;
    try {
      final status = await _apiService.getWebOrdersStatus();
      if (status != null) {
        _isAcceptingWebOrders = status.acceptingWebOrders;
        Log.d(
          'Pos',
          '📡 Web orders status loaded: ${_isAcceptingWebOrders ? "مفعل" : "متوقف"}',
        );
        final slug = await OfflineDatabaseService.getPreference(
          'last_restaurant_slug',
        );
        if (slug != null) {
          await OfflineDatabaseService.updateWebOrdersStatus(
            slug,
            _isAcceptingWebOrders,
          );
        }
      }
    } catch (e) {
      Log.e('Pos', 'Error loading web orders status: $e');
    }
    notifyListeners();
  }

  void updateWebOrdersStatus(bool accepting) {
    _isAcceptingWebOrders = accepting;
    notifyListeners();
    Log.d(
      'Pos',
      '📡 Web orders status updated: ${accepting ? "مفعل" : "متوقف"}',
    );
    // Persist so the value survives a server restart
    OfflineDatabaseService.getPreference('last_restaurant_slug')
        .then((slug) {
          if (slug != null) {
            OfflineDatabaseService.updateWebOrdersStatus(slug, accepting);
          }
        })
        .catchError((_) {});
  }

  Future<bool> toggleWebOrders(bool newValue) async {
    if (_isToggling) return false;

    // Optimistic update — instant UI feedback regardless of connectivity
    _isAcceptingWebOrders = newValue;
    notifyListeners();

    // Persist locally immediately so the value survives if the server call fails
    Future<void> persistLocally(bool value) async {
      try {
        final slug = await OfflineDatabaseService.getPreference(
          'last_restaurant_slug',
        );
        if (slug != null) {
          await OfflineDatabaseService.updateWebOrdersStatus(slug, value);
        }
      } catch (e) {
        Log.w('Pos', 'persistLocally failed', e);
      }
    }

    await persistLocally(newValue);

    _isToggling = true;
    notifyListeners();

    try {
      final result = await _apiService.toggleWebOrders(newValue);

      if (result.success) {
        _isAcceptingWebOrders = result.acceptingWebOrders;
        await persistLocally(result.acceptingWebOrders);
        Log.d(
          'Pos',
          '✅ Web orders toggled to: ${result.acceptingWebOrders ? "مفعل" : "متوقف"}',
        );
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
      Log.e('Pos', 'Toggle web orders error: $e');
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

  void connectSocket(String label) {
    // Guard: skip if we're already connecting/connected.
    if (SocketService.currentRestaurantId == label &&
        SocketService.currentType == 'pos') {
      return;
    }

    final token = _apiService.token ?? '';
    if (token.isEmpty) {
      Log.w(
        'Pos',
        '⚠️ connectSocket: no JWT token yet — connecting without auth',
      );
    }

    SocketService.connect(label, token, type: 'pos');
    void onConnected() {
      _socketConnected = true;
      _isOnline = true;
      emitPosStatus();
      if (_isCashierScreenActive) {
        _ordersProvider?.loadWebOrders();
      }
      if (_restaurantId.isNotEmpty) {
        _ordersProvider?.loadLocalOrders(_restaurantId);
      }
      _startHeartbeat();
      _checkResetVersion();
      Log.d('Pos', '📡 Socket connected & registered');
      notifyListeners();
    }

    SocketService.onConnect(onConnected);
    SocketService.onDisconnect(() {
      _socketConnected = false;
      _isOnline = false;
      if (_isAcceptingWebOrders) {
        _isAcceptingWebOrders = false;
        _persistWebOrdersStatus(false);
      }
      notifyListeners();
    });
    SocketService.onNewOrder((data) => _handleWebOrderNew(data));
    SocketService.onOrderStatus((data) => _handleOrderStatusUpdate(data));
    SocketService.onWebOrdersStatus((data) {
      final isAccepting = data['acceptingWebOrders'] == true;
      updateWebOrdersStatus(isAccepting);
      // Sync local shift state with server — if the server reports the shift
      // ended, end it locally too.
      final serverShiftActive = data['hasActiveShift'] == true;
      if (_hasActiveShift && !serverShiftActive) {
        Log.d('Pos', '🔄 Server reports shift ended — syncing local state');
        _hasActiveShift = false;
        ShiftService.updateSyncStatus(false);
        notifyListeners();
      }
    });
    SocketService.onAreasUpdated((_) => _handleAreasUpdated());

    // When navigating from an admin-only session the socket already exists,
    // so onConnect will not fire again. Register the POS state immediately.
    if (SocketService.isConnected) onConnected();
  }

  void _handleOrderStatusUpdate(Map<String, dynamic> data) {
    if (!_isCashierScreenActive) {
      Log.d(
        'Pos',
        'Ignoring web order status event while cashier screen is closed',
      );
      return;
    }
    _ordersProvider?.loadWebOrders();
    _ordersProvider?.loadOrders();
    notifyListeners();
  }

  void _handleWebOrderNew(Map<String, dynamic> data) {
    if (!_isCashierScreenActive) {
      Log.d('Pos', 'Ignoring web order event while cashier screen is closed');
      return;
    }
    _ordersProvider?.loadWebOrders();
    _ordersProvider?.loadOrders();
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
      Log.e('Pos', 'Error refreshing areas: $e');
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

  /// Emit POS status to server via socket (cashier/shift state).
  void emitPosStatus() {
    SocketService.emit('register_branch', {
      'hasActiveCashier': _isCashierScreenActive,
      'hasActiveShift': _hasActiveShift,
      'cashierName': LocalAuthService.currentUser?.name ?? '',
    });
  }

  void _startHeartbeat() {
    _stopHeartbeat();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      SocketService.emit('pos:heartbeat', {});
    });
  }

  void _stopHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
  }

  /// Called by the periodic HTTP ping in PosLayout.
  /// Transitions offline→online trigger a background data refresh.
  /// Transitions online→offline disables web orders if they were enabled.
  void updateServerReachable(bool reachable) {
    final wasOffline = !_isServerReachable;
    _isServerReachable = reachable;
    if (!reachable && _isAcceptingWebOrders) {
      _isAcceptingWebOrders = false;
      _persistWebOrdersStatus(false);
    }
    notifyListeners();
    if (reachable && wasOffline) {
      loadWebOrdersStatus();
      _ordersProvider?.loadWebOrders();
      if (_restaurantId.isNotEmpty) {
        _ordersProvider?.loadLocalOrders(_restaurantId);
      }
    }
  }

  Future<void> _persistWebOrdersStatus(bool accepting) async {
    try {
      final slug = await OfflineDatabaseService.getPreference(
        'last_restaurant_slug',
      );
      if (slug != null) {
        await OfflineDatabaseService.updateWebOrdersStatus(slug, accepting);
      }
    } catch (e) {
      Log.w('Pos', '_persistWebOrdersStatus failed', e);
    }
  }

  /// Checks if the server has been reset since last check.
  /// If so, clears local cache to prevent stale data in reports.
  Future<void> _checkResetVersion() async {
    try {
      final uri = Uri.parse('${UrlHelper.getAdminApiUrl()}/reset-data/version');
      final response = await http.get(uri).timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return;
      final body = jsonDecode(response.body);
      if (body is! Map) return;
      final serverVersion = (body['version'] as String?) ?? '';
      if (serverVersion.isEmpty) return;

      final cachedVersion =
          await OfflineDatabaseService.getPreference('reset_version') ?? '';
      if (cachedVersion == serverVersion) return; // already up-to-date

      Log.d(
        'Pos',
        '🔄 Reset version mismatch (cached=$cachedVersion, server=$serverVersion) — clearing local cache',
      );
      await LocalDatabase.clearAllOperationalData();
      await OfflineDatabaseService.savePreference(
        'reset_version',
        serverVersion,
      );
      Log.d('Pos', '✅ Local cache cleared after detecting server reset');
    } catch (e) {
      Log.w('Pos', '⚠️ Could not check reset version: $e');
    }
  }
}

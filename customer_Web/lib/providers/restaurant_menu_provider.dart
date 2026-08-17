import 'dart:async';
import 'dart:developer' as dev;
import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/display_product.dart';
import 'package:quickserve_shared/utils/constants.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../services/customer_api_service.dart';

class RestaurantMenuProvider extends ChangeNotifier {
  final CustomerApiService _api;

  RestaurantDetail? _restaurant;
  MenuData? _menu;
  bool _isLoading = false;
  String? _error;
  String? _branchId;
  bool _isPosConnected = false;
  bool _hasActiveCashier = false;
  bool _hasActiveShift = false;
  bool _acceptingWebOrders = false;
  final Map<String, bool> _branchAccepting = {};
  final Map<String, bool> _branchPosConnected = {};
  final Map<String, bool> _branchHasCashier = {};
  final Map<String, bool> _branchHasShift = {};

  io.Socket? _socket;

  int _liveStatusRetries = 0;
  static const int _maxRetries = 3;
  Timer? _periodicRefreshTimer;
  Timer? _menuRefreshDebounce;

  RestaurantMenuProvider(this._api);

  RestaurantDetail? get restaurant => _restaurant;
  MenuData? get menu => _menu;
  bool get isLoading => _isLoading;
  String? get error => _error;
  String? get branchId => _branchId;
  bool get isPosConnected => _isPosConnected;
  bool get hasActiveCashier => _hasActiveCashier;
  bool get hasActiveShift => _hasActiveShift;
  bool get acceptingWebOrders => _acceptingWebOrders;

  List<DisplayProduct> get products => _menu?.products ?? [];
  List<Map<String, dynamic>> get categories => _menu?.categories ?? [];
  bool get isMultiBranchMode => (_restaurant?.branches.length ?? 0) > 1;
  bool get canOrder =>
      _acceptingWebOrders &&
      _isPosConnected &&
      _hasActiveCashier &&
      _hasActiveShift;

  Future<void> loadRestaurantMenu() async {
    if (_restaurant != null && !_isLoading) return;
    _isLoading = true;
    _error = null;
    notifyListeners();

    // Start socket in background immediately — never waits for HTTP.
    _connectSocket();

    dev.log(
        '🍔 loadRestaurantMenu: fetching /customer/restaurant + /customer/unified-menu',
        name: 'RestaurantMenu');
    try {
      final results = await Future.wait([
        _api.getRestaurantDetail(),
        _api.getUnifiedMenu(),
      ]).timeout(
        const Duration(seconds: 12),
        onTimeout: () =>
            throw Exception('تعذّر الاتصال بالسيرفر — تحقق من الشبكة'),
      );
      _restaurant = results[0] as RestaurantDetail;
      _menu = results[1] as MenuData;
      _branchId = _restaurant?.branches.isNotEmpty == true
          ? _restaurant!.branches.first.id
          : null;
      _branchAccepting.clear();
      _branchPosConnected.clear();
      _branchHasCashier.clear();
      _branchHasShift.clear();
      for (final b in _restaurant?.branches ?? []) {
        _branchAccepting[b.id] = b.acceptingWebOrders;
        _branchPosConnected[b.id] = false;
        _branchHasCashier[b.id] = false;
        _branchHasShift[b.id] = false;
      }
      _acceptingWebOrders = _restaurant?.hasAnyAcceptingBranch ?? false;
      dev.log(
          '✅ loaded: ${_menu?.products.length ?? 0} products, '
          '${_menu?.categories.length ?? 0} categories, '
          '${_restaurant?.branches.length ?? 0} branches '
          '(branchId=$_branchId, acceptingWebOrders=$_acceptingWebOrders)',
          name: 'RestaurantMenu');
      _fetchLiveStatus();
      _startPeriodicRefresh();
    } catch (e, st) {
      _error = e.toString();
      dev.log('❌ load failed: $e',
          name: 'RestaurantMenu', error: e, stackTrace: st);
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<void> refresh() async {
    _restaurant = null;
    _menu = null;
    await loadRestaurantMenu();
  }

  /// Public entry point for any widget to force a status refresh.
  Future<void> refreshWebOrdersStatus() async {
    _liveStatusRetries = 0;
    await _fetchLiveStatus();
  }

  Future<void> _fetchLiveStatus() async {
    if (_branchId == null) return;
    try {
      final futures = (_restaurant?.branches ?? [])
          .map((b) => _api.getWebOrdersStatus(b.id));
      final results = await Future.wait(futures);
      _liveStatusRetries = 0;
      for (int i = 0; i < (_restaurant?.branches.length ?? 0); i++) {
        final branch = _restaurant!.branches[i];
        final r = results[i];
        _branchAccepting[branch.id] = r['acceptingWebOrders'] as bool? ?? false;
        _branchPosConnected[branch.id] = r['isPosConnected'] as bool? ?? false;
        _branchHasCashier[branch.id] = r['hasActiveCashier'] as bool? ?? false;
        _branchHasShift[branch.id] = r['hasActiveShift'] as bool? ?? false;
      }
      _acceptingWebOrders = _branchAccepting.values.any((v) => v);
      _isPosConnected = _branchPosConnected.values.any((v) => v);
      _hasActiveCashier = _branchHasCashier.values.any((v) => v);
      _hasActiveShift = _branchHasShift.values.any((v) => v);
      notifyListeners();
    } catch (e) {
      _liveStatusRetries++;
      dev.log('❌ _fetchLiveStatus failed (attempt $_liveStatusRetries): $e',
          name: 'RestaurantMenu');
      if (_liveStatusRetries < _maxRetries) {
        final delay = Duration(seconds: _liveStatusRetries * 3);
        dev.log('⏳ Retrying _fetchLiveStatus in ${delay.inSeconds}s',
            name: 'RestaurantMenu');
        Future.delayed(delay, _fetchLiveStatus);
      }
    }
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }

  void reset() {
    _socket?.dispose();
    _socket = null;
    _statusFallbackTimer?.cancel();
    _periodicRefreshTimer?.cancel();
    _menuRefreshDebounce?.cancel();
    _restaurant = null;
    _menu = null;
    _error = null;
    _branchId = null;
    _isPosConnected = false;
    _hasActiveCashier = false;
    _hasActiveShift = false;
    _acceptingWebOrders = false;
    _branchAccepting.clear();
    _branchPosConnected.clear();
    _branchHasCashier.clear();
    _branchHasShift.clear();
    _isLoading = false;
    notifyListeners();
  }

  // ── Real-time presence tracking ───────────────────────────────────────────

  Timer? _statusFallbackTimer;

  void _startPeriodicRefresh() {
    _periodicRefreshTimer?.cancel();
    _periodicRefreshTimer = Timer.periodic(const Duration(seconds: 120), (_) {
      dev.log('⏰ Periodic status refresh', name: 'RestaurantMenu');
      _fetchLiveStatus();
    });
  }

  void _connectSocket() {
    _socket?.dispose();
    _statusFallbackTimer?.cancel();

    // Socket connects in background — never blocks UI.
    // Short timeout so failure is detected quickly and HTTP fallback kicks in.
    _socket = io.io(ApiConstants.socketUrl, <String, dynamic>{
      // 'polling' FIRST — matches Socket.IO's own default order. Starting
      // with a raw WebSocket (as ['websocket', 'polling'] does) throws a
      // native browser console error on any WS hiccup even though the
      // fallback still connects; starting with HTTP long-poll and upgrading
      // to WS afterward avoids that cold-start failure entirely.
      'transports': ['polling', 'websocket'],
      'autoConnect': true,
      'reconnection': true,
      'reconnectionAttempts': 10,
      'reconnectionDelay': 5000,
      'timeout': 5000,
      'query': {
        'type': 'customer',
      },
    });

    _socket!.onConnect((_) {
      dev.log('Socket connected', name: 'RestaurantMenu');
      _statusFallbackTimer?.cancel();
      _startPeriodicRefresh();
    });

    _socket!.onConnectError((_) {
      dev.log('Socket connect error, scheduling HTTP fallback',
          name: 'RestaurantMenu');
      _statusFallbackTimer?.cancel();
      _statusFallbackTimer = Timer(const Duration(seconds: 10), () {
        if (_branchId != null) {
          dev.log('HTTP fallback: fetching live status',
              name: 'RestaurantMenu');
          _fetchLiveStatus();
        }
      });
    });

    // Backend emits this immediately on connect AND whenever POS connects/disconnects
    _socket!.on('pos_connection_status', (data) {
      if (data is Map) {
        final payload = Map<String, dynamic>.from(data);
        final bid = payload['branchId'] as String?;
        if (bid != null) {
          _branchPosConnected[bid] =
              payload['isPosConnected'] as bool? ?? false;
          _branchHasCashier[bid] =
              payload['hasActiveCashier'] as bool? ?? false;
          _branchHasShift[bid] = payload['hasActiveShift'] as bool? ?? false;
        }
        _isPosConnected = _branchPosConnected.values.any((v) => v);
        _hasActiveCashier = _branchHasCashier.values.any((v) => v);
        _hasActiveShift = _branchHasShift.values.any((v) => v);
        notifyListeners();
      }
    });

    // Listen for combined status changes (includes isPosConnected + acceptingWebOrders)
    _socket!.on('web_orders_status_changed', (data) {
      if (data is Map) {
        final payload = Map<String, dynamic>.from(data);
        final bid = payload['branchId'] as String?;
        if (bid != null) {
          _branchAccepting[bid] =
              payload['acceptingWebOrders'] as bool? ?? false;
          _branchPosConnected[bid] =
              payload['isPosConnected'] as bool? ?? false;
          _branchHasCashier[bid] =
              payload['hasActiveCashier'] as bool? ?? false;
          _branchHasShift[bid] = payload['hasActiveShift'] as bool? ?? false;
        }
        _acceptingWebOrders = _branchAccepting.values.any((v) => v);
        _isPosConnected = _branchPosConnected.values.any((v) => v);
        _hasActiveCashier = _branchHasCashier.values.any((v) => v);
        _hasActiveShift = _branchHasShift.values.any((v) => v);
        notifyListeners();
      }
    });

    // Also listen for branch-specific web-orders toggle
    _socket!.on('branch_web_orders_changed', (data) {
      if (data is Map) {
        final payload = Map<String, dynamic>.from(data);
        final bid = payload['branchId'] as String?;
        if (bid != null) {
          _branchAccepting[bid] =
              payload['acceptingWebOrders'] as bool? ?? false;
        }
        _acceptingWebOrders = _branchAccepting.values.any((v) => v);
        notifyListeners();
      }
    });

    // Apply catalog/visibility changes while the page is open. A short
    // debounce collapses bulk updates into a single HTTP menu refresh.
    _socket!.on('menu:updated', (data) {
      String? eventBranchId;
      if (data is Map) {
        eventBranchId = Map<String, dynamic>.from(data)['branchId'] as String?;
      }
      final knownBranches =
          (_restaurant?.branches ?? []).map((b) => b.id).toSet();
      if (eventBranchId != null &&
          knownBranches.isNotEmpty &&
          !knownBranches.contains(eventBranchId)) {
        return;
      }
      _menuRefreshDebounce?.cancel();
      _menuRefreshDebounce = Timer(const Duration(milliseconds: 350), () async {
        try {
          _menu = await _api.getUnifiedMenu();
          notifyListeners();
          dev.log('Menu refreshed from menu:updated', name: 'RestaurantMenu');
        } catch (e) {
          dev.log('Menu real-time refresh failed: $e', name: 'RestaurantMenu');
        }
      });
    });
  }

  @override
  void dispose() {
    _socket?.dispose();
    _socket = null;
    _statusFallbackTimer?.cancel();
    _periodicRefreshTimer?.cancel();
    _menuRefreshDebounce?.cancel();
    _branchAccepting.clear();
    _branchPosConnected.clear();
    _branchHasCashier.clear();
    _branchHasShift.clear();
    super.dispose();
  }
}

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
  // Default to true: the new single-restaurant backend has no POS-presence
  // concept, so the menu shouldn't be gated on a flag that nobody emits.
  // The acceptingWebOrders toggle is the real gate.
  bool _isPosConnected = true;
  bool _acceptingWebOrders = false;

  io.Socket? _socket;

  RestaurantMenuProvider(this._api);

  RestaurantDetail? get restaurant => _restaurant;
  MenuData? get menu => _menu;
  bool get isLoading => _isLoading;
  String? get error => _error;
  String? get branchId => _branchId;
  bool get isPosConnected => _isPosConnected;
  bool get acceptingWebOrders => _acceptingWebOrders;

  List<DisplayProduct> get products => _menu?.products ?? [];
  List<Map<String, dynamic>> get categories => _menu?.categories ?? [];
  bool get isMultiBranchMode => (_restaurant?.branches.length ?? 0) > 1;
  bool get canOrder => _acceptingWebOrders && _isPosConnected;

  Future<void> loadRestaurantMenu() async {
    if (_restaurant != null && !_isLoading) return;
    _isLoading = true;
    _error = null;
    notifyListeners();
    dev.log('🍔 loadRestaurantMenu: fetching /customer/restaurant + /customer/unified-menu',
        name: 'RestaurantMenu');
    try {
      final results = await Future.wait([
        _api.getRestaurantDetail(),
        _api.getUnifiedMenu(),
      ]);
      _restaurant = results[0] as RestaurantDetail;
      _menu = results[1] as MenuData;
      _branchId = _restaurant?.branches.isNotEmpty == true
          ? _restaurant!.branches.first.id
          : null;
      _acceptingWebOrders = _restaurant?.hasAnyAcceptingBranch ?? false;
      dev.log(
          '✅ loaded: ${_menu?.products.length ?? 0} products, '
          '${_menu?.categories.length ?? 0} categories, '
          '${_restaurant?.branches.length ?? 0} branches '
          '(branchId=$_branchId, acceptingWebOrders=$_acceptingWebOrders)',
          name: 'RestaurantMenu');
      _connectSocket();
      _fetchLiveStatus();
    } catch (e, st) {
      _error = e.toString();
      dev.log('❌ load failed: $e', name: 'RestaurantMenu', error: e, stackTrace: st);
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<void> refresh() async {
    _restaurant = null;
    _menu = null;
    await loadRestaurantMenu();
  }

  Future<void> _fetchLiveStatus() async {
    if (_branchId == null) return;
    try {
      final data = await _api.getWebOrdersStatus(_branchId!);
      _isPosConnected = data['isPosConnected'] as bool? ?? false;
      _acceptingWebOrders = data['acceptingWebOrders'] as bool? ?? false;
      notifyListeners();
    } catch (_) {}
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }

  void reset() {
    _socket?.dispose();
    _socket = null;
    _restaurant = null;
    _menu = null;
    _error = null;
    _branchId = null;
    _isPosConnected = false;
    _acceptingWebOrders = false;
    _isLoading = false;
    notifyListeners();
  }

  // ── Real-time presence tracking ───────────────────────────────────────────

  void _connectSocket() {
    _socket?.dispose();

    _socket = io.io(ApiConstants.socketUrl, <String, dynamic>{
      'transports': ['websocket'],
      'autoConnect': true,
      'reconnection': true,
      'reconnectionAttempts': 10,
      'reconnectionDelay': 2000,
      'query': {
        'type': 'customer',
      },
    });

    // Backend emits this immediately on connect AND whenever POS connects/disconnects
    _socket!.on('pos_connection_status', (data) {
      if (data is Map) {
        final payload = Map<String, dynamic>.from(data);
        _isPosConnected = payload['isPosConnected'] as bool? ?? false;
        notifyListeners();
      }
    });

    // Listen for combined status changes (includes isPosConnected + acceptingWebOrders)
    _socket!.on('web_orders_status_changed', (data) {
      if (data is Map) {
        final payload = Map<String, dynamic>.from(data);
        final bid = payload['branchId'] as String?;
        if (bid != null && _branchId != null && bid != _branchId) return;
        _isPosConnected = payload['isPosConnected'] as bool? ?? _isPosConnected;
        _acceptingWebOrders =
            payload['acceptingWebOrders'] as bool? ?? _acceptingWebOrders;
        notifyListeners();
      }
    });

    // Also listen for branch-specific web-orders toggle
    _socket!.on('branch_web_orders_changed', (data) {
      if (data is Map) {
        final payload = Map<String, dynamic>.from(data);
        final bid = payload['branchId'] as String?;
        if (bid != null && _branchId != null && bid != _branchId) return;
        _acceptingWebOrders =
            payload['acceptingWebOrders'] as bool? ?? _acceptingWebOrders;
        notifyListeners();
      }
    });
  }

  @override
  void dispose() {
    _socket?.dispose();
    _socket = null;
    super.dispose();
  }
}

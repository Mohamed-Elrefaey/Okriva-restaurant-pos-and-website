import 'dart:async';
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
  String? _currentSlug;

  io.Socket? _socket;
  Timer? _refreshTimer;

  RestaurantMenuProvider(this._api);

  RestaurantDetail? get restaurant => _restaurant;
  MenuData? get menu => _menu;
  bool get isLoading => _isLoading;
  String? get error => _error;
  String? get currentSlug => _currentSlug;

  List<DisplayProduct> get products => _menu?.products ?? [];
  List<Map<String, dynamic>> get categories => _menu?.categories ?? [];
  bool get isMultiBranchMode => (_restaurant?.branches.length ?? 0) > 1;
  bool get canOrder => _restaurant?.hasAnyAcceptingBranch ?? false;

  Future<void> loadRestaurantMenu(String slug) async {
    if (_currentSlug == slug && _restaurant != null && !_isLoading) return;
    _currentSlug = slug;
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      final results = await Future.wait([
        _api.getRestaurantDetail(slug),
        _api.getUnifiedMenu(slug),
      ]);
      _restaurant = results[0] as RestaurantDetail;
      _menu = results[1] as MenuData;
      _connectSocket(slug);
      _startRefreshTimer();
    } catch (e) {
      _error = e.toString();
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<void> refresh() async {
    if (_currentSlug == null) return;
    final slug = _currentSlug!;
    _currentSlug = null;
    await loadRestaurantMenu(slug);
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }

  void reset() {
    _refreshTimer?.cancel();
    _socket?.dispose();
    _socket = null;
    _restaurant = null;
    _menu = null;
    _error = null;
    _currentSlug = null;
    _isLoading = false;
    notifyListeners();
  }

  // ── Real-time presence tracking ───────────────────────────────────────────

  void _connectSocket(String slug) {
    _socket?.dispose();

    _socket = io.io(ApiConstants.socketUrl, <String, dynamic>{
      'transports': ['websocket'],
      'autoConnect': true,
      'reconnection': true,
      'reconnectionAttempts': 10,
      'reconnectionDelay': 2000,
      'query': {
        'restaurantSlug': slug,
        'type': 'customer',
      },
    });

    // Backend emits this immediately on connect AND whenever POS connects/disconnects
    _socket!.on('pos_connection_status', (_) {
      // Re-fetch from server — the REST API now factors in isPosConnected
      if (_currentSlug != null && !_isLoading) refresh();
    });

    // Also listen for admin-toggled web-orders changes
    _socket!.on('branch_web_orders_changed', (_) {
      if (_currentSlug != null && !_isLoading) refresh();
    });
  }

  void _startRefreshTimer() {
    _refreshTimer?.cancel();
    // Periodic fallback so stale status doesn't persist if socket misses an event
    _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_currentSlug != null && !_isLoading) refresh();
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _socket?.dispose();
    _socket = null;
    super.dispose();
  }
}

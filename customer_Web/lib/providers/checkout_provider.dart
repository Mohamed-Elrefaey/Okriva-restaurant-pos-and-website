import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/web_order_model.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import '../services/customer_api_service.dart';

enum OrderType { delivery, pickup }

class CheckoutProvider extends ChangeNotifier {
  final CustomerApiService _api;
  final CartProvider _cart;

  OrderType _orderType = OrderType.delivery;

  // Delivery state
  List<AreaInfo> _availableAreas = [];
  AreaInfo? _selectedArea;
  bool _isLoadingAreas = false;

  // Pickup state
  List<BranchSummary> _acceptingBranches = [];
  BranchSummary? _selectedBranch;
  bool _isLoadingBranches = false;

  // Shared state
  bool _isValidating = false;
  bool _isPlacingOrder = false;
  String? _error;
  AvailabilityResult? _lastAvailability;
  WebOrder? _placedOrder;

  CheckoutProvider(this._api, this._cart);

  OrderType get orderType => _orderType;
  bool get isDelivery => _orderType == OrderType.delivery;

  List<AreaInfo> get availableAreas => _availableAreas;
  AreaInfo? get selectedArea => _selectedArea;
  bool get isLoadingAreas => _isLoadingAreas;

  List<BranchSummary> get acceptingBranches => _acceptingBranches;
  BranchSummary? get selectedBranch => _selectedBranch;
  bool get isLoadingBranches => _isLoadingBranches;

  bool get isValidating => _isValidating;
  bool get isPlacingOrder => _isPlacingOrder;
  String? get error => _error;
  AvailabilityResult? get lastAvailability => _lastAvailability;
  WebOrder? get placedOrder => _placedOrder;
  set placedOrder(WebOrder? value) {
    _placedOrder = value;
    notifyListeners();
  }

  void setOrderType(OrderType type) {
    if (_orderType == type) return;
    _orderType = type;
    _lastAvailability = null;
    _error = null;
    // Sync delivery fee with cart
    if (type == OrderType.pickup) {
      _cart.setAreaId(null, deliveryFee: 0);
    } else if (_selectedArea != null) {
      _cart.setAreaId(_selectedArea!.id, deliveryFee: _selectedArea!.deliveryFee);
    } else {
      _cart.setAreaId(null, deliveryFee: 0);
    }
    notifyListeners();
  }

  Future<void> loadAvailableAreas(String restaurantSlug, {bool forceRefresh = false}) async {
    if (_isLoadingAreas) return;
    if (!forceRefresh && _availableAreas.isNotEmpty) {
      debugPrint('CheckoutProvider: using cached areas (${_availableAreas.length})');
      return;
    }
    _isLoadingAreas = true;
    _error = null;
    notifyListeners();
    try {
      _availableAreas = await _api.getAllAreas(restaurantSlug);
      debugPrint('CheckoutProvider: loaded ${_availableAreas.length} areas for $restaurantSlug');
    } catch (e) {
      _error = e.toString();
      debugPrint('CheckoutProvider: load areas error: $e');
    }
    _isLoadingAreas = false;
    notifyListeners();
  }

  Future<void> loadAcceptingBranches(String restaurantSlug, {bool forceRefresh = false}) async {
    if (_isLoadingBranches) return;
    if (!forceRefresh && _acceptingBranches.isNotEmpty) {
      debugPrint('CheckoutProvider: using cached branches (${_acceptingBranches.length})');
      return;
    }
    _isLoadingBranches = true;
    _error = null;
    notifyListeners();
    try {
      _acceptingBranches = await _api.getAcceptingBranches(restaurantSlug);
      debugPrint('CheckoutProvider: loaded ${_acceptingBranches.length} branches for $restaurantSlug');
    } catch (e) {
      _error = e.toString();
      debugPrint('CheckoutProvider: load branches error: $e');
    }
    _isLoadingBranches = false;
    notifyListeners();
  }

  void selectArea(AreaInfo? area) {
    _selectedArea = area;
    _lastAvailability = null;
    if (area != null) {
      _cart.setAreaId(area.id, deliveryFee: area.deliveryFee);
    } else {
      _cart.setAreaId(null, deliveryFee: 0);
    }
    notifyListeners();
  }

  void selectBranch(BranchSummary? branch) {
    _selectedBranch = branch;
    _lastAvailability = null;
    notifyListeners();
  }

  Future<AvailabilityResult?> validateCart() async {
    if (_cart.items.isEmpty) return null;

    _isValidating = true;
    _error = null;
    notifyListeners();

    try {
      final productIds = _cart.items.map((i) => i.productId).toSet().toList();

      if (_orderType == OrderType.delivery) {
        if (_selectedArea == null) {
          _error = 'يرجى اختيار منطقة التوصيل';
          _isValidating = false;
          notifyListeners();
          return null;
        }
        _lastAvailability =
            await _api.checkAvailability(_selectedArea!.id, productIds);
      } else {
        if (_selectedBranch == null) {
          _error = 'يرجى اختيار الفرع';
          _isValidating = false;
          notifyListeners();
          return null;
        }
        _lastAvailability =
            await _api.checkBranchAvailability(_selectedBranch!.id, productIds);
      }
    } catch (e) {
      _error = e.toString();
    }

    _isValidating = false;
    notifyListeners();
    return _lastAvailability;
  }

  Future<WebOrder?> placeOrder({
    required String restaurantSlug,
    required String customerName,
    required String customerPhone,
    String? deliveryAddress,
    String? notes,
  }) async {
    if (_cart.isEmpty) return null;
    if (_orderType == OrderType.delivery && _selectedArea == null) return null;
    if (_orderType == OrderType.pickup && _selectedBranch == null) return null;

    _isPlacingOrder = true;
    _error = null;
    notifyListeners();

    try {
      final items = _cart.items
          .map((i) => {
                'productId': i.productId,
                'productName': i.productName,
                'sizeId': i.sizeId,
                'sizeName': i.sizeName,
                'sizePrice': i.sizePrice,
                'quantity': i.quantity,
                'unitPrice': i.unitPrice,
                'totalPrice': i.totalPrice,
                'notes': i.notes,
                if (i.extras.isNotEmpty)
                  'extras': i.extras.map((e) => <String, dynamic>{...e.toJson(), 'quantity': 1}).toList(),
              })
          .toList();

      final Map<String, dynamic> data = {
        'restaurantSlug': restaurantSlug,
        'customerName': customerName.trim(),
        'customerPhone': customerPhone.trim(),
        'notes': notes?.trim(),
        'items': items,
        'subtotal': _cart.subtotal,
        'total': _cart.total,
      };

      if (_orderType == OrderType.delivery) {
        data['orderType'] = 'DELIVERY';
        data['areaId'] = _selectedArea!.id;
        data['deliveryAddress'] = deliveryAddress?.trim();
        data['deliveryFee'] = _selectedArea!.deliveryFee;
      } else {
        data['orderType'] = 'PICKUP';
        data['restaurantId'] = _selectedBranch!.id;
        data['branchId'] = _selectedBranch!.id;
        data['deliveryFee'] = 0;
      }

      debugPrint('📦 Placing web order: ${data.toString()}');

      _placedOrder = await _api.createWebOrder(data);
      _cart.setWebOrderId(_placedOrder!.id);
    } catch (e) {
      String message = e.toString();
      if (e is DioException && e.response?.data != null) {
        final body = e.response!.data;
        if (body is Map) {
          message = body['error']?.toString() ?? body['message']?.toString() ?? message;
        }
      }
      _error = message;
      debugPrint('❌ Place order error: $message');
    }

    _isPlacingOrder = false;
    notifyListeners();
    return _placedOrder;
  }

  Future<void> pollOrderStatus(String orderId) async {
    final updated = await _api.getWebOrderStatus(orderId);
    if (updated != null && _placedOrder != null) {
      _placedOrder = updated;
      notifyListeners();
    }
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }

  void reset() {
    _orderType = OrderType.delivery;
    _selectedArea = null;
    _availableAreas = [];
    _selectedBranch = null;
    _acceptingBranches = [];
    _lastAvailability = null;
    _placedOrder = null;
    _error = null;
    notifyListeners();
  }
}

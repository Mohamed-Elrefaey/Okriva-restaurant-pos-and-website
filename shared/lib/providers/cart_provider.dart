import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quickserve_shared/models/cart_item_model.dart';
import 'package:quickserve_shared/models/customer_model.dart';
import 'package:quickserve_shared/models/product_model.dart';
import 'package:quickserve_shared/models/product_size_model.dart';

class CartProvider extends ChangeNotifier {
  final List<CartItem> _items = [];
  String _storageKey = 'saved_cart';
  Customer? _customer;
  String? _notes;
  String _orderType = 'TAKEAWAY';
  String _customerPhone = '';
  String _customerName = '';
  String? _areaId;
  CustomerAddress? _selectedAddress;
  double _deliveryFee = 0;
  bool _isPaid = false;
  String? _paymentMethod;
  String? _tableNumber;
  String? _webOrderId;

  List<CartItem> get items => List.unmodifiable(_items);
  Customer? get customer => _customer;
  String? get notes => _notes;
  String get orderType => _orderType;
  String get customerPhone => _customerPhone;
  String get customerName => _customerName;
  String? get areaId => _areaId;
  CustomerAddress? get selectedAddress => _selectedAddress;
  double get deliveryFee => _deliveryFee;
  bool get isPaid => _isPaid;
  String? get paymentMethod => _paymentMethod;
  String? get tableNumber => _tableNumber;
  String? get webOrderId => _webOrderId;

  void setWebOrderId(String id) {
    _webOrderId = id;
    notifyListeners();
  }

  void clearWebOrderId() {
    _webOrderId = null;
    notifyListeners();
  }

  void setStorageKey(String slug) {
    _storageKey = 'saved_cart_$slug';
  }

  bool get isDelivery => _orderType == 'DELIVERY';
  bool get isTakeaway => _orderType == 'TAKEAWAY';
  bool get isDineIn => _orderType == 'DINE_IN';

  double get subtotal =>
      _items.fold(0, (sum, item) => sum + (item.unitPrice * item.quantity));
  double get total => subtotal + _deliveryFee;
  int get itemCount => _items.fold(0, (sum, item) => sum + item.quantity);
  bool get isEmpty => _items.isEmpty;

  Future<void> loadSavedCart() async {
    final prefs = await SharedPreferences.getInstance();
    final cartData = prefs.getString(_storageKey);

    // Always reset to empty state first — ensures cart isolation per restaurant
    _items.clear();
    _customer = null;
    _notes = null;
    _orderType = 'TAKEAWAY';
    _customerPhone = '';
    _customerName = '';
    _areaId = null;
    _selectedAddress = null;
    _deliveryFee = 0;
    _isPaid = false;
    _paymentMethod = null;
    _webOrderId = null;

    if (cartData != null) {
      final data = jsonDecode(cartData) as Map<String, dynamic>;
      for (final itemData in data['items'] as List) {
        _items.add(CartItem.fromJson(itemData));
      }
      if (data['customer'] != null) {
        _customer = Customer.fromJson(data['customer']);
      }
      _notes = data['notes'] as String?;
      _orderType = data['orderType'] as String? ?? 'TAKEAWAY';
      _customerPhone = data['customerPhone'] as String? ?? '';
      _customerName = data['customerName'] as String? ?? '';
      _areaId = data['areaId'] as String?;
      _deliveryFee = (data['deliveryFee'] as num?)?.toDouble() ?? 0;
      _isPaid = data['isPaid'] as bool? ?? false;
      _paymentMethod = data['paymentMethod'] as String?;
      _tableNumber = data['tableNumber'] as String?;
      if (data['selectedAddress'] != null) {
        _selectedAddress = CustomerAddress.fromJson(data['selectedAddress']);
      }
    }
    notifyListeners();
  }

  Timer? _saveCartTimer;

  Future<void> _saveCart() async {
    _saveCartTimer?.cancel();
    _saveCartTimer = Timer(const Duration(milliseconds: 300), () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _storageKey,
          jsonEncode({
            'items': _items.map((i) => i.toJson()).toList(),
            'customer': _customer?.toJson(),
            'notes': _notes,
            'orderType': _orderType,
            'customerPhone': _customerPhone,
            'customerName': _customerName,
            'areaId': _areaId,
            'deliveryFee': _deliveryFee,
            'isPaid': _isPaid,
            'paymentMethod': _paymentMethod,
            'tableNumber': _tableNumber,
            'selectedAddress': _selectedAddress?.toJson(),
          }));
    });
  }

  void setOrderType(String type) {
    _orderType = type;
    // Delivery details belong to delivery and are dropped when the type
    // changes. The customer does not: a phone typed for a pickup order is
    // still the customer's phone, and wiping it here is why pickup orders were
    // filed with no customer at all — the till took the number, the cashier
    // watched it appear, and setOrderType erased it before the order was
    // saved, leaving that customer's history permanently at zero.
    if (type != 'DELIVERY') {
      _areaId = null;
      _selectedAddress = null;
      _deliveryFee = 0;
    }
    if (type != 'DINE_IN') {
      _tableNumber = null;
    }
    _saveCart();
    notifyListeners();
  }

  void setCustomerPhone(String phone) {
    _customerPhone = phone;
    _saveCart();
    notifyListeners();
  }

  void setCustomerName(String name) {
    _customerName = name;
    _saveCart();
    notifyListeners();
  }

  void setAreaId(String? areaId, {double deliveryFee = 0}) {
    _areaId = areaId;
    _deliveryFee = deliveryFee;
    _saveCart();
    notifyListeners();
  }

  void setSelectedAddress(CustomerAddress? address) {
    _selectedAddress = address;
    if (address != null) {
      _areaId = address.areaId;
    }
    _saveCart();
    notifyListeners();
  }

  void setTableNumber(String? tableNumber) {
    _tableNumber = tableNumber;
    _saveCart();
    notifyListeners();
  }

  void setDeliveryFee(double fee) {
    _deliveryFee = fee;
    _saveCart();
    notifyListeners();
  }

  void setCustomer(Customer? customer) {
    _customer = customer;
    if (customer != null) {
      _customerName = customer.name ?? '';
      _customerPhone = customer.phone;
    }
    _saveCart();
    notifyListeners();
  }

  void setPaid(bool paid, {String? paymentMethod}) {
    _isPaid = paid;
    if (paid) _paymentMethod = paymentMethod;
    _saveCart();
    notifyListeners();
  }

  void addItemDirect({
    required String productId,
    required String productName,
    ProductSize? size,
    List<ExtraSelection>? extras,
    int quantity = 1,
    String? notes,
    double? weightGrams,
    String? branchId,
  }) {
    final selectedSize = size;
    final newExtraIds = (extras ?? []).map((e) => e.extraId).toSet();

    bool extrasMatch(List<ExtraSelection> itemExtras, Set<String> newIds) {
      final itemIds = itemExtras.map((e) => e.extraId).toSet();
      return itemIds.length == newIds.length && itemIds.containsAll(newIds);
    }

    final existingIndex = _items.indexWhere((item) =>
        item.productId == productId &&
        item.sizeId == selectedSize?.id &&
        item.weightGrams ==
            (weightGrams != null && weightGrams > 0 ? weightGrams : null) &&
        extrasMatch(item.extras, newExtraIds));

    if (existingIndex != -1 && (weightGrams == null || weightGrams <= 0)) {
      final existing = _items[existingIndex];
      final newQty = existing.quantity + quantity;
      _items[existingIndex] = CartItem(
        localId: existing.localId,
        productId: existing.productId,
        productName: existing.productName,
        productNameAr: existing.productNameAr,
        sizeId: existing.sizeId,
        sizeName: existing.sizeName,
        sizeNameAr: existing.sizeNameAr,
        sizePrice: existing.sizePrice,
        quantity: newQty,
        unitPrice: existing.unitPrice,
        totalPrice: existing.unitPrice * newQty,
        notes: existing.notes,
        extras: existing.extras,
        weightGrams: existing.weightGrams,
        branchId: existing.branchId,
      );
      _saveCart();
      notifyListeners();
      return;
    }

    final localId = DateTime.now().millisecondsSinceEpoch.toString();
    final unitPrice = selectedSize?.price ?? 0;
    final totalPrice = unitPrice * quantity;

    _items.add(CartItem(
      localId: localId,
      productId: productId,
      productName: productName,
      sizeId: selectedSize?.id,
      sizeName: selectedSize?.name,
      sizeNameAr: selectedSize?.nameAr,
      sizePrice: selectedSize?.price ?? 0,
      quantity: quantity,
      unitPrice: unitPrice,
      totalPrice: totalPrice,
      notes: notes,
      extras: extras ?? [],
      weightGrams: weightGrams,
      branchId: branchId,
    ));
    _saveCart();
    notifyListeners();
  }

  void addItem({
    required Product product,
    ProductSize? size,
    List<ExtraSelection>? extras,
    int quantity = 1,
    String? notes,
    double? weightGrams,
  }) {
    final selectedSize = size ?? product.defaultSize;
    final isWeight = product.type == ProductType.weight;
    final newExtraIds = (extras ?? []).map((e) => e.extraId).toSet();

    bool extrasMatch(List<ExtraSelection> itemExtras, Set<String> newIds) {
      final itemIds = itemExtras.map((e) => e.extraId).toSet();
      return itemIds.length == newIds.length && itemIds.containsAll(newIds);
    }

    // Find existing item with same productId, sizeId, extras, and weight
    final existingIndex = _items.indexWhere((item) =>
        item.productId == product.id &&
        item.sizeId == selectedSize?.id &&
        item.weightGrams == (isWeight ? weightGrams : null) &&
        extrasMatch(item.extras, newExtraIds));

    if (existingIndex != -1 && !isWeight) {
      // Increment quantity of existing item
      final existing = _items[existingIndex];
      final newQty = existing.quantity + quantity;
      _items[existingIndex] = CartItem(
        localId: existing.localId,
        productId: existing.productId,
        productName: existing.productName,
        productNameAr: existing.productNameAr,
        sizeId: existing.sizeId,
        sizeName: existing.sizeName,
        sizeNameAr: existing.sizeNameAr,
        sizePrice: existing.sizePrice,
        quantity: newQty,
        unitPrice: existing.unitPrice,
        totalPrice: existing.unitPrice * newQty,
        notes: existing.notes,
        extras: existing.extras,
        weightGrams: existing.weightGrams,
      );
      _saveCart();
      notifyListeners();
      return;
    }

    final localId = DateTime.now().millisecondsSinceEpoch.toString();

    double unitPrice;
    double totalPrice;
    int itemQuantity;

    if (isWeight && weightGrams != null && weightGrams > 0) {
      final pricePerKg = selectedSize?.price ?? product.displayPrice;
      unitPrice = (weightGrams / 1000) * pricePerKg;
      totalPrice = unitPrice;
      itemQuantity = 1;
    } else {
      unitPrice = _calculatePrice(product, selectedSize, extras);
      totalPrice = unitPrice * quantity;
      itemQuantity = quantity;
    }

    _items.add(CartItem(
      localId: localId,
      productId: product.id,
      productName: product.nameAr,
      sizeId: selectedSize?.id,
      sizeName: selectedSize?.name,
      sizeNameAr: selectedSize?.nameAr,
      sizePrice: selectedSize?.price ?? product.displayPrice,
      quantity: itemQuantity,
      unitPrice: unitPrice,
      totalPrice: totalPrice,
      notes: notes,
      extras: extras ?? [],
      weightGrams: isWeight ? weightGrams : null,
    ));
    _saveCart();
    notifyListeners();
  }

  double _calculatePrice(
      Product product, ProductSize? size, List<ExtraSelection>? extras) {
    double price = size?.price ?? product.displayPrice;
    if (extras != null) {
      // totalPrice, not unitPrice: it already accounts for how many of the
      // extra were asked for, and summing the unit price charged for one.
      price += extras.fold(0, (sum, e) => sum + e.totalPrice);
    }
    return price;
  }

  void updateQuantity(int index, int quantity) {
    if (quantity <= 0) {
      removeItem(index);
      return;
    }
    final item = _items[index];
    _items[index] = CartItem(
      localId: item.localId,
      productId: item.productId,
      productName: item.productName,
      productNameAr: item.productNameAr,
      sizeId: item.sizeId,
      sizeName: item.sizeName,
      sizeNameAr: item.sizeNameAr,
      sizePrice: item.sizePrice,
      quantity: quantity,
      unitPrice: item.unitPrice,
      totalPrice: item.unitPrice * quantity,
      notes: item.notes,
      extras: item.extras,
    );
    _saveCart();
    notifyListeners();
  }

  void replaceItem(int index, CartItem updatedItem) {
    if (index >= 0 && index < _items.length) {
      _items[index] = updatedItem;
      _saveCart();
      notifyListeners();
    }
  }

  void updateItemNotes(int index, String notes) {
    if (index >= 0 && index < _items.length) {
      _items[index].notes = notes.trim().isEmpty ? null : notes.trim();
      _saveCart();
      notifyListeners();
    }
  }

  void removeItem(int index) {
    _items.removeAt(index);
    _saveCart();
    notifyListeners();
  }

  void removeItemsByProductId(Set<String> productIds) {
    _items.removeWhere((item) => productIds.contains(item.productId));
    _saveCart();
    notifyListeners();
  }

  void setNotes(String? notes) {
    _notes = notes;
    _saveCart();
    notifyListeners();
  }

  void clearCart() {
    _items.clear();
    _customer = null;
    _notes = null;
    _orderType = 'TAKEAWAY';
    _customerPhone = '';
    _customerName = '';
    _areaId = null;
    _selectedAddress = null;
    _deliveryFee = 0;
    _isPaid = false;
    _paymentMethod = null;
    _tableNumber = null;
    _webOrderId = null;
    _saveCart();
    notifyListeners();
  }

  Map<String, dynamic> toOrderData(String userId, {String? restaurantId}) {
    final isTakeaway = _orderType == 'TAKEAWAY';
    return {
      'createdById': userId,
      if (restaurantId != null) 'restaurantId': restaurantId,
      'customerPhone': _customerPhone,
      'customerName': _customerName.isNotEmpty ? _customerName : null,
      'type': isTakeaway
          ? 'PICKUP'
          : _orderType == 'DINE_IN'
              ? 'DINE_IN'
              : 'DELIVERY',
      'tableNumber': _tableNumber,
      'areaId': _areaId,
      'deliveryAddress': _selectedAddress?.address,
      'deliveryFee': _deliveryFee,
      'isPaid': isTakeaway,
      'subtotal': subtotal,
      'total': total,
      'notes': _notes,
      'source': _webOrderId != null ? 'WEB' : 'POS',
      if (_webOrderId != null) 'sourceWebOrderId': _webOrderId,
      'items': _items.map((i) {
        return {
          'productId': i.productId,
          'productName': i.productName,
          'sizeId': i.sizeId,
          'sizeName': i.sizeName,
          'sizePrice': i.sizePrice,
          'quantity': i.quantity,
          'unitPrice': i.unitPrice,
          'totalPrice': i.totalPrice,
          'notes': i.notes,
          if (i.weightGrams != null) 'weightGrams': i.weightGrams,
          if (i.extras.isNotEmpty)
            'extras': i.extras.map((e) => e.toJson()).toList(),
        };
      }).toList(),
    };
  }
}

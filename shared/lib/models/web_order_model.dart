import 'dart:convert';
import '../utils/log.dart';

class WebOrderItem {
  final String productId;
  final String productName;
  final String? sizeId;
  final String? sizeName;
  final double sizePrice;
  final int quantity;
  final double unitPrice;
  final double totalPrice;
  final String? notes;
  final List<WebOrderItemExtra> extras;

  WebOrderItem({
    required this.productId,
    required this.productName,
    this.sizeId,
    this.sizeName,
    this.sizePrice = 0,
    this.quantity = 1,
    required this.unitPrice,
    required this.totalPrice,
    this.notes,
    this.extras = const [],
  });

  factory WebOrderItem.fromJson(Map<String, dynamic> json) {
    return WebOrderItem(
      productId: json['productId'] ?? '',
      productName: json['productName'] ?? '',
      sizeId: json['sizeId'],
      sizeName: json['sizeName'],
      sizePrice: (json['sizePrice'] ?? 0).toDouble(),
      quantity: json['quantity'] ?? 1,
      unitPrice: (json['unitPrice'] ?? 0).toDouble(),
      totalPrice: (json['totalPrice'] ?? 0).toDouble(),
      notes: json['notes'],
      extras: json['extras'] is List
          ? (json['extras'] as List)
              .map((e) => WebOrderItemExtra.fromJson(e))
              .toList()
          : [],
    );
  }

  Map<String, dynamic> toJson() => {
        'productId': productId,
        'productName': productName,
        'sizeId': sizeId,
        'sizeName': sizeName,
        'sizePrice': sizePrice,
        'quantity': quantity,
        'unitPrice': unitPrice,
        'totalPrice': totalPrice,
        if (notes != null) 'notes': notes,
        'extras': extras.map((e) => e.toJson()).toList(),
      };
}

class WebOrderItemExtra {
  final String extraId;
  final String extraName;
  final int quantity;
  final double unitPrice;
  final double totalPrice;

  WebOrderItemExtra({
    required this.extraId,
    required this.extraName,
    this.quantity = 1,
    required this.unitPrice,
    required this.totalPrice,
  });

  factory WebOrderItemExtra.fromJson(Map<String, dynamic> json) {
    return WebOrderItemExtra(
      extraId: json['extraId'] ?? '',
      extraName: json['extraName'] ?? '',
      quantity: json['quantity'] ?? 1,
      unitPrice: (json['unitPrice'] ?? 0).toDouble(),
      totalPrice: (json['totalPrice'] ?? 0).toDouble(),
    );
  }

  Map<String, dynamic> toJson() => {
        'extraId': extraId,
        'extraName': extraName,
        'quantity': quantity,
        'unitPrice': unitPrice,
        'totalPrice': totalPrice,
      };
}

class WebOrder {
  final String id;
  final String restaurantId;
  final String orderNumber;
  final String status;
  final List<WebOrderItem> items;
  final String customerName;
  final String customerPhone;
  final String orderType;
  final String? areaId;
  final String? deliveryAddress;
  final double deliveryFee;
  final double subtotal;
  final double total;
  final String? notes;
  final String? rejectionReason;
  final String? paymentMethod;
  final bool isPaid;
  final String? orderId;
  final DateTime createdAt;
  final DateTime updatedAt;

  WebOrder({
    required this.id,
    required this.restaurantId,
    this.orderNumber = '',
    this.status = 'PENDING',
    this.items = const [],
    required this.customerName,
    required this.customerPhone,
    this.orderType = 'DELIVERY',
    this.areaId,
    this.deliveryAddress,
    this.deliveryFee = 0,
    this.subtotal = 0,
    this.total = 0,
    this.notes,
    this.rejectionReason,
    this.paymentMethod,
    this.isPaid = false,
    this.orderId,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get isPending => status == 'PENDING';
  bool get isAccepted => status == 'ACCEPTED';
  bool get isRejected => status == 'REJECTED';
  bool get isCompleted => status == 'COMPLETED';

  String get statusLabel {
    switch (status) {
      case 'PENDING':
        return 'في انتظار القبول';
      case 'ACCEPTED':
        return 'تم القبول';
      case 'REJECTED':
        return 'تم الرفض';
      case 'COMPLETED':
        return 'مكتمل';
      default:
        return status;
    }
  }

  /// Extract customer name from either flat or nested format.
  static String _extractCustomerName(Map<String, dynamic> json) {
    if (json.containsKey('customerName') &&
        json['customerName'].toString().isNotEmpty) {
      return json['customerName'] as String;
    }
    final customer = json['customer'];
    if (customer is Map &&
        customer['name'] != null &&
        customer['name'].toString().isNotEmpty) {
      return customer['name'] as String;
    }
    return '';
  }

  /// Extract customer phone from either flat or nested format.
  static String _extractCustomerPhone(Map<String, dynamic> json) {
    if (json.containsKey('customerPhone') &&
        json['customerPhone'].toString().isNotEmpty) {
      return json['customerPhone'] as String;
    }
    final customer = json['customer'];
    if (customer is Map &&
        customer['phone'] != null &&
        customer['phone'].toString().isNotEmpty) {
      return customer['phone'] as String;
    }
    return '';
  }

  /// Extract delivery address from either flat or nested customer format.
  static String? _extractDeliveryAddress(Map<String, dynamic> json) {
    if (json.containsKey('deliveryAddress')) {
      return json['deliveryAddress'] as String?;
    }
    final customer = json['customer'];
    if (customer is Map) return customer['address'] as String?;
    return null;
  }

  /// Extract areaId from either flat or nested customer format.
  static String? _extractAreaId(Map<String, dynamic> json) {
    if (json.containsKey('areaId')) return json['areaId'] as String?;
    final customer = json['customer'];
    if (customer is Map) return customer['areaId'] as String?;
    return null;
  }

  factory WebOrder.fromJson(Map<String, dynamic> json) {
    // Handle wrapped accept response: { webOrder: {...}, order: { id: '...' } }
    if (json.containsKey('webOrder') && json.containsKey('order')) {
      final inner = WebOrder.fromJson(json['webOrder'] as Map<String, dynamic>);
      return WebOrder(
        id: inner.id,
        restaurantId: inner.restaurantId,
        orderNumber: inner.orderNumber,
        status: inner.status,
        items: inner.items,
        customerName: inner.customerName,
        customerPhone: inner.customerPhone,
        orderType: inner.orderType,
        areaId: inner.areaId,
        deliveryAddress: inner.deliveryAddress,
        deliveryFee: inner.deliveryFee,
        subtotal: inner.subtotal,
        total: inner.total,
        notes: inner.notes,
        rejectionReason: inner.rejectionReason,
        paymentMethod: inner.paymentMethod,
        isPaid: inner.isPaid,
        orderId: json['order']?['id'] as String?,
        createdAt: inner.createdAt,
        updatedAt: inner.updatedAt,
      );
    }
    List<WebOrderItem> parsedItems = [];
    if (json['items'] is List) {
      parsedItems =
          (json['items'] as List).map((i) => WebOrderItem.fromJson(i)).toList();
    } else if (json['items'] is String &&
        (json['items'] as String).isNotEmpty) {
      try {
        final decoded = jsonDecode(json['items'] as String);
        if (decoded is List) {
          parsedItems = decoded
              .map((i) => WebOrderItem.fromJson(i as Map<String, dynamic>))
              .toList();
        }
      } catch (e) {
        Log.w('WebOrderModel', '_extractCustomerPhone failed', e);
      }
    }
    return WebOrder(
      id: json['id'] ?? '',
      restaurantId: json['restaurantId'] ?? '',
      orderNumber: json['orderNumber'] ?? '',
      status: json['status'] ?? 'PENDING',
      items: parsedItems,
      customerName: _extractCustomerName(json),
      customerPhone: _extractCustomerPhone(json),
      orderType: json['orderType'] ?? 'DELIVERY',
      areaId: _extractAreaId(json),
      deliveryAddress: _extractDeliveryAddress(json),
      deliveryFee: (json['deliveryFee'] ?? 0).toDouble(),
      subtotal: (json['subtotal'] ?? 0).toDouble(),
      total: (json['total'] ?? 0).toDouble(),
      notes: json['notes'],
      rejectionReason: json['rejectionReason'],
      paymentMethod: json['paymentMethod'],
      isPaid: json['isPaid'] ?? false,
      createdAt: json['createdAt'] != null
          ? DateTime.parse(json['createdAt'])
          : DateTime.now(),
      updatedAt: json['updatedAt'] != null
          ? DateTime.parse(json['updatedAt'])
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'restaurantId': restaurantId,
        'orderNumber': orderNumber,
        'status': status,
        'items': items.map((i) => i.toJson()).toList(),
        'customerName': customerName,
        'customerPhone': customerPhone,
        'orderType': orderType,
        'areaId': areaId,
        'deliveryAddress': deliveryAddress,
        'deliveryFee': deliveryFee,
        'subtotal': subtotal,
        'total': total,
        'notes': notes,
        'rejectionReason': rejectionReason,
        'paymentMethod': paymentMethod,
        'isPaid': isPaid,
        'orderId': orderId,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };
}

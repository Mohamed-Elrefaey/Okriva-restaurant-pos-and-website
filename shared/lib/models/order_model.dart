class OrderItemExtra {
  final String id;
  final String? orderItemId;
  final String extraId;
  final String extraName;
  final int quantity;
  final double unitPrice;
  final double totalPrice;

  OrderItemExtra({
    required this.id,
    this.orderItemId,
    required this.extraId,
    required this.extraName,
    this.quantity = 1,
    required this.unitPrice,
    required this.totalPrice,
  });

  factory OrderItemExtra.fromJson(Map<String, dynamic> json) {
    return OrderItemExtra(
      id: json['id'] ?? '',
      orderItemId: json['orderItemId'] ?? json['order_item_id'],
      extraId: json['extraId'] ?? json['extra_id'] ?? '',
      extraName: json['extraName'] ?? json['extra_name'] ?? '',
      quantity: (json['quantity'] as num?)?.toInt() ?? 1,
      unitPrice: (json['unitPrice'] ?? json['unit_price'] ?? 0).toDouble(),
      totalPrice: (json['totalPrice'] ?? json['total_price'] ?? 0).toDouble(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'orderItemId': orderItemId,
        'extraId': extraId,
        'extraName': extraName,
        'quantity': quantity,
        'unitPrice': unitPrice,
        'totalPrice': totalPrice,
      };
}

class OrderItem {
  final String id;
  final String? orderId;
  final String productId;
  final String productName;
  final String? sizeId;
  final String? sizeName;
  final double sizePrice;
  final int quantity;
  final double unitPrice;
  final double totalPrice;
  final String? notes;
  final double? weightGrams;
  final List<OrderItemExtra> extras;

  OrderItem({
    required this.id,
    this.orderId,
    required this.productId,
    required this.productName,
    this.sizeId,
    this.sizeName,
    this.sizePrice = 0,
    this.quantity = 1,
    required this.unitPrice,
    required this.totalPrice,
    this.notes,
    this.weightGrams,
    this.extras = const [],
  });

  factory OrderItem.fromJson(Map<String, dynamic> json) {
    return OrderItem(
      id: json['id'] ?? '',
      orderId: json['orderId'] ?? json['order_id'],
      productId: json['productId'] ?? json['product_id'] ?? '',
      productName: json['productName'] ?? json['product_name'] ?? '',
      sizeId: json['sizeId'] ?? json['size_id'],
      sizeName: json['sizeName'] ?? json['size_name'],
      sizePrice: (json['sizePrice'] ?? json['size_price'] ?? 0).toDouble(),
      quantity: (json['quantity'] as num?)?.toInt() ?? 1,
      unitPrice: (json['unitPrice'] ?? json['unit_price'] ?? 0).toDouble(),
      totalPrice: (json['totalPrice'] ?? json['total_price'] ?? 0).toDouble(),
      notes: json['notes'],
      weightGrams:
          ((json['weightGrams'] ?? json['weight_grams']) as num?)?.toDouble(),
      extras: (json['extras'] as List?)
              ?.map((e) => OrderItemExtra.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'orderId': orderId,
        'productId': productId,
        'productName': productName,
        'sizeId': sizeId,
        'sizeName': sizeName,
        'sizePrice': sizePrice,
        'quantity': quantity,
        'unitPrice': unitPrice,
        'totalPrice': totalPrice,
        'notes': notes,
        if (weightGrams != null) 'weightGrams': weightGrams,
        'extras': extras.map((e) => e.toJson()).toList(),
      };
}

class Order {
  final String id;
  final String? branchId;
  final String orderNumber;
  final int serialNumber;
  final String simpleOrderNumber;
  final String? cashierName;
  final String? offlineId;
  final String type;
  final String status;
  final String customerId;
  final String customerPhone;
  final String? customerName;
  final String? areaId;
  final String? areaName;
  final String? deliveryAddress;
  final double deliveryFee;
  final double tax;
  final String? paymentMethod;
  final bool isPaid;
  final DateTime? paidAt;
  final double subtotal;
  final double total;
  final double discount;
  final String? notes;
  final String? tableNumber;
  final String source;
  final bool isPrinted;
  final String? createdById;
  final String? createdByName;
  final String? acceptedByName;
  final String? rejectedById;
  final String? rejectedByName;
  final String? paidById;
  final String? paidByName;
  final String? handedToDriverById;
  final String? handedToDriverByName;
  final String? shiftId;
  final DateTime? handedToDriverAt;
  final String? rejectionReason;
  final DateTime? rejectedAt;
  final DateTime? acceptedAt;
  final List<OrderItem> items;
  final Map<String, dynamic>? driverDelivery;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? completedAt;

  /// The canonical number shown across screens, search and receipts.
  String get displayOrderNumber {
    final localNumber = simpleOrderNumber.trim();
    if (localNumber.isNotEmpty) return localNumber;
    return orderNumber.trim();
  }

  bool get isCancelledOrRejected {
    final normalizedStatus = status.trim().toUpperCase();
    return normalizedStatus == 'CANCELLED' || normalizedStatus == 'REJECTED';
  }

  bool get contributesToRevenue => !isCancelledOrRejected;

  Order({
    required this.id,
    this.branchId,
    required this.orderNumber,
    this.serialNumber = 0,
    this.simpleOrderNumber = '',
    this.cashierName,
    this.offlineId,
    required this.type,
    this.status = 'NEW',
    required this.customerId,
    required this.customerPhone,
    this.customerName,
    this.areaId,
    this.areaName,
    this.deliveryAddress,
    this.deliveryFee = 0,
    this.tax = 0,
    this.paymentMethod,
    this.isPaid = false,
    this.paidAt,
    required this.subtotal,
    required this.total,
    this.discount = 0,
    this.notes,
    this.tableNumber,
    this.source = 'POS',
    this.isPrinted = false,
    this.createdById,
    this.createdByName,
    this.acceptedByName,
    this.rejectedById,
    this.rejectedByName,
    this.paidById,
    this.paidByName,
    this.handedToDriverById,
    this.handedToDriverByName,
    this.handedToDriverAt,
    this.rejectionReason,
    this.rejectedAt,
    this.acceptedAt,
    this.items = const [],
    this.driverDelivery,
    this.shiftId,
    required this.createdAt,
    required this.updatedAt,
    this.completedAt,
  });

  static DateTime? _dt(dynamic value) {
    if (value == null) return null;
    try {
      return DateTime.parse(value.toString());
    } catch (_) {
      return null;
    }
  }

  static bool _bool(dynamic value) => value == true || value == 1;

  static int _int(dynamic value, [int fallback = 0]) {
    if (value == null) return fallback;
    if (value is int) return value;
    return int.tryParse(value.toString()) ?? fallback;
  }

  static double calculateTotal(List<OrderItem> itemList) {
    return itemList.fold(0.0, (sum, item) => sum + item.totalPrice);
  }

  factory Order.fromJson(Map<String, dynamic> json) {
    final items = (json['items'] as List?)
            ?.map((i) => OrderItem.fromJson(i as Map<String, dynamic>))
            .toList() ??
        [];
    final storedSubtotal = (json['subtotal'] ?? 0).toDouble();
    final storedTotal = (json['total'] ?? 0).toDouble();
    final deliveryFee =
        (json['deliveryFee'] ?? json['delivery_fee'] ?? 0).toDouble();
    final itemsTotal = items.fold(0.0, (sum, item) => sum + item.totalPrice);
    final fallbackSubtotal =
        (storedSubtotal == 0 && itemsTotal > 0) ? itemsTotal : storedSubtotal;
    final fallbackTotal = (storedTotal == 0 && itemsTotal > 0)
        ? itemsTotal + deliveryFee
        : storedTotal;

    return Order(
      id: json['id']?.toString() ?? '',
      branchId: (json['branchId'] ?? json['branch_id'] ?? json['restaurant_id'])
          ?.toString(),
      orderNumber:
          (json['orderNumber'] ?? json['order_number'])?.toString() ?? '',
      serialNumber: _int(json['serialNumber'] ?? json['serial_number']),
      simpleOrderNumber:
          (json['simpleOrderNumber'] ?? json['simple_order_number'])
                  ?.toString() ??
              '',
      cashierName: (json['cashierName'] ?? json['cashier_name'])?.toString(),
      offlineId: json['offlineId']?.toString(),
      type: json['type']?.toString() ?? '',
      status: json['status']?.toString() ?? 'NEW',
      customerId: (json['customerId'] ?? json['customer_id'])?.toString() ?? '',
      customerPhone:
          (json['customerPhone'] ?? json['customer_phone'])?.toString() ?? '',
      customerName: (json['customerName'] ?? json['customer_name'])?.toString(),
      areaId: (json['areaId'] ?? json['area_id'])?.toString(),
      areaName: json['area'] is Map ? json['area']['name']?.toString() : null,
      deliveryAddress:
          (json['deliveryAddress'] ?? json['delivery_address'])?.toString(),
      deliveryFee: deliveryFee,
      tax: (json['tax'] ?? 0).toDouble(),
      paymentMethod: json['paymentMethod']?.toString(),
      isPaid: _bool(json['isPaid'] ?? json['is_paid']),
      paidAt: _dt(json['paidAt'] ?? json['paid_at']),
      subtotal: fallbackSubtotal,
      total: fallbackTotal,
      discount: (json['discount'] ?? 0).toDouble(),
      notes: json['notes']?.toString(),
      tableNumber: (json['tableNumber'] ?? json['table_number'])?.toString(),
      source: json['source']?.toString() ?? 'POS',
      isPrinted: _bool(json['isPrinted'] ?? json['is_printed']),
      createdById: (json['createdById'] ?? json['created_by_id'])?.toString(),
      createdByName: (json['createdBy'] is Map
              ? json['createdBy']['name']?.toString()
              : null) ??
          json['cashierName']?.toString(),
      acceptedByName: json['acceptedByName']?.toString() ??
          (json['acceptedBy'] is Map
              ? json['acceptedBy']['name']?.toString()
              : null),
      rejectedById:
          (json['rejectedById'] ?? json['rejected_by_id'])?.toString(),
      rejectedByName:
          (json['rejectedByName'] ?? json['rejected_by_name'])?.toString() ??
              (json['rejectedBy'] is Map
                  ? json['rejectedBy']['name']?.toString()
                  : null),
      paidById: json['paidById']?.toString(),
      paidByName: json['paidByName']?.toString() ??
          (json['paidBy'] is Map ? json['paidBy']['name']?.toString() : null),
      handedToDriverById: json['handedToDriverById']?.toString(),
      handedToDriverByName: json['handedToDriverByName']?.toString() ??
          (json['handedToDriverBy'] is Map
              ? json['handedToDriverBy']['name']?.toString()
              : null),
      handedToDriverAt: _dt(json['handedToDriverAt']),
      rejectionReason:
          (json['rejectionReason'] ?? json['rejection_reason'])?.toString(),
      rejectedAt: _dt(json['rejectedAt'] ?? json['rejected_at']),
      acceptedAt: _dt(json['acceptedAt']),
      items: items,
      driverDelivery: json['driverDelivery'] is Map
          ? Map<String, dynamic>.from(json['driverDelivery'] as Map)
          : null,
      shiftId: (json['shiftId'] ?? json['shift_id'])?.toString(),
      createdAt: _dt(json['createdAt'] ?? json['created_at']) ?? DateTime.now(),
      updatedAt: _dt(json['updatedAt'] ?? json['updated_at']) ?? DateTime.now(),
      completedAt: _dt(json['completedAt'] ?? json['completed_at']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'branchId': branchId,
        'orderNumber': orderNumber,
        'serialNumber': serialNumber,
        'simpleOrderNumber': simpleOrderNumber,
        'cashierName': cashierName,
        'offlineId': offlineId,
        'type': type,
        'status': status,
        'customerId': customerId,
        'customerPhone': customerPhone,
        'customerName': customerName,
        'areaId': areaId,
        'areaName': areaName,
        'deliveryAddress': deliveryAddress,
        'deliveryFee': deliveryFee,
        'tax': tax,
        'paymentMethod': paymentMethod,
        'isPaid': isPaid,
        'paidAt': paidAt?.toIso8601String(),
        'subtotal': subtotal,
        'total': total,
        'discount': discount,
        'notes': notes,
        'tableNumber': tableNumber,
        'source': source,
        'isPrinted': isPrinted,
        'createdById': createdById,
        'createdByName': createdByName,
        'acceptedByName': acceptedByName,
        'rejectedById': rejectedById,
        'rejectedByName': rejectedByName,
        'paidById': paidById,
        'paidByName': paidByName,
        'handedToDriverById': handedToDriverById,
        'handedToDriverByName': handedToDriverByName,
        'handedToDriverAt': handedToDriverAt?.toIso8601String(),
        'rejectionReason': rejectionReason,
        'rejectedAt': rejectedAt?.toIso8601String(),
        'acceptedAt': acceptedAt?.toIso8601String(),
        'items': items.map((i) => i.toJson()).toList(),
        'driverDelivery': driverDelivery,
        'shiftId': shiftId,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'completedAt': completedAt?.toIso8601String(),
      };

  String get typeLabel {
    switch (type) {
      case 'DELIVERY':
        return 'توصيل';
      case 'DINE_IN':
        return 'صالة';
      case 'PICKUP_PAID':
        return 'استلام مدفوع';
      case 'PICKUP_UNPAID':
        return 'استلام غير مدفوع';
      default:
        return type;
    }
  }

  String get statusLabel {
    switch (status) {
      case 'NEW':
        return 'جديد';
      case 'ACCEPTED':
        return 'تم القبول';
      case 'PREPARING':
        return 'قيد التحضير';
      case 'READY':
        return 'جاهز';
      case 'DINE_IN_PENDING':
        return 'بالصالة';
      case 'DINE_IN_READY_FOR_PAYMENT':
        return 'منتظر الدفع';
      case 'DELIVERY_PENDING':
        return 'منتظر سواق';
      case 'DELIVERY_WITH_DRIVER':
        return 'مع السواق';
      case 'DELIVERY_AWAITING_CASH':
        return 'في انتظار التحصيل';
      case 'PICKUP_PENDING_UNPAID':
        return 'منتظر الاستلام';
      case 'PICKUP_READY_FOR_PAYMENT':
        return 'منتظر الدفع';
      case 'COMPLETED':
        return 'مكتمل';
      case 'CANCELLED':
        return 'ملغي';
      case 'REJECTED':
        return 'مرفوض';
      default:
        return status;
    }
  }
}

class OrderActionLog {
  final String id;
  final String orderId;
  final String action;
  final String? cashierId;
  final String? cashierName;
  final DateTime timestamp;

  OrderActionLog({
    required this.id,
    required this.orderId,
    required this.action,
    this.cashierId,
    this.cashierName,
    required this.timestamp,
  });

  factory OrderActionLog.fromJson(Map<String, dynamic> json) {
    return OrderActionLog(
      id: json['id'] ?? '',
      orderId: json['orderId'] ?? '',
      action: json['action'] ?? '',
      cashierId: json['cashierId'],
      cashierName: json['cashierName'],
      timestamp: json['timestamp'] != null
          ? DateTime.parse(json['timestamp'])
          : DateTime.now(),
    );
  }

  String get actionLabel {
    switch (action) {
      case 'created':
        return 'تم الإنشاء';
      case 'accepted':
        return 'تم القبول';
      case 'rejected':
        return 'تم الرفض';
      case 'paid':
        return 'تم الدفع';
      case 'handed_to_driver':
        return 'تم التسليم للسواق';
      case 'completed':
        return 'مكتمل';
      default:
        return action;
    }
  }
}

class OfflineOrder {
  final String localId;
  final String orderData;
  final DateTime createdAt;
  bool synced;
  String? serverId;
  String? error;

  OfflineOrder({
    required this.localId,
    required this.orderData,
    required this.createdAt,
    this.synced = false,
    this.serverId,
    this.error,
  });

  Map<String, dynamic> toJson() => {
        'localId': localId,
        'orderData': orderData,
        'createdAt': createdAt.toIso8601String(),
        'synced': synced,
        'serverId': serverId,
        'error': error,
      };

  factory OfflineOrder.fromJson(Map<String, dynamic> json) {
    return OfflineOrder(
      localId: json['localId'] ?? '',
      orderData: json['orderData'] ?? '',
      createdAt: json['createdAt'] != null
          ? DateTime.parse(json['createdAt'])
          : DateTime.now(),
      synced: json['synced'] ?? false,
      serverId: json['serverId'],
      error: json['error'],
    );
  }
}

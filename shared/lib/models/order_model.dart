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
      orderItemId: json['orderItemId'],
      extraId: json['extraId'] ?? '',
      extraName: json['extraName'] ?? '',
      quantity: json['quantity'] ?? 1,
      unitPrice: (json['unitPrice'] ?? 0).toDouble(),
      totalPrice: (json['totalPrice'] ?? 0).toDouble(),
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
    this.extras = const [],
  });

  factory OrderItem.fromJson(Map<String, dynamic> json) {
    return OrderItem(
      id: json['id'] ?? '',
      orderId: json['orderId'],
      productId: json['productId'] ?? '',
      productName: json['productName'] ?? '',
      sizeId: json['sizeId'],
      sizeName: json['sizeName'],
      sizePrice: (json['sizePrice'] ?? 0).toDouble(),
      quantity: json['quantity'] ?? 1,
      unitPrice: (json['unitPrice'] ?? 0).toDouble(),
      totalPrice: (json['totalPrice'] ?? 0).toDouble(),
      notes: json['notes'],
      extras: (json['extras'] as List?)
              ?.map((e) => OrderItemExtra.fromJson(e))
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
        'extras': extras.map((e) => e.toJson()).toList(),
      };
}

class Order {
  final String id;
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
  final DateTime? handedToDriverAt;
  final String? rejectionReason;
  final DateTime? rejectedAt;
  final DateTime? acceptedAt;
  final List<OrderItem> items;
  final Map<String, dynamic>? driverDelivery;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? completedAt;

  Order({
    required this.id,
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
    required this.createdAt,
    required this.updatedAt,
    this.completedAt,
  });

  factory Order.fromJson(Map<String, dynamic> json) {
    return Order(
      id: json['id'] ?? '',
      orderNumber: json['orderNumber'] ?? '',
      serialNumber: json['serialNumber'] ?? 0,
      simpleOrderNumber: json['simpleOrderNumber'] ?? '',
      cashierName: json['cashierName'],
      offlineId: json['offlineId'],
      type: json['type'] ?? '',
      status: json['status'] ?? 'NEW',
      customerId: json['customerId'] ?? '',
      customerPhone: json['customerPhone'] ?? '',
      customerName: json['customerName'],
      areaId: json['areaId'],
      areaName: json['area']?['name'],
      deliveryAddress: json['deliveryAddress'],
      deliveryFee: (json['deliveryFee'] ?? 0).toDouble(),
      tax: (json['tax'] ?? 0).toDouble(),
      paymentMethod: json['paymentMethod'],
      isPaid: json['isPaid'] ?? false,
      paidAt: json['paidAt'] != null ? DateTime.parse(json['paidAt']) : null,
      subtotal: (json['subtotal'] ?? 0).toDouble(),
      total: (json['total'] ?? 0).toDouble(),
      discount: (json['discount'] ?? 0).toDouble(),
      notes: json['notes'],
      tableNumber: json['tableNumber'],
      source: json['source'] ?? 'POS',
      isPrinted: json['isPrinted'] ?? false,
      createdById: json['createdById'],
      createdByName: json['createdBy']?['name'] ?? json['cashierName'],
      acceptedByName: json['acceptedByName'] ?? json['acceptedBy']?['name'],
      rejectedById: json['rejectedById'],
      rejectedByName: json['rejectedByName'] ?? json['rejectedBy']?['name'],
      paidById: json['paidById'],
      paidByName: json['paidByName'] ?? json['paidBy']?['name'],
      handedToDriverById: json['handedToDriverById'],
      handedToDriverByName: json['handedToDriverByName'] ?? json['handedToDriverBy']?['name'],
      handedToDriverAt: json['handedToDriverAt'] != null ? DateTime.parse(json['handedToDriverAt']) : null,
      rejectionReason: json['rejectionReason'],
      rejectedAt: json['rejectedAt'] != null ? DateTime.parse(json['rejectedAt']) : null,
      acceptedAt: json['acceptedAt'] != null ? DateTime.parse(json['acceptedAt']) : null,
      items: (json['items'] as List?)
              ?.map((i) => OrderItem.fromJson(i))
              .toList() ??
          [],
      driverDelivery: json['driverDelivery'] as Map<String, dynamic>?,
      createdAt: json['createdAt'] != null ? DateTime.parse(json['createdAt']) : DateTime.now(),
      updatedAt: json['updatedAt'] != null ? DateTime.parse(json['updatedAt']) : DateTime.now(),
      completedAt:
          json['completedAt'] != null ? DateTime.parse(json['completedAt']) : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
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
      timestamp: json['timestamp'] != null ? DateTime.parse(json['timestamp']) : DateTime.now(),
    );
  }

  String get actionLabel {
    switch (action) {
      case 'created': return 'تم الإنشاء';
      case 'accepted': return 'تم القبول';
      case 'rejected': return 'تم الرفض';
      case 'paid': return 'تم الدفع';
      case 'handed_to_driver': return 'تم التسليم للسواق';
      case 'completed': return 'مكتمل';
      default: return action;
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
      createdAt: json['createdAt'] != null ? DateTime.parse(json['createdAt']) : DateTime.now(),
      synced: json['synced'] ?? false,
      serverId: json['serverId'],
      error: json['error'],
    );
  }
}

class CustomerAddress {
  final String id;
  final String? customerId;
  final String? label;
  final String address;
  final String? areaId;
  final String? areaName;
  final double areaDeliveryFee;
  final String? building;
  final String? floor;
  final String? apartment;
  final String? landmark;
  final bool isDefault;
  final DateTime? lastUsedAt;

  CustomerAddress({
    required this.id,
    this.customerId,
    this.label,
    required this.address,
    this.areaId,
    this.areaName,
    this.areaDeliveryFee = 0,
    this.building,
    this.floor,
    this.apartment,
    this.landmark,
    this.isDefault = false,
    this.lastUsedAt,
  });

  factory CustomerAddress.fromJson(Map<String, dynamic> json) {
    return CustomerAddress(
      id: json['id'] ?? '',
      customerId: json['customerId'],
      label: json['label'],
      address: json['address'] ?? '',
      areaId: json['areaId'],
      areaName:
          json['area']?['nameAr'] ?? json['area']?['name'] ?? json['areaName'],
      areaDeliveryFee:
          (json['area']?['deliveryFee'] ?? json['areaDeliveryFee'] ?? 0)
              .toDouble(),
      building: json['building'],
      floor: json['floor'],
      apartment: json['apartment'],
      landmark: json['landmark'],
      isDefault: json['isDefault'] ?? false,
      lastUsedAt: json['lastUsedAt'] != null
          ? DateTime.tryParse(json['lastUsedAt'])
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'customerId': customerId,
        'label': label,
        'address': address,
        'areaId': areaId,
        'areaName': areaName,
        'areaDeliveryFee': areaDeliveryFee,
        'building': building,
        'floor': floor,
        'apartment': apartment,
        'landmark': landmark,
        'isDefault': isDefault,
        'lastUsedAt': lastUsedAt?.toIso8601String(),
      };
}

class Customer {
  final String id;
  final String phone;
  final String? name;
  final bool isActive;
  final List<CustomerAddress> addresses;
  final int totalOrders;
  final double totalSpent;
  final DateTime? firstOrderAt;
  final DateTime? lastOrderAt;
  final int orderCount;

  Customer({
    required this.id,
    required this.phone,
    this.name,
    this.isActive = true,
    this.addresses = const [],
    this.totalOrders = 0,
    this.totalSpent = 0,
    this.firstOrderAt,
    this.lastOrderAt,
    this.orderCount = 0,
  });

  factory Customer.fromJson(Map<String, dynamic> json) {
    return Customer(
      id: json['id'] ?? '',
      phone: json['phone'] ?? '',
      name: json['name'],
      isActive: json['isActive'] ?? true,
      addresses: (json['addresses'] as List?)
              ?.map((a) => CustomerAddress.fromJson(a))
              .toList() ??
          [],
      totalOrders:
          (json['totalOrders'] ?? json['_count']?['orders'] ?? 0) as int,
      totalSpent: (json['totalSpent'] ?? 0).toDouble(),
      firstOrderAt: json['firstOrderAt'] != null
          ? DateTime.tryParse(json['firstOrderAt'])
          : null,
      lastOrderAt: json['lastOrderAt'] != null
          ? DateTime.tryParse(json['lastOrderAt'])
          : null,
      // Falls back to totalOrders. `_count` is a Prisma shape that only some
      // server responses carry, so every locally-built customer left this at
      // zero — and the cart showed that zero beside a customer with a real
      // history.
      orderCount:
          (json['_count']?['orders'] ?? json['totalOrders'] ?? 0) as int,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'phone': phone,
        'name': name,
        'addresses': addresses.map((a) => a.toJson()).toList(),
        'totalOrders': totalOrders,
        'totalSpent': totalSpent,
        'firstOrderAt': firstOrderAt?.toIso8601String(),
        'lastOrderAt': lastOrderAt?.toIso8601String(),
      };
}

class StoredAddress {
  final String id;
  final String? customerId;
  final String? label;
  final String address;
  final String? areaId;
  final String? areaName;
  final double areaDeliveryFee;
  final String? building;
  final String? floor;
  final String? apartment;
  final String? landmark;
  final bool isDefault;
  final DateTime? lastUsedAt;

  StoredAddress({
    required this.id,
    this.customerId,
    this.label,
    required this.address,
    this.areaId,
    this.areaName,
    this.areaDeliveryFee = 0,
    this.building,
    this.floor,
    this.apartment,
    this.landmark,
    this.isDefault = false,
    this.lastUsedAt,
  });

  factory StoredAddress.fromJson(Map<String, dynamic> json) {
    return StoredAddress(
      id: json['id'] ?? '',
      customerId: json['customerId'],
      label: json['label'],
      address: json['address'] ?? '',
      areaId: json['areaId'],
      areaName: json['areaName'],
      areaDeliveryFee: (json['areaDeliveryFee'] ?? 0).toDouble(),
      building: json['building'],
      floor: json['floor'],
      apartment: json['apartment'],
      landmark: json['landmark'],
      isDefault: json['isDefault'] ?? false,
      lastUsedAt: json['lastUsedAt'] != null
          ? DateTime.tryParse(json['lastUsedAt'])
          : null,
    );
  }

  CustomerAddress toCustomerAddress() => CustomerAddress(
        id: id,
        customerId: customerId,
        label: label,
        address: address,
        areaId: areaId,
        areaName: areaName,
        building: building,
        floor: floor,
        apartment: apartment,
        landmark: landmark,
        isDefault: isDefault,
        lastUsedAt: lastUsedAt,
      );
}

class CustomerWithAddress {
  final String id;
  final String phone;
  final String? name;
  final int totalOrders;
  final double totalSpent;
  final CustomerAddress? lastAddress;
  final List<CustomerAddress> allAddresses;

  CustomerWithAddress({
    required this.id,
    required this.phone,
    this.name,
    this.totalOrders = 0,
    this.totalSpent = 0,
    this.lastAddress,
    this.allAddresses = const [],
  });

  factory CustomerWithAddress.fromJson(Map<String, dynamic> json) {
    final addresses = (json['allAddresses'] as List?)
            ?.map((a) => CustomerAddress.fromJson(a))
            .toList() ??
        [];
    final lastAddr = json['lastAddress'] != null
        ? CustomerAddress.fromJson(json['lastAddress'])
        : null;
    return CustomerWithAddress(
      id: json['id'] ?? '',
      phone: json['phone'] ?? '',
      name: json['name'],
      totalOrders: json['totalOrders'] ?? 0,
      totalSpent: (json['totalSpent'] ?? 0).toDouble(),
      lastAddress: lastAddr,
      allAddresses: addresses,
    );
  }
}

// Export alias for downstream consumers that expect the old name
typedef CustomerWithAddressData = CustomerWithAddress;

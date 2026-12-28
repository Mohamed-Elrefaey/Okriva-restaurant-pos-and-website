class Driver {
  final String id;
  final String restaurantId;
  final String name;
  final String phone;
  final bool isActive;
  final int totalDeliveries;
  final double totalCollected;
  final DateTime createdAt;
  final DateTime updatedAt;

  Driver({
    required this.id,
    required this.restaurantId,
    required this.name,
    required this.phone,
    this.isActive = true,
    this.totalDeliveries = 0,
    this.totalCollected = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Driver.fromJson(Map<String, dynamic> json) {
    return Driver(
      id: json['id'] ?? '',
      restaurantId: json['restaurantId'] ?? '',
      name: json['name'] ?? '',
      phone: json['phone'] ?? '',
      isActive: json['isActive'] ?? true,
      totalDeliveries: json['totalDeliveries'] ?? 0,
      totalCollected: (json['totalCollected'] ?? 0).toDouble(),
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
        'name': name,
        'phone': phone,
        'isActive': isActive,
        'totalDeliveries': totalDeliveries,
        'totalCollected': totalCollected,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };
}

class DriverDelivery {
  final String id;
  final String driverId;
  final String orderId;
  final double amount;
  final DateTime? collectedAt;
  final String status;
  final DateTime createdAt;
  final DateTime updatedAt;
  final Driver? driver;

  DriverDelivery({
    required this.id,
    required this.driverId,
    required this.orderId,
    required this.amount,
    this.collectedAt,
    this.status = 'ASSIGNED',
    required this.createdAt,
    required this.updatedAt,
    this.driver,
  });

  factory DriverDelivery.fromJson(Map<String, dynamic> json) {
    return DriverDelivery(
      id: json['id'] ?? '',
      driverId: json['driverId'] ?? '',
      orderId: json['orderId'] ?? '',
      amount: (json['amount'] ?? 0).toDouble(),
      collectedAt: json['collectedAt'] != null
          ? DateTime.parse(json['collectedAt'])
          : null,
      status: json['status'] ?? 'ASSIGNED',
      createdAt: json['createdAt'] != null
          ? DateTime.parse(json['createdAt'])
          : DateTime.now(),
      updatedAt: json['updatedAt'] != null
          ? DateTime.parse(json['updatedAt'])
          : DateTime.now(),
      driver: json['driver'] != null ? Driver.fromJson(json['driver']) : null,
    );
  }
}

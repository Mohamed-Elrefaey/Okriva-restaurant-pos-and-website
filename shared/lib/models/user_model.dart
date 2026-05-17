class User {
  final String id;
  final String name;
  final String username;
  final String pin;
  final String role;
  final String phone;
  final String restaurantId;
  final String? branchId;
  final bool isActive;
  final DateTime createdAt;

  User({
    required this.id,
    required this.name,
    this.username = '',
    this.pin = '',
    required this.role,
    this.phone = '',
    this.restaurantId = '',
    this.branchId,
    this.isActive = true,
    required this.createdAt,
  });

  factory User.fromJson(Map<String, dynamic> json) {
    return User(
      id: json['id'] ?? '',
      name: json['name'] ?? '',
      username: json['username'] ?? '',
      pin: json['pin'] ?? '',
      role: json['role'] ?? '',
      phone: json['phone'] ?? '',
      restaurantId: json['restaurantId'] ?? '',
      branchId: json['branchId'],
      isActive: json['isActive'] ?? true,
      createdAt: json['createdAt'] != null
          ? DateTime.parse(json['createdAt'])
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'username': username,
        'pin': pin,
        'role': role,
        'phone': phone,
        'restaurantId': restaurantId,
        'branchId': branchId,
        'isActive': isActive,
        'createdAt': createdAt.toIso8601String(),
      };
}

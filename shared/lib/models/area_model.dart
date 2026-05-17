class Area {
  final String id;
  final String name;
  final String nameAr;
  final String? nameEn;
  final double deliveryFee;
  final double minOrder;
  final int estimatedTime;
  final bool isActive;

  Area({
    required this.id,
    required this.name,
    required this.nameAr,
    this.nameEn,
    this.deliveryFee = 0,
    this.minOrder = 0,
    this.estimatedTime = 30,
    this.isActive = true,
  });

  factory Area.fromJson(Map<String, dynamic> json) {
    return Area(
      id: json['id'] ?? '',
      name: json['name'] ?? '',
      nameAr: json['nameAr'] ?? json['name'] ?? '',
      nameEn: json['nameEn'],
      deliveryFee: (json['deliveryFee'] ?? 0).toDouble(),
      minOrder: (json['minOrder'] ?? 0).toDouble(),
      estimatedTime: json['estimatedTime'] ?? 30,
      isActive: json['isActive'] ?? true,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'nameAr': nameAr,
        'nameEn': nameEn,
        'deliveryFee': deliveryFee,
        'minOrder': minOrder,
        'estimatedTime': estimatedTime,
        'isActive': isActive,
      };
}

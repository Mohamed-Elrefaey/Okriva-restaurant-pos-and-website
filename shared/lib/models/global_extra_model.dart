class GlobalExtra {
  final String id;
  final String name;
  final String nameAr;
  final String? description;
  // Minimum price across all branches (or the only price for single-branch).
  final double price;
  // Maximum price across branches. Equals [price] when all branches charge the same.
  final double maxPrice;
  final bool isActive;
  /// Visibility on the customer website, independent of [isActive] (which
  /// controls whether the POS cashier can see and add the extra).
  final bool showOnWeb;
  final DateTime createdAt;
  final DateTime updatedAt;

  GlobalExtra({
    required String id,
    required String name,
    required String nameAr,
    String? description,
    required double price,
    double? maxPrice,
    bool isActive = true,
    bool showOnWeb = true,
    required DateTime createdAt,
    required DateTime updatedAt,
  })  : id = id,
        name = name,
        nameAr = nameAr,
        description = description,
        price = price,
        maxPrice = maxPrice ?? price,
        isActive = isActive,
        showOnWeb = showOnWeb,
        createdAt = createdAt,
        updatedAt = updatedAt;

  bool get hasPriceRange => maxPrice > price;

  String get displayPrice => hasPriceRange
      ? '+${price.toStringAsFixed(0)} - ${maxPrice.toStringAsFixed(0)} ج.م'
      : '+${price.toStringAsFixed(0)} ج.م';

  factory GlobalExtra.fromJson(Map<String, dynamic> json) => GlobalExtra(
        id: json['id'] ?? '',
        name: json['name'] ?? '',
        nameAr: json['nameAr'] ?? json['name'] ?? '',
        description: json['description'] as String?,
        // Support both legacy {price} and merged {minPrice, maxPrice} shapes.
        price: ((json['minPrice'] ?? json['price'] ?? 0) as num).toDouble(),
        maxPrice: ((json['maxPrice'] ?? json['minPrice'] ?? json['price'] ?? 0) as num).toDouble(),
        isActive: json['isActive'] ?? true,
        showOnWeb: json['showOnWeb'] ?? json['show_on_web'] ?? true,
        createdAt: json['createdAt'] != null
            ? DateTime.parse(json['createdAt'] as String)
            : DateTime.now(),
        updatedAt: json['updatedAt'] != null
            ? DateTime.parse(json['updatedAt'] as String)
            : DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'nameAr': nameAr,
        'description': description,
        'price': price,
        'maxPrice': maxPrice,
        'isActive': isActive,
        'showOnWeb': showOnWeb,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };
}

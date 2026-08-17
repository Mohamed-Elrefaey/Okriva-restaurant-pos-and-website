class ProductSize {
  final String id;
  final String productId;
  final String name;
  final String nameAr;
  // Minimum price across all branches (or the only price for single-branch).
  final double price;
  // Maximum price across all branches. Equals [price] when only one branch carries
  // this size or when all branches charge the same price.
  final double maxPrice;
  final String sku;
  final double? cost;
  final int? prepTime;
  final bool isAvailable;
  /// Visibility on the customer website, independent of [isAvailable].
  final bool showOnWeb;

  ProductSize({
    required String id,
    required String productId,
    required String name,
    required String nameAr,
    required double price,
    double? maxPrice,
    String sku = '',
    double? cost,
    int? prepTime,
    bool isAvailable = true,
    bool showOnWeb = true,
  })  : id = id,
        productId = productId,
        name = name,
        nameAr = nameAr,
        price = price,
        maxPrice = maxPrice ?? price,
        sku = sku,
        cost = cost,
        prepTime = prepTime,
        isAvailable = isAvailable,
        showOnWeb = showOnWeb;

  bool get hasPriceRange => maxPrice > price;

  String get displayPrice => hasPriceRange
      ? '${price.toStringAsFixed(0)} - ${maxPrice.toStringAsFixed(0)} ج.م'
      : '${price.toStringAsFixed(0)} ج.م';

  factory ProductSize.fromJson(Map<String, dynamic> json) => ProductSize(
        id: json['id'] ?? '',
        productId: json['productId'] ?? '',
        name: json['name'] ?? '',
        nameAr: json['nameAr'] ?? json['name'] ?? '',
        // Support both legacy {price} and merged {minPrice, maxPrice} shapes.
        price: ((json['minPrice'] ?? json['price'] ?? 0) as num).toDouble(),
        maxPrice: ((json['maxPrice'] ?? json['minPrice'] ?? json['price'] ?? 0) as num).toDouble(),
        sku: json['sku'] ?? '',
        cost: json['cost'] != null ? (json['cost'] as num).toDouble() : null,
        prepTime: json['prepTime'] as int?,
        isAvailable: json['isAvailable'] ?? true,
        showOnWeb: json['showOnWeb'] ?? json['show_on_web'] ?? true,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'productId': productId,
        'name': name,
        'nameAr': nameAr,
        'price': price,
        'maxPrice': maxPrice,
        'sku': sku,
        'cost': cost,
        'prepTime': prepTime,
        'isAvailable': isAvailable,
        'showOnWeb': showOnWeb,
      };

  ProductSize copyWith({
    String? id,
    String? productId,
    String? name,
    String? nameAr,
    double? price,
    double? maxPrice,
    String? sku,
    double? cost,
    int? prepTime,
    bool? isAvailable,
    bool? showOnWeb,
  }) =>
      ProductSize(
        id: id ?? this.id,
        productId: productId ?? this.productId,
        name: name ?? this.name,
        nameAr: nameAr ?? this.nameAr,
        price: price ?? this.price,
        maxPrice: maxPrice ?? this.maxPrice,
        sku: sku ?? this.sku,
        cost: cost ?? this.cost,
        prepTime: prepTime ?? this.prepTime,
        isAvailable: isAvailable ?? this.isAvailable,
        showOnWeb: showOnWeb ?? this.showOnWeb,
      );
}

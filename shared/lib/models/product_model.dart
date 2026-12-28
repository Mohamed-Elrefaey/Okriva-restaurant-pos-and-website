import 'category_model.dart';
import 'product_size_model.dart';
import 'global_extra_model.dart';

enum ProductType { fixed, weight }

class Product {
  final String id;
  final String name;
  final String nameAr;
  final String? description;
  final String? descriptionAr;
  final String? imageUrl;
  final ProductType type;
  final String categoryId;
  final Category? category;
  final bool isActive;
  final bool isAvailable;

  /// Visibility on the customer website, independent of [isActive] (POS
  /// visibility) and [isAvailable] (stock).
  final bool showOnWeb;
  final double price;
  final List<ProductSize> sizes;
  final List<GlobalExtra> extras;
  final double cost;
  final int prepTime;
  final DateTime createdAt;
  final DateTime updatedAt;

  Product({
    required this.id,
    required this.name,
    required this.nameAr,
    this.description,
    this.descriptionAr,
    this.imageUrl,
    this.type = ProductType.fixed,
    required this.categoryId,
    this.category,
    this.isActive = true,
    this.isAvailable = true,
    this.showOnWeb = true,
    this.price = 0,
    this.sizes = const [],
    this.extras = const [],
    this.cost = 0,
    this.prepTime = 15,
    required this.createdAt,
    required this.updatedAt,
  });

  double get displayPrice => sizes.isNotEmpty ? sizes.first.price : price;

  ProductSize? get defaultSize => sizes.isNotEmpty ? sizes.first : null;

  double get pricePerGram =>
      type == ProductType.weight ? (displayPrice / 1000) : 0;

  double calculateWeightPrice(int grams) => (grams / 1000) * displayPrice;

  String get formattedPricePerKg =>
      '${displayPrice.toStringAsFixed(0)} ج.م / كيلو';

  factory Product.fromJson(Map<String, dynamic> json) => Product(
        id: json['id'] ?? '',
        name: json['name'] ?? '',
        nameAr: json['nameAr'] ?? json['name'] ?? '',
        description: json['description'],
        descriptionAr: json['descriptionAr'],
        imageUrl: json['imageUrl'],
        type: (json['type'] as String?)?.toUpperCase() == 'WEIGHT'
            ? ProductType.weight
            : ProductType.fixed,
        categoryId: json['categoryId'] ?? '',
        category: json['category'] != null
            ? Category.fromJson(json['category'])
            : null,
        isActive: json['isActive'] ?? true,
        isAvailable: json['isAvailable'] ?? true,
        showOnWeb: json['showOnWeb'] ?? json['show_on_web'] ?? true,
        price: (json['price'] as num?)?.toDouble() ?? 0.0,
        sizes: (json['sizes'] as List?)
                ?.map((s) => ProductSize.fromJson(s))
                .toList() ??
            [],
        extras: (json['extras'] as List?)
                ?.map((e) => GlobalExtra.fromJson(e))
                .toList() ??
            [],
        cost: (json['cost'] ?? 0).toDouble(),
        prepTime: json['prepTime'] ?? 15,
        createdAt: json['createdAt'] != null
            ? DateTime.parse(json['createdAt'])
            : DateTime.now(),
        updatedAt: json['updatedAt'] != null
            ? DateTime.parse(json['updatedAt'])
            : DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'nameAr': nameAr,
        'description': description,
        'descriptionAr': descriptionAr,
        'imageUrl': imageUrl,
        'type': type == ProductType.weight ? 'weight' : 'fixed',
        'categoryId': categoryId,
        'isActive': isActive,
        'isAvailable': isAvailable,
        'showOnWeb': showOnWeb,
        'price': price,
        'sizes': sizes.map((s) => s.toJson()).toList(),
        'extras': extras.map((e) => e.toJson()).toList(),
        'extraIds': extras.map((e) => e.id).toList(),
        'cost': cost,
        'prepTime': prepTime,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };
}

import 'global_extra_model.dart';
import 'product_size_model.dart';

class BranchPrice {
  final String branchId;
  final String branchName;
  final double price;
  final bool isAvailable;

  BranchPrice({
    required this.branchId,
    required this.branchName,
    required this.price,
    this.isAvailable = true,
  });

  factory BranchPrice.fromJson(Map<String, dynamic> json) => BranchPrice(
        branchId: json['branchId'] ?? '',
        branchName: json['branchName'] ?? '',
        price: (json['price'] ?? 0).toDouble(),
        isAvailable: json['isAvailable'] ?? true,
      );

  Map<String, dynamic> toJson() => {
        'branchId': branchId,
        'branchName': branchName,
        'price': price,
        'isAvailable': isAvailable,
      };
}

class DisplayProduct {
  final String id;
  final String name;
  final String nameAr;
  final String? description;
  final String? descriptionAr;
  final String? imageUrl;
  final String categoryId;
  final String categoryName;
  final bool isAvailable;
  final List<BranchPrice> branchPrices;
  final String? singleBranchId;
  final Map<String, dynamic>? rawData;

  // Product type & customization
  final String productType; // 'FIXED' | 'WEIGHT'
  final List<ProductSize> sizes;
  final List<GlobalExtra> extras;

  // Weight-product settings (grams)
  final int minWeightGrams;
  final int maxWeightGrams;
  final int defaultWeightGrams;

  DisplayProduct({
    required this.id,
    required this.name,
    required this.nameAr,
    this.description,
    this.descriptionAr,
    this.imageUrl,
    required this.categoryId,
    this.categoryName = '',
    this.isAvailable = true,
    this.branchPrices = const [],
    this.singleBranchId,
    this.rawData,
    this.productType = 'FIXED',
    this.sizes = const [],
    this.extras = const [],
    this.minWeightGrams = 100,
    this.maxWeightGrams = 2000,
    this.defaultWeightGrams = 500,
  });

  // ── Type helpers — evaluated in priority order ────────────────────────────

  bool get isWeightProduct => productType.toUpperCase() == 'WEIGHT';

  /// True when the product has more than one chooseable size (and is not weight-based).
  bool get isSizedProduct =>
      !isWeightProduct && sizes.where((s) => s.isAvailable).length > 1;

  /// True when the product has optional extras to choose from
  /// (and is not weight-based or size-based).
  bool get hasExtras =>
      !isWeightProduct &&
      !isSizedProduct &&
      extras.where((e) => e.isActive).isNotEmpty;

  bool get isNormalProduct => !isWeightProduct && !isSizedProduct && !hasExtras;

  // ── Branch price helpers ──────────────────────────────────────────────────

  bool get hasMultipleBranches => branchPrices.length > 1;

  bool get hasPriceRange {
    if (branchPrices.isEmpty) return false;
    return branchPrices.map((b) => b.price).toSet().length > 1;
  }

  double? get singlePrice =>
      branchPrices.length == 1 ? branchPrices.first.price : null;

  double get minPrice {
    if (branchPrices.isEmpty) return 0;
    return branchPrices.map((b) => b.price).reduce((a, b) => a < b ? a : b);
  }

  double get maxPrice {
    if (branchPrices.isEmpty) return 0;
    return branchPrices.map((b) => b.price).reduce((a, b) => a > b ? a : b);
  }

  // ── Weight helpers ────────────────────────────────────────────────────────

  /// Minimum price for 1 kg (cheapest branch). Used for weight calculation.
  double get pricePerKg => isWeightProduct ? minPrice : 0;

  /// Maximum price for 1 kg across all branches. Equals [pricePerKg] when
  /// all branches share the same per-kilo rate.
  double get pricePerKgMax => isWeightProduct ? maxPrice : 0;

  bool get hasWeightPriceRange => isWeightProduct && pricePerKgMax > pricePerKg;

  double get pricePerGram => pricePerKg / 1000;

  double calculateWeightPrice(int grams) => (grams / 1000) * pricePerKg;

  // ── Display helpers ───────────────────────────────────────────────────────

  String get displayPrice {
    if (branchPrices.isEmpty) return '0 ج.م';
    if (isWeightProduct) {
      if (hasWeightPriceRange) {
        return '${pricePerKg.toStringAsFixed(0)} - ${pricePerKgMax.toStringAsFixed(0)} ج.م / كيلو';
      }
      return '${pricePerKg.toStringAsFixed(0)} ج.م / كيلو';
    }
    if (isSizedProduct) {
      final prices = sizes.where((s) => s.isAvailable).map((s) => s.price);
      if (prices.isEmpty) return '${minPrice.toStringAsFixed(0)} ج.م';
      final lo = prices.reduce((a, b) => a < b ? a : b);
      final hi = prices.reduce((a, b) => a > b ? a : b);
      return lo == hi
          ? '${lo.toStringAsFixed(0)} ج.م'
          : '${lo.toStringAsFixed(0)} - ${hi.toStringAsFixed(0)} ج.م';
    }
    return '${minPrice.toStringAsFixed(0)} ج.م';
  }

  String? get firstAvailableBranchId {
    if (branchPrices.isEmpty) return singleBranchId;
    final available = branchPrices.where((b) => b.isAvailable);
    return available.isNotEmpty ? available.first.branchId : null;
  }

  BranchPrice? priceForBranch(String branchId) {
    try {
      return branchPrices.firstWhere((b) => b.branchId == branchId);
    } catch (_) {
      return null;
    }
  }

  DisplayProduct copyWith({
    String? id,
    String? name,
    String? nameAr,
    String? description,
    String? descriptionAr,
    String? imageUrl,
    String? categoryId,
    String? categoryName,
    bool? isAvailable,
    List<BranchPrice>? branchPrices,
    String? singleBranchId,
    String? productType,
    List<ProductSize>? sizes,
    List<GlobalExtra>? extras,
    int? minWeightGrams,
    int? maxWeightGrams,
    int? defaultWeightGrams,
  }) =>
      DisplayProduct(
        id: id ?? this.id,
        name: name ?? this.name,
        nameAr: nameAr ?? this.nameAr,
        description: description ?? this.description,
        descriptionAr: descriptionAr ?? this.descriptionAr,
        imageUrl: imageUrl ?? this.imageUrl,
        categoryId: categoryId ?? this.categoryId,
        categoryName: categoryName ?? this.categoryName,
        isAvailable: isAvailable ?? this.isAvailable,
        branchPrices: branchPrices ?? this.branchPrices,
        singleBranchId: singleBranchId ?? this.singleBranchId,
        productType: productType ?? this.productType,
        sizes: sizes ?? this.sizes,
        extras: extras ?? this.extras,
        minWeightGrams: minWeightGrams ?? this.minWeightGrams,
        maxWeightGrams: maxWeightGrams ?? this.maxWeightGrams,
        defaultWeightGrams: defaultWeightGrams ?? this.defaultWeightGrams,
      );
}

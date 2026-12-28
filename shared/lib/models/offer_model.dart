class Offer {
  final String id;
  final String name;
  final String nameAr;
  final String? imageUrl;
  final double normalPrice;
  final double offerPrice;
  final double discountAmount;
  final int? discountPercent;
  final DateTime? startDate;
  final DateTime? endDate;
  final bool isActive;
  final int displayOrder;
  final String branchId;
  final List<OfferItem> items;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  Offer({
    required this.id,
    required this.name,
    required this.nameAr,
    this.imageUrl,
    required this.normalPrice,
    required this.offerPrice,
    required this.discountAmount,
    this.discountPercent,
    this.startDate,
    this.endDate,
    this.isActive = true,
    this.displayOrder = 0,
    required this.branchId,
    this.items = const [],
    this.createdAt,
    this.updatedAt,
  });

  factory Offer.fromJson(Map<String, dynamic> json) {
    return Offer(
      id: json['id'] as String,
      name: (json['name'] as String?) ?? '',
      nameAr: (json['nameAr'] as String?) ?? (json['name_ar'] as String?) ?? '',
      imageUrl: (json['imageUrl'] as String?) ?? (json['image_url'] as String?),
      normalPrice:
          _parseDouble(json['normalPrice'] ?? json['normal_price'] ?? 0),
      offerPrice: _parseDouble(json['offerPrice'] ?? json['offer_price'] ?? 0),
      discountAmount:
          _parseDouble(json['discountAmount'] ?? json['discount_amount'] ?? 0),
      discountPercent: (json['discountPercent'] as int?) ??
          (json['discount_percent'] as int?),
      startDate: _parseDate(json['startDate'] ?? json['start_date']),
      endDate: _parseDate(json['endDate'] ?? json['end_date']),
      isActive: (json['isActive'] ?? json['is_active'] ?? true) == true,
      displayOrder: (json['displayOrder'] as int?) ??
          (json['display_order'] as int?) ??
          0,
      branchId:
          (json['branchId'] as String?) ?? (json['branch_id'] as String?) ?? '',
      items: (json['items'] as List<dynamic>?)
              ?.map((e) => OfferItem.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      createdAt: _parseDate(json['createdAt'] ?? json['created_at']),
      updatedAt: _parseDate(json['updatedAt'] ?? json['updated_at']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'nameAr': nameAr,
        'imageUrl': imageUrl,
        'normalPrice': normalPrice,
        'offerPrice': offerPrice,
        'discountAmount': discountAmount,
        'discountPercent': discountPercent,
        'startDate': startDate?.toIso8601String(),
        'endDate': endDate?.toIso8601String(),
        'isActive': isActive,
        'displayOrder': displayOrder,
        'branchId': branchId,
        'items': items.map((e) => e.toJson()).toList(),
      };

  static double _parseDouble(dynamic v) {
    if (v == null) return 0.0;
    if (v is double) return v;
    if (v is int) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0.0;
  }

  static DateTime? _parseDate(dynamic v) {
    if (v == null) return null;
    if (v is DateTime) return v;
    return DateTime.tryParse(v.toString());
  }
}

class OfferItem {
  final String id;
  final String offerId;
  final String productId;
  final String? productName;
  final String? sizeId;
  final String? sizeName;
  final int quantity;
  final double? unitPrice;
  final double? totalPrice;

  OfferItem({
    required this.id,
    required this.offerId,
    required this.productId,
    this.productName,
    this.sizeId,
    this.sizeName,
    this.quantity = 1,
    this.unitPrice,
    this.totalPrice,
  });

  factory OfferItem.fromJson(Map<String, dynamic> json) {
    return OfferItem(
      id: json['id'] as String,
      offerId:
          (json['offerId'] as String?) ?? (json['offer_id'] as String?) ?? '',
      productId: (json['productId'] as String?) ??
          (json['product_id'] as String?) ??
          '',
      productName:
          (json['productName'] as String?) ?? (json['product_name'] as String?),
      sizeId: (json['sizeId'] as String?) ?? (json['size_id'] as String?),
      sizeName: (json['sizeName'] as String?) ?? (json['size_name'] as String?),
      quantity: (json['quantity'] as int?) ?? 1,
      unitPrice: (json['unitPrice'] as num?)?.toDouble() ??
          (json['unit_price'] as num?)?.toDouble(),
      totalPrice: (json['totalPrice'] as num?)?.toDouble() ??
          (json['total_price'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'offerId': offerId,
        'productId': productId,
        'productName': productName,
        'sizeId': sizeId,
        'sizeName': sizeName,
        'quantity': quantity,
        'unitPrice': unitPrice,
        'totalPrice': totalPrice,
      };
}

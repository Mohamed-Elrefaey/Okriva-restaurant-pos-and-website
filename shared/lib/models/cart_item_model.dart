class ExtraSelection {
  final String extraId;
  final String extraName;

  /// How many of this extra. Someone asking for double cheese is ordering the
  /// same extra twice, not a different one — the order model has carried a
  /// quantity all along, but the till could only ever say yes or no, so the
  /// second helping was given away.
  final int quantity;
  final double unitPrice;
  final double totalPrice;

  ExtraSelection({
    required this.extraId,
    required this.extraName,
    this.quantity = 1,
    required this.unitPrice,
    required this.totalPrice,
  });

  factory ExtraSelection.fromJson(Map<String, dynamic> json) {
    final unit = (json['unitPrice'] ?? 0).toDouble();
    // Defaults to 1 so anything saved before quantities existed still reads
    // back as one helping rather than none.
    final qty = (json['quantity'] as num?)?.toInt() ?? 1;
    return ExtraSelection(
      extraId: json['extraId'],
      extraName: json['extraName'],
      quantity: qty < 1 ? 1 : qty,
      unitPrice: unit,
      // Recomputed when absent: older rows stored only the single-unit price.
      totalPrice: (json['totalPrice'] as num?)?.toDouble() ?? unit * qty,
    );
  }

  ExtraSelection copyWith({int? quantity}) => ExtraSelection(
        extraId: extraId,
        extraName: extraName,
        quantity: quantity ?? this.quantity,
        unitPrice: unitPrice,
        totalPrice: unitPrice * (quantity ?? this.quantity),
      );

  Map<String, dynamic> toJson() => {
        'extraId': extraId,
        'extraName': extraName,
        'quantity': quantity,
        'unitPrice': unitPrice,
        'totalPrice': totalPrice,
      };
}

class CartItem {
  final String localId;
  final String productId;
  final String productName;
  final String? productNameAr;
  final String? sizeId;
  final String? sizeName;
  final String? sizeNameAr;
  final double sizePrice;
  int quantity;
  final double unitPrice;
  double totalPrice;
  String? notes;
  List<ExtraSelection> extras;
  double? weightGrams;
  String? branchId;

  CartItem({
    required this.localId,
    required this.productId,
    required this.productName,
    this.productNameAr,
    this.sizeId,
    this.sizeName,
    this.sizeNameAr,
    this.sizePrice = 0,
    this.quantity = 1,
    required this.unitPrice,
    required this.totalPrice,
    this.notes,
    this.extras = const [],
    this.weightGrams,
    this.branchId,
  });

  CartItem copyWith({
    String? productName,
    String? productNameAr,
    String? sizeId,
    String? sizeName,
    String? sizeNameAr,
    double? sizePrice,
    int? quantity,
    double? unitPrice,
    double? totalPrice,
    String? notes,
    List<ExtraSelection>? extras,
    double? weightGrams,
    String? branchId,
  }) =>
      CartItem(
        localId: localId,
        productId: productId,
        productName: productName ?? this.productName,
        productNameAr: productNameAr ?? this.productNameAr,
        sizeId: sizeId ?? this.sizeId,
        sizeName: sizeName ?? this.sizeName,
        sizeNameAr: sizeNameAr ?? this.sizeNameAr,
        sizePrice: sizePrice ?? this.sizePrice,
        quantity: quantity ?? this.quantity,
        unitPrice: unitPrice ?? this.unitPrice,
        totalPrice: totalPrice ?? this.totalPrice,
        notes: notes ?? this.notes,
        extras: extras ?? this.extras,
        weightGrams: weightGrams ?? this.weightGrams,
        branchId: branchId ?? this.branchId,
      );

  factory CartItem.fromJson(Map<String, dynamic> json) => CartItem(
        localId: json['localId'],
        productId: json['productId'],
        productName: json['productName'],
        productNameAr: json['productNameAr'],
        sizeId: json['sizeId'],
        sizeName: json['sizeName'],
        sizeNameAr: json['sizeNameAr'],
        sizePrice: (json['sizePrice'] ?? 0).toDouble(),
        quantity: json['quantity'] ?? 1,
        unitPrice: (json['unitPrice'] ?? 0).toDouble(),
        totalPrice: (json['totalPrice'] ?? 0).toDouble(),
        notes: json['notes'],
        extras: (json['extras'] as List?)
                ?.map((e) => ExtraSelection.fromJson(e))
                .toList() ??
            [],
        weightGrams: (json['weightGrams'] as num?)?.toDouble(),
        branchId: json['branchId'],
      );

  Map<String, dynamic> toJson() => {
        'localId': localId,
        'productId': productId,
        'productName': productName,
        'productNameAr': productNameAr,
        'sizeId': sizeId,
        'sizeName': sizeName,
        'sizeNameAr': sizeNameAr,
        'sizePrice': sizePrice,
        'quantity': quantity,
        'unitPrice': unitPrice,
        'totalPrice': totalPrice,
        'notes': notes,
        'extras': extras.map((e) => e.toJson()).toList(),
        if (weightGrams != null) 'weightGrams': weightGrams,
        if (branchId != null) 'branchId': branchId,
      };
}

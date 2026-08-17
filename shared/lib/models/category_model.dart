class Category {
  final String id;
  final String name;
  final String nameAr;
  final String? description;
  final String? details;
  final String? imageUrl;
  final int orderIndex;
  final bool isActive;

  /// Visibility on the customer website, independent of [isActive] (which
  /// controls whether the POS cashier can see and sell the category).
  final bool showOnWeb;
  final DateTime createdAt;
  final DateTime updatedAt;

  Category({
    required this.id,
    required this.name,
    required this.nameAr,
    this.description,
    this.details,
    this.imageUrl,
    this.orderIndex = 0,
    this.isActive = true,
    this.showOnWeb = true,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Category.fromJson(Map<String, dynamic> json) => Category(
        id: json['id'] ?? '',
        name: json['name'] ?? '',
        nameAr: json['nameAr'] ?? json['name'] ?? '',
        description: json['description'],
        details: json['details'],
        imageUrl: json['imageUrl'] ?? json['image_url'],
        orderIndex: json['orderIndex'] ?? json['sortOrder'] ?? 0,
        isActive: json['isActive'] ?? true,
        showOnWeb: json['showOnWeb'] ?? json['show_on_web'] ?? true,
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
        'details': details,
        'imageUrl': imageUrl,
        'orderIndex': orderIndex,
        'isActive': isActive,
        'showOnWeb': showOnWeb,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };
}

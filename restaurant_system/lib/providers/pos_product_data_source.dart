// import 'package:flutter/foundation.dart' hide Category;
// import 'package:quickserve_shared/providers/product_data_source.dart';
// import 'package:quickserve_shared/models/display_product.dart';
// import 'package:quickserve_shared/models/product_model.dart';
// import 'package:quickserve_shared/models/category_model.dart';

// class PosProductDataSource extends ChangeNotifier
//     implements ProductDataSource {
//   final List<Product> Function() _getProducts;
//   final List<Category> Function() _getCategories;
//   final bool Function() _getIsLoading;
//   final String? Function() _getError;
//   final Future<void> Function({String? restaurantId, String? branchId})
//       _load;

//   List<DisplayProduct> _products = [];

//   PosProductDataSource({
//     required List<Product> Function() getProducts,
//     required List<Category> Function() getCategories,
//     required bool Function() getIsLoading,
//     required String? Function() getError,
//     required Future<void> Function({String? restaurantId, String? branchId})
//         load,
//   })  : _getProducts = getProducts,
//         _getCategories = getCategories,
//         _getIsLoading = getIsLoading,
//         _getError = getError,
//         _load = load;

//   @override
//   List<DisplayProduct> get products => List.unmodifiable(_products);

//   @override
//   bool get isLoading => _getIsLoading();

//   @override
//   String? get error => _getError();

//   @override
//   bool get isMultiBranch => false;

//   @override
//   Future<void> load({String? restaurantId, String? branchId}) async {
//     await _load(restaurantId: restaurantId, branchId: branchId);
//     _rebuildProducts();
//     notifyListeners();
//   }

//   void _rebuildProducts() {
//     final rawProducts = _getProducts();
//     final categories = _getCategories();
//     _products = rawProducts.map((p) {
//       final cat =
//           categories.where((c) => c.id == p.categoryId).firstOrNull;
//       return DisplayProduct(
//         id: p.id,
//         name: p.name,
//         nameAr: p.nameAr,
//         description: p.description,
//         descriptionAr: p.descriptionAr,
//         imageUrl: p.imageUrl,
//         categoryId: p.categoryId,
//         categoryName: cat?.nameAr ?? '',
//         isAvailable: p.isAvailable,
//         branchPrices: [
//           BranchPrice(
//             branchId: '',
//             branchName: '',
//             price: p.displayPrice,
//             isAvailable: p.isAvailable,
//           ),
//         ],
//       );
//     }).toList();
//   }

//   void notifyProductsChanged() {
//     _rebuildProducts();
//     notifyListeners();
//   }

//   @override
//   void dispose() {
//     _products = [];
//     super.dispose();
//   }
// }

import 'package:quickserve_shared/models/display_product.dart';

abstract class ProductDataSource {
  List<DisplayProduct> get products;
  bool get isLoading;
  String? get error;
  bool get isMultiBranch;
  Future<void> load({String? restaurantId, String? branchId});
  void dispose();
}

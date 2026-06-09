import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quickserve_shared/models/models.dart';

class PosLocalStorage {
  static SharedPreferences? _prefs;

  static Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
  }

  static Future<List<Category>> getCategories() async {
    final data = _prefs?.getString('categories');
    if (data == null) return [];
    return (jsonDecode(data) as List).map((c) => Category.fromJson(c)).toList();
  }

  static Future<void> saveCategories(List<Category> categories) async {
    await _prefs?.setString(
      'categories',
      jsonEncode(categories.map((c) => c.toJson()).toList()),
    );
  }

  static Future<List<Product>> getProducts() async {
    final data = _prefs?.getString('products');
    if (data == null) return [];
    return (jsonDecode(data) as List).map((p) => Product.fromJson(p)).toList();
  }

  static Future<void> saveProducts(List<Product> products) async {
    await _prefs?.setString(
      'products',
      jsonEncode(products.map((p) => p.toJson()).toList()),
    );
  }

  static Future<List<Area>> getAreas() async {
    final data = _prefs?.getString('areas');
    if (data == null) return [];
    return (jsonDecode(data) as List).map((a) => Area.fromJson(a)).toList();
  }

  static Future<void> saveAreas(List<Area> areas) async {
    await _prefs?.setString(
      'areas',
      jsonEncode(areas.map((a) => a.toJson()).toList()),
    );
  }

  static Future<List<Order>> getOrders() async {
    final data = _prefs?.getString('orders');
    if (data == null) return [];
    return (jsonDecode(data) as List).map((o) => Order.fromJson(o)).toList();
  }

  static Future<void> saveOrder(Order order) async {
    final orders = await getOrders();
    final index = orders.indexWhere((o) => o.id == order.id);
    if (index >= 0) {
      orders[index] = order;
    } else {
      orders.insert(0, order);
    }
    await _prefs?.setString(
      'orders',
      jsonEncode(orders.map((o) => o.toJson()).toList()),
    );
  }

  static Future<void> saveOfflineOrder(
    String localId,
    Map<String, dynamic> data,
  ) async {
    final offlineOrders = _prefs?.getStringList('offline_orders') ?? [];
    offlineOrders.add(
      jsonEncode({
        'localId': localId,
        'data': data,
        'createdAt': DateTime.now().toIso8601String(),
      }),
    );
    await _prefs?.setStringList('offline_orders', offlineOrders);
  }
}

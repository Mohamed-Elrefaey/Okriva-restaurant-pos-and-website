import 'package:flutter/material.dart';
import '../services/customer_api_service.dart';

class RestaurantsProvider extends ChangeNotifier {
  final CustomerApiService _api;

  List<RestaurantSummary> _restaurants = [];
  bool _isLoading = false;
  String? _error;

  RestaurantsProvider(this._api);

  List<RestaurantSummary> get restaurants => _restaurants;
  bool get isLoading => _isLoading;
  String? get error => _error;

  List<RestaurantSummary> get acceptingRestaurants =>
      _restaurants.where((r) => r.acceptingWebOrders).toList();

  Future<void> loadRestaurants() async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _restaurants = await _api.getRestaurants();
    } catch (e) {
      _error = e.toString();
    }
    _isLoading = false;
    notifyListeners();
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }
}

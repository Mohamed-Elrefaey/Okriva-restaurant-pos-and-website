import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsProvider extends ChangeNotifier {
  double _taxPercentage = 0.0;
  String _currencySymbol = 'ج.م';
  String _restaurantName = 'QuickServe';

  double get taxPercentage => _taxPercentage;
  String get currencySymbol => _currencySymbol;
  String get restaurantName => _restaurantName;

  SettingsProvider() {
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    _taxPercentage = prefs.getDouble('tax_percentage') ?? 0.0;
    _currencySymbol = prefs.getString('currency_symbol') ?? 'ج.م';
    _restaurantName = prefs.getString('restaurant_name') ?? 'QuickServe';
    notifyListeners();
  }

  Future<void> updateSettings({
    String? restaurantName,
    double? taxPercentage,
    String? currencySymbol,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    if (restaurantName != null) {
      _restaurantName = restaurantName;
      await prefs.setString('restaurant_name', restaurantName);
    }
    if (taxPercentage != null) {
      _taxPercentage = taxPercentage;
      await prefs.setDouble('tax_percentage', taxPercentage);
    }
    if (currencySymbol != null) {
      _currencySymbol = currencySymbol;
      await prefs.setString('currency_symbol', currencySymbol);
    }

    notifyListeners();
  }
}

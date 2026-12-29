import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/log.dart';

class SettingsProvider extends ChangeNotifier {
  double _taxPercentage = 0.0;
  double _discountPercentage = 0.0;
  String _currencySymbol = 'ج.م';
  String _restaurantName = 'RestoPOS';
  String? _logoUrl; // base64 data URI or external URL
  String? _nameAr;
  String? _nameEn;
  String? _phoneNumbers; // JSON array string
  bool _webOrdersEnabled = true;

  double get taxPercentage => _taxPercentage;
  double get discountPercentage => _discountPercentage;
  String get currencySymbol => _currencySymbol;
  String get restaurantName => _restaurantName;
  String? get logoUrl => _logoUrl;
  String? get nameAr => _nameAr;
  String? get nameEn => _nameEn;
  String? get phoneNumbers => _phoneNumbers;
  bool get webOrdersEnabled => _webOrdersEnabled;

  /// Decoded phone number list (empty if not set or invalid JSON).
  List<String> get phoneNumberList {
    if (_phoneNumbers == null || _phoneNumbers!.isEmpty) return [];
    try {
      final decoded = jsonDecode(_phoneNumbers!);
      if (decoded is List) return decoded.cast<String>();
    } catch (e) {
      Log.w('Settings', 'block failed', e);
    }
    return [];
  }

  /// True when the stored logo is an external HTTP(S) URL (not a base64 data URI).
  bool get isLogoNetworkUrl =>
      _logoUrl != null &&
      (_logoUrl!.startsWith('http://') || _logoUrl!.startsWith('https://'));

  /// Decoded bytes for direct use in Image.memory — only non-null for base64 logos.
  Uint8List? get logoBytes {
    if (_logoUrl == null || isLogoNetworkUrl) return null;
    try {
      final parts = _logoUrl!.split(',');
      if (parts.length != 2) return null;
      return base64Decode(parts[1]);
    } catch (_) {
      return null;
    }
  }

  SettingsProvider() {
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    _taxPercentage = prefs.getDouble('tax_percentage') ?? 0.0;
    _discountPercentage = prefs.getDouble('discount_percentage') ?? 0.0;
    _currencySymbol = prefs.getString('currency_symbol') ?? 'ج.م';
    _restaurantName = prefs.getString('restaurant_name') ?? 'RestoPOS';
    _logoUrl = prefs.getString('logo_url');
    _nameAr = prefs.getString('restaurant_name_ar');
    _nameEn = prefs.getString('restaurant_name_en');
    _phoneNumbers = prefs.getString('restaurant_phone_numbers');
    _webOrdersEnabled = prefs.getBool('web_orders_enabled') ?? true;
    notifyListeners();
  }

  Future<void> setWebOrdersEnabled(bool enabled) async {
    _webOrdersEnabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('web_orders_enabled', enabled);
    notifyListeners();
  }

  Future<void> updateSettings({
    String? restaurantName,
    double? taxPercentage,
    double? discountPercentage,
    String? currencySymbol,
    String? logoUrl,
    String? nameAr,
    String? nameEn,
    String? phoneNumbers,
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
    if (discountPercentage != null) {
      _discountPercentage = discountPercentage.clamp(0.0, 100.0).toDouble();
      await prefs.setDouble('discount_percentage', _discountPercentage);
    }
    if (currencySymbol != null) {
      _currencySymbol = currencySymbol;
      await prefs.setString('currency_symbol', currencySymbol);
    }
    if (logoUrl != null) {
      _logoUrl = logoUrl;
      await prefs.setString('logo_url', logoUrl);
    }
    if (nameAr != null) {
      _nameAr = nameAr;
      await prefs.setString('restaurant_name_ar', nameAr);
    }
    if (nameEn != null) {
      _nameEn = nameEn;
      await prefs.setString('restaurant_name_en', nameEn);
    }
    if (phoneNumbers != null) {
      _phoneNumbers = phoneNumbers;
      await prefs.setString('restaurant_phone_numbers', phoneNumbers);
    }

    notifyListeners();
  }

  /// Called when logo is deleted — clears from memory and disk.
  Future<void> clearLogo() async {
    _logoUrl = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('logo_url');
    notifyListeners();
  }
}

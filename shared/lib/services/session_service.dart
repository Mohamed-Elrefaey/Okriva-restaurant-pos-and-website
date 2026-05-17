import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quickserve_shared/models/user_model.dart';

/// Thin session manager that shares storage with AuthStorage.
/// Adds restaurant_id tracking and a unified getSession() API.
class SessionService {
  static const String _tokenKey = 'auth_token';
  static const String _userKey = 'user_data';
  static const String _loginTimeKey = 'login_time';
  static const String _restaurantIdKey = 'restaurant_id';
  static const String _restaurantSlugKey = 'restaurant_slug';

  static Future<void> saveSession({
    required String token,
    required User user,
    required String restaurantId,
    required String restaurantSlug,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, token);
    await prefs.setString(_userKey, jsonEncode(user.toJson()));
    await prefs.setInt(_loginTimeKey, DateTime.now().millisecondsSinceEpoch);
    await prefs.setString(_restaurantIdKey, restaurantId);
    await prefs.setString(_restaurantSlugKey, restaurantSlug);
  }

  static Future<Map<String, dynamic>?> getSession() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_tokenKey);
    final userJson = prefs.getString(_userKey);
    if (token == null || userJson == null) return null;

    try {
      final user = User.fromJson(Map<String, dynamic>.from(jsonDecode(userJson)));
      return {
        'token': token,
        'user': user,
        'restaurantId': prefs.getString(_restaurantIdKey),
        'restaurantSlug': prefs.getString(_restaurantSlugKey),
        'loginTime': prefs.getInt(_loginTimeKey),
      };
    } catch (_) {
      return null;
    }
  }

  static Future<bool> isSessionValid() async {
    final prefs = await SharedPreferences.getInstance();
    final loginTime = prefs.getInt(_loginTimeKey);
    if (loginTime == null) return false;
    final expiryMs = loginTime + (24 * 60 * 60 * 1000);
    return DateTime.now().millisecondsSinceEpoch < expiryMs;
  }

  static Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
    await prefs.remove(_userKey);
    await prefs.remove(_loginTimeKey);
    await prefs.remove(_restaurantIdKey);
    await prefs.remove(_restaurantSlugKey);
  }

  static Future<void> saveSelectedRestaurant(String slug, String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('last_restaurant_slug', slug);
    await prefs.setString('last_restaurant_name', name);
  }

  static Future<Map<String, String>?> getSelectedRestaurant() async {
    final prefs = await SharedPreferences.getInstance();
    final slug = prefs.getString('last_restaurant_slug');
    final name = prefs.getString('last_restaurant_name');
    if (slug == null) return null;
    return {'slug': slug, 'name': name ?? ''};
  }
}

import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quickserve_shared/models/user_model.dart';

class AuthStorage {
  static const String _tokenKey = 'auth_token';
  static const String _userKey = 'user_data';
  static const String _loginTimeKey = 'login_time';
  static const String _roleKey = 'user_role';
  static const String _slugKey = 'restaurant_slug';

  static Future<void> saveAuth(String token, User user, {String? slug}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, token);
    await prefs.setString(_userKey, jsonEncode(user.toJson()));
    await prefs.setInt(_loginTimeKey, DateTime.now().millisecondsSinceEpoch);
    await prefs.setString(_roleKey, user.role);
    if (slug != null) await prefs.setString(_slugKey, slug);
  }

  static Future<String?> getSlug() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_slugKey);
  }

  static Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_tokenKey);
  }

  static Future<User?> getUser() async {
    final prefs = await SharedPreferences.getInstance();
    final userJson = prefs.getString(_userKey);
    if (userJson == null) return null;
    try {
      return User.fromJson(Map<String, dynamic>.from(jsonDecode(userJson)));
    } catch (e) {
      return null;
    }
  }

  static Future<String?> getRole() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_roleKey);
  }

  static Future<bool> isTokenValid() async {
    final prefs = await SharedPreferences.getInstance();
    final loginTime = prefs.getInt(_loginTimeKey);
    if (loginTime == null) return false;
    final expiryTime = loginTime + (24 * 60 * 60 * 1000);
    return DateTime.now().millisecondsSinceEpoch < expiryTime;
  }

  static Future<void> clearAuth() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
    await prefs.remove(_userKey);
    await prefs.remove(_loginTimeKey);
    await prefs.remove(_roleKey);
    await prefs.remove(_slugKey);
  }
}

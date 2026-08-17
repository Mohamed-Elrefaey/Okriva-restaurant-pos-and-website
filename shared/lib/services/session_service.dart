import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/user_model.dart';
import '../models/user_role.dart';
import '../utils/log.dart';

/// Stores the last logged-in CASHIER for auto-login across app restarts.
/// Only CASHIER role is saved; ADMIN and DEVELOPER must always enter PIN.
/// Session expires after 24 hours.
class SessionService {
  static SessionService? _instance;
  static SessionService get instance => _instance ??= SessionService._();

  SessionService._();

  static const _kKeyUser      = 'cashier_auto_login_user';
  static const _kKeyRole      = 'cashier_auto_login_role';
  static const _kKeyExpiresAt = 'cashier_auto_login_expires_at';
  static const _kExpiryHours  = 24;

  /// Save user session for auto-login (only works for CASHIER).
  Future<void> saveSession(User user) async {
    if (!UserRole.isCashier(user.role)) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kKeyUser, jsonEncode(user.toJson()));
    await prefs.setString(_kKeyRole, 'CASHIER');
    await prefs.setInt(
      _kKeyExpiresAt,
      DateTime.now().millisecondsSinceEpoch + (_kExpiryHours * 3600000),
    );
    Log.d('Session', 'SessionService: CASHIER session saved for ${user.name}');
  }

  /// Get the last saved CASHIER user if session is still valid.
  Future<User?> getLastCashier() async {
    final prefs = await SharedPreferences.getInstance();
    final role = prefs.getString(_kKeyRole);
    if (role != 'CASHIER') return null;

    final expiresAt = prefs.getInt(_kKeyExpiresAt);
    if (expiresAt != null && DateTime.now().millisecondsSinceEpoch > expiresAt) {
      Log.d('Session', 'SessionService: CASHIER session expired');
      await clearSession();
      return null;
    }

    final json = prefs.getString(_kKeyUser);
    if (json == null) return null;
    try {
      final map = jsonDecode(json) as Map<String, dynamic>;
      return User.fromJson(map);
    } catch (e) {
      Log.e('Session', 'SessionService: failed to decode user: $e');
      return null;
    }
  }

  /// Check if a CASHIER can auto-login.
  Future<bool> canAutoLogin() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_kKeyRole) != 'CASHIER') return false;
    final userJson = prefs.getString(_kKeyUser);
    final expiresAt = prefs.getInt(_kKeyExpiresAt);
    if (userJson == null) return false;
    if (expiresAt != null && DateTime.now().millisecondsSinceEpoch > expiresAt) {
      await clearSession();
      return false;
    }
    return true;
  }

  /// Clear the saved CASHIER session (on manual logout).
  Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kKeyUser);
    await prefs.remove(_kKeyRole);
    await prefs.remove(_kKeyExpiresAt);
    Log.d('Session', 'SessionService: CASHIER session cleared');
  }
}

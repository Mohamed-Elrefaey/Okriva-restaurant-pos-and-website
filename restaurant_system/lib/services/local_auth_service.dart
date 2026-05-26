import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quickserve_shared/models/user_model.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';

import 'secure_credentials_store.dart';

/// Offline-first, PIN-based authentication for cashier logins.
///
/// Persists the session in [SharedPreferences] so the cashier is still logged
/// in after an app restart (8-hour expiry).  Admin logins always require the
/// network and are handled by [AuthProvider] instead.
class LocalAuthService {
  static User? _currentUser;
  static String? _currentRestaurantId;
  static String? _currentRestaurantSlug;

  static const _kUser = 'local_auth_user';
  static const _kRestaurantId = 'local_auth_restaurant_id';
  static const _kRestaurantSlug = 'local_auth_restaurant_slug';
  static const _kLoginTime = 'local_auth_login_time';

  // ─── Getters ───────────────────────────────────────────────

  static User? get currentUser => _currentUser;
  static String? get currentRestaurantId => _currentRestaurantId;
  static String? get currentRestaurantSlug => _currentRestaurantSlug;
  static bool get isLoggedIn => _currentUser != null;

  // ─── Auto-login on startup ─────────────────────────────────

  /// Call this in [main()] before [runApp] to restore a persisted session.
  static Future<bool> tryAutoLogin() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final loginTime = prefs.getInt(_kLoginTime);
      if (loginTime == null) return false;

      // 8-hour session for local auth
      final expiryMs = loginTime + (8 * 60 * 60 * 1000);
      if (DateTime.now().millisecondsSinceEpoch > expiryMs) {
        await _clearPersistedSession(prefs);
        debugPrint('Local auth session expired');
        return false;
      }

      final userJson = prefs.getString(_kUser);
      final restaurantId = prefs.getString(_kRestaurantId);
      if (userJson == null || restaurantId == null) return false;

      final userData = jsonDecode(userJson) as Map<String, dynamic>;
      _currentUser = User.fromJson(userData);
      _currentRestaurantId = restaurantId;
      _currentRestaurantSlug = prefs.getString(_kRestaurantSlug);

      debugPrint('Local auth auto-login: ${_currentUser!.name} (${_currentUser!.role})');
      return true;
    } catch (e) {
      debugPrint('tryAutoLogin error: $e');
      return false;
    }
  }

  // ─── Login ─────────────────────────────────────────────────

  /// Authenticate [pin] against the local SQLite DB for [restaurantSlug].
  /// Returns true only for CASHIER role users.
  static Future<bool> login(String pin, String restaurantSlug) async {
    debugPrint('Local auth: restaurant=$restaurantSlug');

    final restaurant = await OfflineDatabaseService.getRestaurant(restaurantSlug);
    if (restaurant == null) {
      debugPrint('Restaurant not found in local DB: $restaurantSlug');
      return false;
    }

    final restaurantId = restaurant['id'] as String? ?? '';
    if (restaurantId.isEmpty) return false;

    final userRow = await OfflineDatabaseService.getUserByPin(pin, restaurantId);
    if (userRow == null) {
      debugPrint('PIN not found in local DB');
      return false;
    }

    final role = (userRow['role'] as String? ?? '').toUpperCase();
    if (role != 'CASHIER') {
      debugPrint('Role $role cannot use local auth — requires online login');
      return false;
    }

    _currentRestaurantId = restaurantId;
    _currentRestaurantSlug = restaurantSlug;
    _currentUser = User(
      id: userRow['id'] as String? ?? '',
      name: userRow['name'] as String? ?? '',
      username: userRow['username'] as String? ?? '',
      pin: pin,
      role: role,
      phone: '',
      restaurantId: restaurantId,
      isActive: (userRow['is_active'] as int? ?? 1) == 1,
      createdAt: DateTime.now(),
    );

    await _persistSession();
    debugPrint('Local login successful: ${_currentUser!.name}');
    return true;
  }

  // ─── Set from SecureStorage credential (offline admin/cashier) ────────────

  /// Called when [SecureCredentialsStore.verifyPin] succeeds so the rest of
  /// the app can read the current user without querying the network.
  static Future<void> setFromSecureCredential(OfflineCredential cred) async {
    _currentRestaurantId   = cred.restaurantId;
    _currentRestaurantSlug = cred.restaurantSlug;
    _currentUser = User(
      id:           cred.userId,
      name:         cred.name,
      username:     cred.username,
      pin:          '',
      role:         cred.role,
      phone:        '',
      restaurantId: cred.restaurantId,
      isActive:     true,
      createdAt:    DateTime.now(),
    );
    await _persistSession();
    debugPrint('Local auth set from secure credential: ${cred.name} (${cred.role})');
  }

  // ─── Logout ────────────────────────────────────────────────

  static Future<void> logout() async {
    _currentUser = null;
    _currentRestaurantId = null;
    _currentRestaurantSlug = null;
    final prefs = await SharedPreferences.getInstance();
    await _clearPersistedSession(prefs);
    debugPrint('Local auth logged out');
  }

  // ─── Persist helpers ───────────────────────────────────────

  static Future<void> _persistSession() async {
    try {
      if (_currentUser == null || _currentRestaurantId == null) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kUser, jsonEncode(_currentUser!.toJson()));
      await prefs.setString(_kRestaurantId, _currentRestaurantId!);
      if (_currentRestaurantSlug != null) {
        await prefs.setString(_kRestaurantSlug, _currentRestaurantSlug!);
      }
      await prefs.setInt(_kLoginTime, DateTime.now().millisecondsSinceEpoch);
    } catch (e) {
      debugPrint('Failed to persist local session: $e');
    }
  }

  static Future<void> _clearPersistedSession(SharedPreferences prefs) async {
    await prefs.remove(_kUser);
    await prefs.remove(_kRestaurantId);
    await prefs.remove(_kRestaurantSlug);
    await prefs.remove(_kLoginTime);
  }
}

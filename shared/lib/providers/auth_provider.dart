import 'dart:async';
import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/user_model.dart';
import 'package:quickserve_shared/services/api_service.dart';
import 'package:quickserve_shared/services/auth_storage.dart';
import 'package:quickserve_shared/services/offline_storage_service.dart';
import 'package:quickserve_shared/utils/url_helper.dart';

class AuthProvider extends ChangeNotifier {
  final ApiService _apiService;
  User? _currentUser;
  bool _isLoading = false;
  String? _error;
  String? _errorCode;
  bool _isOfflineMode = false;

  AuthProvider(this._apiService) {
    _checkAutoLogin();
  }

  ApiService get apiService => _apiService;
  User? get currentUser => _currentUser;
  bool get isLoading => _isLoading;
  String? get error => _error;
  String? get errorCode => _errorCode;
  bool get isLoggedIn => _currentUser != null;
  bool get isOfflineMode => _isOfflineMode;

  Future<void> _checkAutoLogin() async {
    final token = await AuthStorage.getToken();
    final user = await AuthStorage.getUser();
    final isValid = await AuthStorage.isTokenValid();

    if (token != null && user != null && isValid) {
      // Case-insensitive role check — DB stores 'CASHIER', token may vary
      final role = user.role.toUpperCase();
      if (role == 'CASHIER') {
        _currentUser = user;
        _apiService.setToken(token);
        final slug = await AuthStorage.getSlug();
        if (slug != null) UrlHelper.setRestaurantSlug(slug);
        notifyListeners();
      } else {
        // Admin/Manager always re-auth online
        await AuthStorage.clearAuth();
      }
    }
  }

  Future<bool> login(String pin,
      {String? username, String? appType, String? restaurantSlug}) async {
    _isLoading = true;
    _error = null;
    _errorCode = null;
    notifyListeners();

    // FOR ADMIN: ALWAYS require internet
    if (appType == 'admin') {
      try {
        final result = await _apiService.login(
          pin,
          username: username,
          appType: appType,
          restaurantSlug: restaurantSlug,
        );
        if (result != null &&
            result.token.isNotEmpty &&
            result.user.id.isNotEmpty) {
          _currentUser = result.user;
          _apiService.setToken(result.token);
          if (restaurantSlug != null)
            UrlHelper.setRestaurantSlug(restaurantSlug);
          await AuthStorage.saveAuth(result.token, result.user,
              slug: restaurantSlug);
          _isOfflineMode = false;

          // ✅ After admin login, sync ALL cashiers to offline storage
          if (restaurantSlug != null) {
            await _syncAllCashiersToOffline(restaurantSlug);
            await _saveSelectedRestaurant(restaurantSlug);
          }

          notifyListeners();
          return true;
        } else {
          _error = 'الرقم السري غير صحيح';
        }
      } catch (e) {
        _error = 'لا يوجد اتصال بالإنترنت. الأدمن يحتاج اتصال للدخول.';
        _errorCode = 'OFFLINE_ADMIN';
      }
      _isLoading = false;
      notifyListeners();
      return false;
    }

    // FOR CASHIER: Try online first, then fallback to offline
    try {
      final result = await _apiService.login(
        pin,
        username: username,
        appType: appType,
        restaurantSlug: restaurantSlug,
      );
      if (result != null &&
          result.token.isNotEmpty &&
          result.user.id.isNotEmpty) {
        _currentUser = result.user;
        _apiService.setToken(result.token);
        if (restaurantSlug != null) UrlHelper.setRestaurantSlug(restaurantSlug);
        await AuthStorage.saveAuth(result.token, result.user,
            slug: restaurantSlug);
        _isOfflineMode = false;

        // ✅ Sync offline users data for future offline login
        unawaited(_syncOfflineUsers(restaurantSlug));
        // ✅ Also save selected restaurant
        if (restaurantSlug != null) {
          unawaited(_saveSelectedRestaurant(restaurantSlug));
        }

        notifyListeners();
        return true;
      } else {
        _error = 'الرقم السري غير صحيح';
      }
    } catch (e) {
      final errStr = e.toString();
      final isConnectionError = errStr.contains('SocketException') ||
          errStr.contains('Connection refused') ||
          errStr.contains('HttpException') ||
          errStr.contains('HandshakeException') ||
          errStr.contains('No address');

      if (isConnectionError) {
        // Try offline login - resolve restaurant ID from slug
        String? restaurantId;
        if (restaurantSlug != null) {
          restaurantId =
              await OfflineStorageService.getRestaurantIdBySlug(restaurantSlug);
        }

        if (restaurantId != null) {
          final offlineUser =
              await OfflineStorageService.getUserByPin(pin, restaurantId);

          if (offlineUser != null) {
            _currentUser = User(
              id: offlineUser['user_id'] ?? '',
              name: offlineUser['name'] ?? '',
              username: offlineUser['username'] ?? '',
              pin: offlineUser['pin'] ?? '',
              role: offlineUser['role'] ?? 'cashier',
              phone: '',
              restaurantId: offlineUser['restaurant_id'] ?? '',
              isActive: (offlineUser['is_active'] ?? 1) == 1,
              createdAt: DateTime.now(),
            );
            _isOfflineMode = true;
            notifyListeners();
            return true;
          } else {
            _error = 'الرقم السري غير صحيح للبيانات المحلية';
          }
        } else {
          _error =
              'لا يوجد اتصال بالإنترنت والبيانات المحلية غير متوفرة. الرجاء تسجيل الدخول أولاً عبر الإنترنت.';
        }
      } else {
        _error = errStr;
      }
    }

    _isLoading = false;
    notifyListeners();
    return false;
  }

  Future<void> _syncAllCashiersToOffline(String restaurantSlug) async {
    try {
      final result = await _apiService.getCashiersForOffline();
      if (result.isNotEmpty) {
        final restaurantId = result.first['restaurantId'] as String? ?? '';
        await OfflineStorageService.saveOfflineUsers(result, restaurantId);
        // Save slug -> id mapping
        if (restaurantId.isNotEmpty) {
          await OfflineStorageService.saveSelectedRestaurant({
            'id': restaurantId,
            'slug': restaurantSlug,
            'name': '',
            'nameAr': '',
            'isActive': true,
          });
        }
      }
    } catch (e) {
      // Silent fail - offline sync is best-effort
    }
  }

  Future<void> _syncOfflineUsers(String? restaurantSlug) async {
    try {
      final result = await _apiService.getCashiersForOffline();
      if (result.isNotEmpty) {
        final restaurantId = result.first['restaurantId'] as String? ?? '';
        await OfflineStorageService.saveOfflineUsers(result, restaurantId);
      }
    } catch (e) {
      // Silent fail - offline sync is best-effort
    }
  }

  Future<void> _saveSelectedRestaurant(String slug) async {
    try {
      final restaurant = await _apiService.getRestaurantBySlug(slug);
      if (restaurant != null) {
        await OfflineStorageService.saveSelectedRestaurant({
          'id': restaurant.id,
          'slug': restaurant.slug ?? slug,
          'name': restaurant.name,
          'nameAr': restaurant.nameAr,
          'isActive': restaurant.isActive,
        });
      }
    } catch (e) {
      // Silent fail - best effort
    }
  }

  Future<void> logout() async {
    await AuthStorage.clearAuth();
    _apiService.clearToken();
    _currentUser = null;
    _error = null;
    _errorCode = null;
    _isOfflineMode = false;
    notifyListeners();
  }
}

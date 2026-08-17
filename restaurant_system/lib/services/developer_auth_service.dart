import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'restaurant_api_service.dart';
import 'package:quickserve_shared/utils/log.dart';

class DeveloperAuthService extends ChangeNotifier {
  static const _kAuthKey = 'dev_auth';
  static const _kAuthTimeKey = 'dev_auth_time';
  static const _kSessionDuration = Duration(hours: 1);
  static const _kInactivityTimeout = Duration(minutes: 30);

  bool _isAuthenticated = false;
  DateTime? _authTime;
  Timer? _inactivityTimer;
  RestaurantApiService? _api;

  bool get isAuthenticated => _isAuthenticated && !_isSessionExpired;

  bool get _isSessionExpired {
    if (_authTime == null) return true;
    return DateTime.now().difference(_authTime!) > _kSessionDuration;
  }

  Duration? get remainingSessionTime {
    if (_authTime == null) return null;
    final remaining = _kSessionDuration - DateTime.now().difference(_authTime!);
    return remaining.isNegative ? Duration.zero : remaining;
  }

  void setApi(RestaurantApiService api) {
    _api = api;
  }

  Future<void> checkExistingSession() async {
    final prefs = await SharedPreferences.getInstance();
    final hasSession = prefs.getBool(_kAuthKey) ?? false;
    final savedTime = prefs.getString(_kAuthTimeKey);

    if (hasSession && savedTime != null) {
      _authTime = DateTime.parse(savedTime);
      if (!_isSessionExpired) {
        _isAuthenticated = true;
        _resetInactivityTimer();
        Log.d('DeveloperAuth', 'DeveloperAuthService: restored valid session');
      } else {
        await _clearAuthState();
        Log.d('DeveloperAuth', 'DeveloperAuthService: session expired');
      }
    }
    notifyListeners();
  }

  Future<bool> authenticate(String password) async {
    if (_api == null) {
      Log.d('DeveloperAuth', 'DeveloperAuthService: API not set');
      return false;
    }

    final isValid = await _verifyPassword(password);
    if (isValid) {
      _isAuthenticated = true;
      _authTime = DateTime.now();
      await _saveAuthState();
      _resetInactivityTimer();
      notifyListeners();
      Log.d('DeveloperAuth', 'DeveloperAuthService: authenticated');
      return true;
    }

    Log.e('DeveloperAuth', 'DeveloperAuthService: authentication failed');
    return false;
  }

  void logout() {
    _isAuthenticated = false;
    _authTime = null;
    _inactivityTimer?.cancel();
    _inactivityTimer = null;
    notifyListeners();
    _clearAuthState();
    Log.d('DeveloperAuth', 'DeveloperAuthService: logged out');
  }

  void onUserActivity() {
    if (_isAuthenticated) {
      _resetInactivityTimer();
    }
  }

  void _resetInactivityTimer() {
    _inactivityTimer?.cancel();
    _inactivityTimer = Timer(_kInactivityTimeout, () {
      if (_isAuthenticated) {
        Log.d('DeveloperAuth', 'DeveloperAuthService: inactivity timeout');
        logout();
      }
    });
  }

  Future<void> _saveAuthState() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAuthKey, true);
    await prefs.setString(_kAuthTimeKey, _authTime!.toIso8601String());
  }

  Future<void> _clearAuthState() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kAuthKey);
    await prefs.remove(_kAuthTimeKey);
  }

  Future<bool> _verifyPassword(String password) async {
    try {
      final response = await _api!.developerVerify(password);
      return response;
    } catch (e) {
      Log.e('DeveloperAuth', 'DeveloperAuthService: verify error: $e');
      return false;
    }
  }

  @override
  void dispose() {
    _inactivityTimer?.cancel();
    super.dispose();
  }
}

import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/user_model.dart';
import 'package:quickserve_shared/services/api_service.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';

/// Local-first auth provider.
/// Authenticates users against the local SQLite database — no server needed.
/// The [ApiService] parameter is kept for backward compatibility but is only
/// used if a web-orders server is configured (optional).
class AuthProvider extends ChangeNotifier {
  final ApiService? _apiService;
  User? _currentUser;
  bool _isLoading = false;
  String? _error;
  String? _errorCode;
  bool _isOfflineMode = false;

  AuthProvider([this._apiService]);

  ApiService? get apiService => _apiService;
  User? get currentUser => _currentUser;
  bool get isLoading => _isLoading;
  String? get error => _error;
  String? get errorCode => _errorCode;
  bool get isLoggedIn => _currentUser != null;
  bool get isOfflineMode => _isOfflineMode;

  /// Authenticate [pin] against the local SQLite user table.
  ///
  /// [appType] — pass `'admin'` to restrict to ADMIN/MANAGER roles only.
  /// Other named parameters are accepted but ignored (backward compatibility).
  Future<bool> login(
    String pin, {
    String? username,
    String? appType,
    String? restaurantSlug,
  }) async {
    _isLoading = true;
    _error = null;
    _errorCode = null;
    notifyListeners();

    try {
      String? requiredRole;
      if (appType == 'admin') requiredRole = null; // will check below

      final userRow = await OfflineDatabaseService.findUserByPin(pin);

      if (userRow == null) {
        _error = 'الرقم السري غير صحيح';
        _isLoading = false;
        notifyListeners();
        return false;
      }

      final role = (userRow['role'] as String? ?? '').toUpperCase();
      final isAdmin = role == 'ADMIN' || role == 'MANAGER';

      // If an admin login was requested but the PIN belongs to a cashier,
      // try to find an admin user with the same PIN.
      if (appType == 'admin' && !isAdmin) {
        final adminRow = await OfflineDatabaseService.findUserByPin(
            pin, requiredRole: 'ADMIN');
        if (adminRow == null) {
          _error = 'هذا الرقم السري مخصص للكاشير فقط';
          _isLoading = false;
          notifyListeners();
          return false;
        }
        _currentUser = _rowToUser(adminRow);
      } else {
        _currentUser = _rowToUser(userRow);
      }

      _isOfflineMode = false;
      _isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      _error = e.toString();
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Sets the current user directly (called after local auth succeeds).
  void setCurrentUser(User user) {
    _currentUser = user;
    _error = null;
    _errorCode = null;
    _isOfflineMode = false;
    notifyListeners();
  }

  Future<void> logout() async {
    _currentUser = null;
    _error = null;
    _errorCode = null;
    _isOfflineMode = false;
    notifyListeners();
  }

  static User _rowToUser(Map<String, dynamic> row) {
    return User(
      id: row['id'] as String? ?? '',
      name: row['name'] as String? ?? '',
      username: row['username'] as String? ?? '',
      pin: '',
      role: row['role'] as String? ?? '',
      phone: row['phone'] as String? ?? '',
      restaurantId: row['restaurant_id'] as String? ?? '',
      branchId: row['branch_id'] as String?,
      isActive: (row['is_active'] as int? ?? 1) == 1,
      createdAt: DateTime.now(),
    );
  }
}

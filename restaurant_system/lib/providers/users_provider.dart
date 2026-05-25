import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/user_model.dart';
import 'package:quickserve_shared/services/api_service.dart';
import '../services/local_database.dart';

class UsersProvider extends ChangeNotifier {
  final ApiService _apiService;
  List<User> _users = [];
  bool _isLoading = false;
  String? _error;

  UsersProvider(this._apiService);

  List<User> get users => List.unmodifiable(_users);
  bool get isLoading => _isLoading;
  String? get error => _error;

  Future<String?> _resolveRestaurantId() => LocalDatabase.resolveRestaurantId();

  /// Map a local SQLite row from the "user" table to a [User] object.
  static User _rowToUser(Map<String, dynamic> row) {
    return User(
      id: row['id'] as String? ?? '',
      name: row['name'] as String? ?? '',
      username: row['username'] as String? ?? '',
      pin: row['pin'] as String? ?? '',
      role: row['role'] as String? ?? '',
      phone: row['phone'] as String? ?? '',
      restaurantId: row['restaurant_id'] as String? ?? '',
      branchId: row['branch_id'] as String?,
      isActive: (row['is_active'] as int? ?? 1) == 1,
      createdAt: DateTime.now(),
    );
  }

  Future<void> loadUsers() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    // Load from local DB first so the list appears immediately offline.
    final restaurantId = await _resolveRestaurantId();
    if (restaurantId != null) {
      try {
        final rows = await LocalDatabase.getLocalUsers(restaurantId);
        if (rows.isNotEmpty) {
          _users = rows.map(_rowToUser).toList();
          _isLoading = false;
          notifyListeners();
        }
      } catch (_) {}
    }

    // Background refresh from server (silently falls back to local data if offline).
    try {
      final serverUsers = await _apiService.getUsers();
      if (restaurantId != null) {
        for (final user in serverUsers) {
          await LocalDatabase.saveUser(user.toJson(), restaurantId);
        }
      }
      _users = serverUsers;
    } catch (e) {
      _error = e.toString();
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<User?> createUser(Map<String, dynamic> data) async {
    try {
      final user = await _apiService.createUser(data);
      if (user != null) {
        _users.add(user);
        notifyListeners();
        // Persist to local DB so user is visible offline immediately.
        final restaurantId = await _resolveRestaurantId();
        if (restaurantId != null) {
          await LocalDatabase.saveUser(user.toJson(), restaurantId);
        }
        return user;
      }
    } catch (e) {
      _error = e.toString();
    }
    return null;
  }

  Future<bool> updateUser(String id, Map<String, dynamic> data) async {
    try {
      final user = await _apiService.updateUser(id, data);
      if (user != null) {
        final index = _users.indexWhere((u) => u.id == id);
        if (index != -1) {
          _users[index] = user;
          notifyListeners();
        }
        // Keep local DB in sync.
        final restaurantId = await _resolveRestaurantId();
        if (restaurantId != null) {
          await LocalDatabase.saveUser(user.toJson(), restaurantId);
        }
        return true;
      }
    } catch (e) {
      _error = e.toString();
    }
    return false;
  }

  Future<bool> deleteUser(String id) async {
    try {
      final success = await _apiService.deleteUser(id);
      if (success) {
        _users.removeWhere((u) => u.id == id);
        notifyListeners();
        await LocalDatabase.deleteLocalUser(id);
        return true;
      }
    } catch (e) {
      _error = e.toString();
    }
    return false;
  }

  Future<bool> resetUserPin(String userId, String newPin) async {
    try {
      final success = await _apiService.resetUserPin(userId, newPin);
      if (success) {
        await loadUsers();
      }
      return success;
    } catch (e) {
      _error = e.toString();
      return false;
    }
  }
}

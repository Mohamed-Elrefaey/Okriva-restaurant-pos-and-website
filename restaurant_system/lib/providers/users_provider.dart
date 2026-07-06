import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/user_model.dart';
import '../services/local_database.dart';
import '../services/restaurant_api_service.dart';

class UsersProvider extends ChangeNotifier {
  final RestaurantApiService _api;
  List<User> _users = [];
  bool _isLoading = false;
  String? _error;

  UsersProvider(this._api);

  List<User> get users => List.unmodifiable(_users);
  bool get isLoading => _isLoading;
  String? get error => _error;

  Future<void> loadUsers() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      _users = await _api.getUsers();
      // Sync server data to local cache for offline resilience
      await _syncToLocalCache();
    } catch (e) {
      _error = e.toString();
    }
    _isLoading = false;
    notifyListeners();
  }

  /// Fetches users WITH PINs from server and replaces local cache entirely.
  Future<void> _syncToLocalCache() async {
    await LocalDatabase.syncUsersFromServer(_api);
  }

  Future<User?> createUser(Map<String, dynamic> data) async {
    try {
      final user = await _api.createUser(data);
      if (user != null) {
        _users.add(user);
        await _syncToLocalCache();
        notifyListeners();
      }
      return user;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<bool> updateUser(String id, Map<String, dynamic> data) async {
    try {
      final user = await _api.updateUser(id, data);
      if (user != null) {
        final idx = _users.indexWhere((u) => u.id == id);
        if (idx != -1) {
          _users[idx] = user;
        }
        await _syncToLocalCache();
        notifyListeners();
      }
      return user != null;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<bool> deleteUser(String id) async {
    _error = null;
    try {
      final success = await _api.deleteUser(id);
      if (success) {
        _users.removeWhere((u) => u.id == id);
        await _syncToLocalCache();
        notifyListeners();
      }
      return success;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<bool> resetUserPin(String userId, String newPin) async {
    return updateUser(userId, {'pin': newPin});
  }

  Future<void> syncFromServer() async {
    await loadUsers();
  }
}

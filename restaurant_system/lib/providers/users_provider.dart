import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/user_model.dart';
import 'package:quickserve_shared/services/api_service.dart';

class UsersProvider extends ChangeNotifier {
  final ApiService _apiService;
  List<User> _users = [];
  bool _isLoading = false;
  String? _error;

  UsersProvider(this._apiService);

  List<User> get users => List.unmodifiable(_users);
  bool get isLoading => _isLoading;
  String? get error => _error;

  Future<void> loadUsers() async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _users = await _apiService.getUsers();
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

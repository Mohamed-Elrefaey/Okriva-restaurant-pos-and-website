import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/user_model.dart';
import 'package:quickserve_shared/services/api_service.dart';
import '../services/local_database.dart';

/// Local-first user management provider.
/// All CRUD operations go directly to local SQLite — no server needed.
class UsersProvider extends ChangeNotifier {
  // ApiService kept for backward-compatibility with widget tree but not used.
  final ApiService? _apiService;
  List<User> _users = [];
  bool _isLoading = false;
  String? _error;

  UsersProvider([this._apiService]);

  List<User> get users => List.unmodifiable(_users);
  bool get isLoading => _isLoading;
  String? get error => _error;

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

  Future<void> loadUsers() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final restaurantId = await LocalDatabase.resolveRestaurantId();
      if (restaurantId != null) {
        final rows = await LocalDatabase.getLocalUsers(restaurantId);
        _users = rows.map(_rowToUser).toList();
      } else {
        _users = [];
      }
    } catch (e) {
      _error = e.toString();
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<User?> createUser(Map<String, dynamic> data) async {
    try {
      final restaurantId = await LocalDatabase.resolveRestaurantId() ?? '';
      final pin = data['pin'] as String? ?? data['newPin'] as String? ?? '';
      if (pin.isEmpty) {
        _error = 'الرقم السري مطلوب';
        notifyListeners();
        return null;
      }

      await LocalDatabase.createLocalUser(
        id: data['id'] as String? ?? _genId(),
        name: data['name'] as String? ?? '',
        role: data['role'] as String? ?? 'CASHIER',
        pin: pin,
        branchId: data['branchId'] as String?,
        phone: data['phone'] as String?,
        restaurantId: restaurantId,
      );
      await loadUsers();
      return _users.isNotEmpty ? _users.last : null;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<bool> updateUser(String id, Map<String, dynamic> data) async {
    try {
      final fields = <String, dynamic>{};
      if (data['name'] != null) fields['name'] = data['name'];
      if (data['role'] != null) fields['role'] = data['role'];
      if (data['phone'] != null) fields['phone'] = data['phone'];
      if (data['branchId'] != null) fields['branch_id'] = data['branchId'];
      if (data['isActive'] != null) fields['is_active'] = (data['isActive'] as bool) ? 1 : 0;

      if (fields.isNotEmpty) {
        await LocalDatabase.updateLocalUserData(id, fields);
      }

      // Handle PIN change separately (needs bcrypt)
      final newPin = data['newPin'] as String? ?? data['pin'] as String?;
      if (newPin != null && newPin.isNotEmpty) {
        await LocalDatabase.updateLocalUserPin(id, newPin);
      }

      await loadUsers();
      return true;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<bool> deleteUser(String id) async {
    try {
      await LocalDatabase.deleteLocalUser(id);
      _users.removeWhere((u) => u.id == id);
      notifyListeners();
      return true;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<bool> resetUserPin(String userId, String newPin) async {
    try {
      await LocalDatabase.updateLocalUserPin(userId, newPin);
      return true;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  String _genId() =>
      DateTime.now().millisecondsSinceEpoch.toString() +
      (users.length).toString();
}

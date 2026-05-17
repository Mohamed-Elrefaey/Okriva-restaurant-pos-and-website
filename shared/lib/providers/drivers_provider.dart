import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/driver_model.dart';
import 'package:quickserve_shared/services/api_service.dart';

class DriversProvider extends ChangeNotifier {
  final ApiService _api;
  List<Driver> _drivers = [];
  bool _isLoading = false;
  String? _error;
  String? _branchId;

  DriversProvider(this._api);

  List<Driver> get drivers => _drivers;
  bool get isLoading => _isLoading;
  String? get error => _error;

  Future<void> loadForBranch(String branchId, {bool? isActive}) async {
    _branchId = branchId;
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _drivers = await _api.getBranchDrivers(branchId, isActive: isActive);
    } catch (e) {
      _error = e.toString();
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<Driver?> create(String name, String phone) async {
    if (_branchId == null) return null;
    try {
      final driver = await _api.createBranchDriver(_branchId!, name, phone);
      _drivers.add(driver);
      notifyListeners();
      return driver;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<Driver?> update(String driverId, {String? name, String? phone, bool? isActive}) async {
    if (_branchId == null) return null;
    try {
      final driver = await _api.updateBranchDriver(_branchId!, driverId, name: name, phone: phone, isActive: isActive);
      final idx = _drivers.indexWhere((d) => d.id == driverId);
      if (idx != -1) _drivers[idx] = driver;
      notifyListeners();
      return driver;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<bool> delete(String driverId) async {
    if (_branchId == null) return false;
    try {
      await _api.deleteBranchDriver(_branchId!, driverId);
      _drivers.removeWhere((d) => d.id == driverId);
      notifyListeners();
      return true;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<Map<String, dynamic>> forceDelete(String driverId) async {
    if (_branchId == null) throw Exception('No branch selected');
    final result = await _api.forceDeleteBranchDriver(_branchId!, driverId);
    _drivers.removeWhere((d) => d.id == driverId);
    notifyListeners();
    return result;
  }
}

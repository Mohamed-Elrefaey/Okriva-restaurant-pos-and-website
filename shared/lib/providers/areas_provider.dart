import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/services/api_service.dart';

class AreasProvider extends ChangeNotifier {
  final ApiService _api;
  List<Area> _areas = [];
  bool _isLoading = false;
  String? _error;
  String? _branchId;

  AreasProvider(this._api);

  List<Area> get areas => _areas;
  bool get isLoading => _isLoading;
  String? get error => _error;

  Future<void> loadForBranch(String branchId) async {
    _branchId = branchId;
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _areas = await _api.getBranchAreas(branchId);
    } catch (e) {
      _error = e.toString();
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<Area?> create(Map<String, dynamic> data) async {
    if (_branchId == null) return null;
    try {
      final area = await _api.createBranchArea(_branchId!, data);
      _areas.add(area);
      notifyListeners();
      return area;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<Area?> update(String areaId, Map<String, dynamic> data) async {
    if (_branchId == null) return null;
    try {
      final area = await _api.updateBranchArea(_branchId!, areaId, data);
      final idx = _areas.indexWhere((a) => a.id == areaId);
      if (idx != -1) _areas[idx] = area;
      notifyListeners();
      return area;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<bool> delete(String areaId) async {
    if (_branchId == null) return false;
    try {
      await _api.deleteBranchArea(_branchId!, areaId);
      _areas.removeWhere((a) => a.id == areaId);
      notifyListeners();
      return true;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<Map<String, dynamic>> forceDelete(String areaId) async {
    if (_branchId == null) throw Exception('No branch selected');
    final result = await _api.forceDeleteBranchArea(_branchId!, areaId);
    _areas.removeWhere((a) => a.id == areaId);
    notifyListeners();
    return result;
  }
}

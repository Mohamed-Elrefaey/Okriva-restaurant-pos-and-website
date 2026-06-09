import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/services/api_service.dart';

class AreasProvider extends ChangeNotifier {
  final ApiService _api;
  List<Area> _areas = [];
  bool _isLoading = false;
  String? _error;

  AreasProvider(this._api);

  List<Area> get areas => _areas;
  bool get isLoading => _isLoading;
  String? get error => _error;

  Future<void> loadAreas() async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _areas = await _api.getAreas();
    } catch (e) {
      _error = e.toString();
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<Area?> create(Map<String, dynamic> data) async {
    try {
      final area = await _api.createArea(data);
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
    try {
      final area = await _api.updateArea(areaId, data);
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
    try {
      await _api.deleteArea(areaId);
      _areas.removeWhere((a) => a.id == areaId);
      notifyListeners();
      return true;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }
}

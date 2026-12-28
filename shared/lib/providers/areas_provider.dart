import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/services/api_service.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import '../utils/log.dart';

class AreasProvider extends ChangeNotifier {
  final ApiService _api;
  List<Area> _areas = [];
  bool _isLoading = false;
  String? _error;

  AreasProvider(this._api);

  List<Area> get areas => _areas;
  bool get isLoading => _isLoading;
  String? get error => _error;

  Future<String?> _resolveRestaurantId() async {
    final slug =
        await OfflineDatabaseService.getPreference('last_restaurant_slug');
    if (slug != null) {
      final restaurant = await OfflineDatabaseService.getRestaurant(slug);
      if (restaurant != null) return restaurant['id'] as String?;
    }
    try {
      final db = await OfflineDatabaseService.database;
      final rows = await db.query('restaurant', limit: 1);
      if (rows.isNotEmpty) return rows.first['id'] as String?;
    } catch (e) {
      Log.w('Areas', '_resolveRestaurantId failed', e);
    }
    return null;
  }

  Area _areaFromRow(Map<String, dynamic> row) => Area.fromJson({
        'id': row['id'],
        'name': row['name'],
        'nameAr': row['name_ar'],
        'deliveryFee': row['delivery_fee'],
        'minOrder': row['min_order'],
        'estimatedTime': row['estimated_time'],
        'isActive': row['is_active'] == 1,
      });

  Future<void> _loadFromLocalCache() async {
    final rid = await _resolveRestaurantId();
    if (rid == null) {
      Log.d('Areas', 'AreasProvider: cannot load from cache — no restaurantId');
      return;
    }
    final rows = await OfflineDatabaseService.getAllAreas(rid);
    _areas = rows.map(_areaFromRow).toList();
    Log.d('Areas',
        'AreasProvider: loaded ${_areas.length} areas from local cache');
  }

  Future<void> loadAreas() async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _areas = await _api.getAreas();
    } catch (e) {
      Log.e('Areas',
          'AreasProvider: loadAreas server failed ($e) — using local cache');
      try {
        await _loadFromLocalCache();
      } catch (e2) {
        _error = e2.toString();
      }
    }
    _isLoading = false;
    notifyListeners();
  }

  /// Creates an area. Tries the server first; if that fails (offline, server
  /// down), the area is created locally so the admin isn't blocked — it'll
  /// sync up next time the server sync runs.
  Future<Area?> create(Map<String, dynamic> data) async {
    try {
      final area = await _api.createArea(data);
      _areas.add(area);
      notifyListeners();
      return area;
    } catch (e) {
      Log.e(
          'Areas', 'AreasProvider: create server failed ($e) — saving locally');
      try {
        final rid = await _resolveRestaurantId() ?? '';
        final id = 'local-${DateTime.now().microsecondsSinceEpoch}';
        await OfflineDatabaseService.upsertArea({
          'id': id,
          ...data,
        }, rid);
        final area = Area.fromJson({'id': id, ...data});
        _areas.add(area);
        notifyListeners();
        return area;
      } catch (e2) {
        _error = e2.toString();
        notifyListeners();
        return null;
      }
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
      Log.e(
          'Areas', 'AreasProvider: update server failed ($e) — saving locally');
      try {
        final rid = await _resolveRestaurantId() ?? '';
        final idx = _areas.indexWhere((a) => a.id == areaId);
        final current = idx != -1 ? _areas[idx] : null;
        await OfflineDatabaseService.upsertArea({
          'id': areaId,
          'name': data['name'] ?? current?.name,
          'nameAr': data['nameAr'] ?? current?.nameAr,
          'deliveryFee': data['deliveryFee'] ?? current?.deliveryFee,
          'minOrder': data['minOrder'] ?? current?.minOrder,
          'estimatedTime': data['estimatedTime'] ?? current?.estimatedTime,
          'isActive': data['isActive'] ?? current?.isActive,
        }, rid);
        final area = Area.fromJson({
          'id': areaId,
          'name': data['name'] ?? current?.name,
          'nameAr': data['nameAr'] ?? current?.nameAr,
          'deliveryFee': data['deliveryFee'] ?? current?.deliveryFee,
          'minOrder': data['minOrder'] ?? current?.minOrder,
          'estimatedTime': data['estimatedTime'] ?? current?.estimatedTime,
          'isActive': data['isActive'] ?? current?.isActive,
        });
        if (idx != -1) _areas[idx] = area;
        notifyListeners();
        return area;
      } catch (e2) {
        _error = e2.toString();
        notifyListeners();
        return null;
      }
    }
  }

  Future<bool> delete(String areaId) async {
    try {
      await _api.deleteArea(areaId);
    } catch (e) {
      Log.e('Areas',
          'AreasProvider: delete server failed ($e) — deleting locally only');
    }
    try {
      await OfflineDatabaseService.deleteArea(areaId);
      _areas.removeWhere((a) => a.id == areaId);
      notifyListeners();
      return true;
    } catch (e2) {
      _error = e2.toString();
      notifyListeners();
      return false;
    }
  }
}

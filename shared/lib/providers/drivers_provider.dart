import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/driver_model.dart';
import 'package:quickserve_shared/services/api_service.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';

class DriversProvider extends ChangeNotifier {
  final ApiService _api;
  List<Driver> _drivers = [];
  bool _isLoading = false;
  String? _error;

  DriversProvider(this._api);

  List<Driver> get drivers => _drivers;
  bool get isLoading => _isLoading;
  String? get error => _error;

  Future<void> loadDrivers() async {
    if (_isLoading) return;
    _isLoading = true;
    _error = null;

    // Always load from local cache first (fast, works offline)
    await _loadFromLocalCache();
    _isLoading = false;
    notifyListeners();

    // Then try server for latest data in background
    try {
      final serverDrivers = await _api.getDrivers();
      if (serverDrivers.isNotEmpty) {
        _drivers = serverDrivers;
        final stats = await OfflineDatabaseService.getDriverStats('');
        for (int i = 0; i < _drivers.length; i++) {
          final d = _drivers[i];
          final s = stats[d.id];
          if (s != null) {
            _drivers[i] = Driver(
              id: d.id,
              restaurantId: d.restaurantId,
              name: d.name,
              phone: d.phone,
              isActive: d.isActive,
              totalDeliveries: s['totalDeliveries'] as int? ?? 0,
              totalCollected: (s['totalCollected'] as num?)?.toDouble() ?? 0,
              createdAt: d.createdAt,
              updatedAt: d.updatedAt,
            );
          }
        }
        await _syncToLocalCache();
        notifyListeners();
      }
    } catch (e) {
      debugPrint('DriversProvider: server refresh failed ($e) — using local cache');
    }
  }

  Future<void> _loadFromLocalCache() async {
    try {
      final rid = await _resolveRestaurantId();
      if (rid == null || rid.isEmpty) {
        debugPrint('DriversProvider: cannot load from cache — no restaurantId');
        return;
      }
      final rows = await OfflineDatabaseService.getDrivers(rid);
      if (rows.isEmpty) {
        debugPrint('DriversProvider: local cache is empty for restaurant $rid');
        return;
      }
      _drivers = rows.map((row) => Driver.fromJson({
        'id': row['id'],
        'restaurantId': row['restaurant_id'] ?? rid,
        'name': row['name'] ?? '',
        'nameAr': row['name_ar'] ?? row['name'] ?? '',
        'phone': row['phone'] ?? '',
        'isActive': (row['is_active'] as int?) == 1,
        'totalDeliveries': row['total_deliveries'] ?? 0,
        'totalCollected': (row['total_collected'] as num?)?.toDouble() ?? 0.0,
        'createdAt': DateTime.now().toIso8601String(),
        'updatedAt': DateTime.now().toIso8601String(),
      })).toList();
      debugPrint('DriversProvider: loaded ${_drivers.length} drivers from local cache');
    } catch (e) {
      debugPrint('DriversProvider: local cache load failed: $e');
    }
  }

  Future<void> _syncToLocalCache() async {
    try {
      final rid = await _resolveRestaurantId();
      if (rid == null || rid.isEmpty) {
        debugPrint('DriversProvider: cannot sync to cache — no restaurantId');
        return;
      }
      await OfflineDatabaseService.syncDrivers(
        _drivers.map((d) => d.toJson()).toList(), rid);
      debugPrint('DriversProvider: synced ${_drivers.length} drivers to local cache');
    } catch (e) {
      debugPrint('DriversProvider: cache sync failed: $e');
    }
  }

  Future<String?> _resolveRestaurantId() async {
    // Try slug preference first
    final slug = await OfflineDatabaseService.getPreference('last_restaurant_slug');
    if (slug != null) {
      final restaurant = await OfflineDatabaseService.getRestaurant(slug);
      if (restaurant != null) return restaurant['id'] as String?;
    }
    // Fallback: first restaurant in DB (standalone single-restaurant mode)
    try {
      final db = await OfflineDatabaseService.database;
      final rows = await db.query('restaurant', limit: 1);
      if (rows.isNotEmpty) return rows.first['id'] as String?;
    } catch (_) {}
    return null;
  }

  Future<void> addDriver(String name, String phone) async {
    try {
      final driver = await _api.createDriver(name, phone);
      _drivers.add(driver);
      // Update local cache
      await _syncToLocalCache();
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> updateDriver(
    String id, {
    String? name,
    String? phone,
    bool? isActive,
  }) async {
    try {
      final updated = await _api.updateDriver(id, name: name, phone: phone, isActive: isActive);
      final index = _drivers.indexWhere((d) => d.id == id);
      if (index != -1) {
        _drivers[index] = updated;
        // Update local cache
        await _syncToLocalCache();
        notifyListeners();
      }
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> deleteDriver(String id) async {
    try {
      await _api.deleteDriver(id);
      _drivers.removeWhere((d) => d.id == id);
      await OfflineDatabaseService.deleteDriver(id);
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }
}

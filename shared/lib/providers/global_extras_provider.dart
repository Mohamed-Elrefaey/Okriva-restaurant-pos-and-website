import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/global_extra_model.dart';
import 'package:quickserve_shared/services/api_service.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';

class GlobalExtrasProvider extends ChangeNotifier {
  final ApiService _apiService;
  List<GlobalExtra> _extras = [];
  bool _isLoading = false;
  String? _error;

  GlobalExtrasProvider(this._apiService);

  List<GlobalExtra> get extras => _extras;
  bool get isLoading => _isLoading;
  String? get error => _error;

  Future<void> loadExtras(String branchId) async {
    // Load from local SQLite first so the list appears immediately, even offline.
    List<Map<String, dynamic>> rows = [];
    try {
      final slug = await OfflineDatabaseService.getPreference('last_restaurant_slug');
      if (slug != null) {
        final restaurant = await OfflineDatabaseService.getRestaurant(slug);
        final restaurantId = restaurant?['id'] as String?;
        if (restaurantId != null) {
          rows = await OfflineDatabaseService.getAllGlobalExtras(restaurantId);
        }
      }
    } catch (_) {}

    if (rows.isNotEmpty) {
      _extras = rows.map((r) => GlobalExtra(
        id: r['id'] as String? ?? '',
        name: r['name'] as String? ?? '',
        nameAr: r['name_ar'] as String? ?? r['name'] as String? ?? '',
        price: (r['price'] as num?)?.toDouble() ?? 0,
        isActive: (r['is_active'] as int?) == 1,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      )).toList();
    }
    _isLoading = false;
    notifyListeners();

    // Background refresh from server.
    try {
      final fresh = await _apiService.getBranchExtras(branchId)
          .timeout(const Duration(seconds: 5));
      _extras = fresh;
    } catch (e) {
      _error = e.toString();
    }
    notifyListeners();
  }

  Future<void> addExtra({required String name, required String nameAr, required double price}) async {
    try {
      final newExtra = await _apiService.createGlobalExtra(name: name, nameAr: nameAr, price: price);
      _extras.add(newExtra);
      notifyListeners();
    } catch (e) {
      _error = e.toString();
    }
  }

  Future<void> updateExtra({required String id, String? name, String? nameAr, double? price, bool? isActive}) async {
    try {
      final updated = await _apiService.updateGlobalExtra(id: id, name: name, nameAr: nameAr, price: price, isActive: isActive);
      final index = _extras.indexWhere((e) => e.id == id);
      if (index != -1) {
        _extras[index] = updated;
        notifyListeners();
      }
    } catch (e) {
      _error = e.toString();
    }
  }

  Future<void> deleteExtra(String id) async {
    try {
      await _apiService.deleteGlobalExtra(id);
      _extras.removeWhere((e) => e.id == id);
      notifyListeners();
    } catch (e) {
      _error = e.toString();
    }
  }

  Future<Map<String, dynamic>> forceDelete(String branchId, String extraId) async {
    final result = await _apiService.forceDeleteBranchExtra(branchId, extraId);
    _extras.removeWhere((e) => e.id == extraId);
    notifyListeners();
    return result;
  }
}

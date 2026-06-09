import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/services/api_service.dart';

class CategoriesProvider extends ChangeNotifier {
  final ApiService _api;
  List<Category> _categories = [];
  bool _isLoading = false;
  String? _error;

  CategoriesProvider(this._api);

  List<Category> get categories => _categories;
  bool get isLoading => _isLoading;
  String? get error => _error;

  Future<void> loadForBranch(String branchId) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      _categories = await _api.getCategories();
    } catch (e) {
      _error = e.toString();
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<Category?> create(Map<String, dynamic> data) async {
    try {
      final cat = await _api.createCategory(data);
      _categories.add(cat);
      _categories.sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
      notifyListeners();
      return cat;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<Category?> update(String categoryId, Map<String, dynamic> data) async {
    try {
      final cat = await _api.updateCategory(categoryId, data);
      final idx = _categories.indexWhere((c) => c.id == categoryId);
      if (idx != -1) _categories[idx] = cat;
      notifyListeners();
      return cat;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<bool> delete(String categoryId) async {
    try {
      await _api.deleteCategory(categoryId);
      _categories.removeWhere((c) => c.id == categoryId);
      notifyListeners();
      return true;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<Map<String, dynamic>> forceDelete(String categoryId) async {
    final result = await _api.deleteCategory(categoryId);
    _categories.removeWhere((c) => c.id == categoryId);
    notifyListeners();
    return {'success': true};
  }
}

import 'package:flutter/material.dart';
import 'package:quickserve_shared/services/api_service.dart';

class BranchInfo {
  final String id;
  final String name;
  final String? nameAr;
  final String slug;
  final bool isMain;
  final bool acceptingWebOrders;
  final String? address;
  final String? phone;

  const BranchInfo({
    required this.id,
    required this.name,
    this.nameAr,
    required this.slug,
    this.isMain = false,
    this.acceptingWebOrders = true,
    this.address,
    this.phone,
  });

  factory BranchInfo.fromJson(Map<String, dynamic> json) {
    return BranchInfo(
      id: json['id'] as String,
      name: json['name'] as String,
      nameAr: json['nameAr'] as String?,
      slug: json['slug'] as String,
      isMain: json['isMain'] as bool? ?? false,
      acceptingWebOrders: json['acceptingWebOrders'] as bool? ?? true,
      address: json['address'] as String?,
      phone: json['phone'] as String?,
    );
  }

  String get displayName => nameAr ?? name;
}

class BranchProvider extends ChangeNotifier {
  String? _currentBranchId;
  String? _currentBranchSlug;
  String? _restaurantId;
  List<BranchInfo> _branches = [];
  bool _loading = false;

  String? get currentBranchId => _currentBranchId;
  String? get currentBranchSlug => _currentBranchSlug;
  String? get restaurantId => _restaurantId;
  List<BranchInfo> get branches => _branches;
  bool get loading => _loading;

  BranchInfo? get currentBranch => _currentBranchId == null
      ? null
      : _branches.firstWhere(
          (b) => b.id == _currentBranchId,
          orElse: () => _branches.isEmpty
              ? const BranchInfo(id: '', name: '', slug: '')
              : _branches.first,
        );

  bool get hasMultipleBranches => _branches.length > 1;

  void setFromLogin({
    required String branchId,
    required String branchSlug,
    required String restaurantId,
  }) {
    _currentBranchId = branchId;
    _currentBranchSlug = branchSlug;
    _restaurantId = restaurantId;
    notifyListeners();
  }

  Future<void> loadBranches(ApiService api) async {
    if (_restaurantId == null) return;
    _loading = true;
    notifyListeners();

    try {
      final list = await api.getBranchesForRestaurant(_currentBranchSlug ?? '');
      _branches = list.map((e) => BranchInfo.fromJson(e)).toList();
    } catch (_) {
      _branches = [];
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  void selectBranch(BranchInfo branch) {
    _currentBranchId = branch.id;
    _currentBranchSlug = branch.slug;
    notifyListeners();
  }

  void clear() {
    _currentBranchId = null;
    _currentBranchSlug = null;
    _restaurantId = null;
    _branches = [];
    notifyListeners();
  }

  void updateBranchWebOrders(String branchId, bool acceptingWebOrders) {
    final index = _branches.indexWhere((b) => b.id == branchId);
    if (index != -1) {
      final old = _branches[index];
      _branches[index] = BranchInfo(
        id: old.id,
        name: old.name,
        nameAr: old.nameAr,
        slug: old.slug,
        isMain: old.isMain,
        acceptingWebOrders: acceptingWebOrders,
        address: old.address,
        phone: old.phone,
      );
      notifyListeners();
    }
  }
}

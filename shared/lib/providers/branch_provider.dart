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
    // Handle both server JSON (bool) and local SQLite rows (int 0/1)
    bool parseBool(dynamic v) {
      if (v is bool) return v;
      if (v is int) return v == 1;
      return false;
    }
    return BranchInfo(
      id: (json['id'] ?? '') as String,
      name: (json['name'] ?? json['name_ar'] ?? '') as String,
      nameAr: (json['nameAr'] ?? json['name_ar']) as String?,
      slug: (json['slug'] ?? 'local') as String,
      isMain: parseBool(json['isMain'] ?? json['is_main']),
      acceptingWebOrders: parseBool(json['acceptingWebOrders'] ?? json['web_orders_enabled'] ?? true),
      address: (json['address']) as String?,
      phone: (json['phone']) as String?,
    );
  }

  /// Creates a [BranchInfo] from a local SQLite row (snake_case keys).
  factory BranchInfo.fromLocal(Map<String, dynamic> row) {
    return BranchInfo(
      id: row['id'] as String? ?? '',
      name: row['name_ar'] as String? ?? row['name'] as String? ?? '',
      nameAr: row['name_ar'] as String?,
      slug: row['slug'] as String? ?? 'local',
      isMain: (row['is_main'] as int? ?? 0) == 1,
      acceptingWebOrders: (row['web_orders_enabled'] as int? ?? 1) == 1,
      address: row['address'] as String?,
      phone: row['phone'] as String?,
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

  /// True when the admin selected the aggregate "الكل" (all branches) view.
  bool _isAllSelected = false;

  /// Per-branch online status (branchId → isOnline), refreshed by polling.
  final Map<String, bool> _onlineStatus = {};

  String? get currentBranchId => _currentBranchId;
  String? get currentBranchSlug => _currentBranchSlug;
  String? get restaurantId => _restaurantId;
  List<BranchInfo> get branches => _branches;
  bool get loading => _loading;

  /// Whether the aggregate "all branches" view is active.
  bool get isAllSelected => _isAllSelected;

  /// Returns the online status for [branchId] (defaults to false/unknown).
  bool isBranchOnline(String branchId) => _onlineStatus[branchId] ?? false;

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
    _isAllSelected = false;
    _currentBranchId = branch.id;
    _currentBranchSlug = branch.slug;
    notifyListeners();
  }

  /// Switches to the aggregate "all branches" view. Keeps [currentBranchId]
  /// pointing at the main branch so API calls that still need one branch work,
  /// but screens should check [isAllSelected] to aggregate instead.
  void selectAll() {
    if (_branches.length <= 1) return; // no aggregate for a single branch
    _isAllSelected = true;
    notifyListeners();
  }

  /// Updates per-branch online status from a polled status map.
  void updateOnlineStatuses(Map<String, bool> statuses) {
    var changed = false;
    statuses.forEach((id, online) {
      if (_onlineStatus[id] != online) {
        _onlineStatus[id] = online;
        changed = true;
      }
    });
    if (changed) notifyListeners();
  }

  /// Selects a branch by its id.
  void selectBranchById(String id) {
    final branch = _branches.firstWhere(
      (b) => b.id == id,
      orElse: () => _branches.isEmpty
          ? const BranchInfo(id: '', name: '', slug: '')
          : _branches.first,
    );
    if (branch.id.isNotEmpty) selectBranch(branch);
  }

  /// Loads branches from local SQLite rows (standalone/offline mode).
  void setFromLocalBranches(List<Map<String, dynamic>> rows) {
    _branches = rows.map((r) => BranchInfo.fromLocal(r)).toList();
    if (_branches.isNotEmpty && _currentBranchId == null) {
      final main = _branches.firstWhere(
        (b) => b.isMain,
        orElse: () => _branches.first,
      );
      _currentBranchId = main.id;
      _currentBranchSlug = main.slug;
      _restaurantId = rows.first['restaurant_id'] as String?;
    }
    notifyListeners();
  }

  void clear() {
    _currentBranchId = null;
    _currentBranchSlug = null;
    _restaurantId = null;
    _branches = [];
    _isAllSelected = false;
    _onlineStatus.clear();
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

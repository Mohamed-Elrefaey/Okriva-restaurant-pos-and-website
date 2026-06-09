import 'package:flutter/material.dart';

/// Minimal branch info — used by users_screen to display the branch name
/// for cashier accounts.  Kept for backward compatibility.
class BranchInfo {
  final String id;
  final String name;
  final String? nameAr;

  const BranchInfo({
    required this.id,
    required this.name,
    this.nameAr,
  });

  factory BranchInfo.fromJson(Map<String, dynamic> json) {
    return BranchInfo(
      id: (json['id'] ?? '') as String,
      name: (json['name'] ?? json['name_ar'] ?? '') as String,
      nameAr: (json['nameAr'] ?? json['name_ar']) as String?,
    );
  }

  String get displayName => nameAr ?? name;
}

/// Single-branch provider — the system has exactly ONE restaurant branch.
/// Once [setFromLogin] is called (by _initPos in main.dart), the branch ID
/// is set permanently for the lifetime of the app process.
class BranchProvider extends ChangeNotifier {
  String? _branchId;
  String? _restaurantId;

  /// The canonical branch ID. All consumers should read this.
  String? get currentBranchId => _branchId;
  String? get branchId => _branchId;
  String? get restaurantId => _restaurantId;

  /// Set once on first server login.  Subsequent calls are ignored so that
  /// _loadDataInBackground (which runs before login) does not override the
  /// correct value set by _initPos after login.
  void setFromLogin({
    required String branchId,
    required String restaurantId,
  }) {
    if (_branchId != null && _branchId!.isNotEmpty) return; // already set
    _branchId = branchId;
    _restaurantId = restaurantId;
    notifyListeners();
  }

  /// Legacy getter — returns null for single-branch system.
  /// Screens that use it (e.g. unpaid_orders_screen) display nothing, which
  /// is the correct behaviour when there is only one restaurant.
  BranchInfo? get currentBranch => null;

  /// Legacy getters — no-op for single-branch system.
  bool get isAllSelected => false;
  bool get hasMultipleBranches => false;

  void clear() {
    _branchId = null;
    _restaurantId = null;
    notifyListeners();
  }
}

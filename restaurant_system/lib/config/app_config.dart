class AppConfig {
  static const String devPassword = 'Asdfghjkl123@381672945';
}

class StorageKeys {
  static const setupComplete  = 'setup_complete_v1';
  static const restaurantId   = 'selected_restaurant_id';
  static const restaurantName = 'selected_restaurant_name';
  static const restaurantSlug = 'selected_restaurant_slug';
  static const branchId       = 'selected_branch_id';
  static const branchName     = 'selected_branch_name';
  static const branchSlug     = 'selected_branch_slug';
  static const mainBranchId   = 'main_branch_id';
}

class SecureKeys {
  static const offlineSessions = 'offline_sessions_v1';
}

/// Lightweight model passed between Phase 1 and Phase 2 screens.
class RestaurantOption {
  final String id;
  final String name;
  final String slug;
  const RestaurantOption({required this.id, required this.name, required this.slug});
}

class BranchOption {
  final String id;
  final String name;
  final String slug;
  final bool isMain;
  const BranchOption({
    required this.id,
    required this.name,
    required this.slug,
    required this.isMain,
  });
}

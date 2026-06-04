/// Initial sync is disabled in standalone mode.
/// All catalog data (products, categories, extras, areas) is stored locally
/// and managed through the Admin Panel without server dependency.
class InitialSyncService {
  static bool get isSyncing => false;

  static Future<bool> syncAllData(String restaurantSlug, String token) async {
    return true; // No-op: catalog is managed locally
  }
}

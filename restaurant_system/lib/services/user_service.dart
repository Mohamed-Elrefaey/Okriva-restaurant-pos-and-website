import 'connectivity_service.dart';
import 'local_database.dart';
import 'package:quickserve_shared/utils/log.dart';

/// Ensures the local SQLite user cache is an exact mirror of the server.
/// Server is source of truth; local is always replaced, never merged.
class UserService {
  /// Called on every app start (before login screen appears).
  /// If server is online, fetches ALL users and replaces local cache.
  /// Server is source of truth — local is always replaced, never merged.
  static Future<void> syncOnStartup(dynamic api) async {
    Log.d('User', 'UserService: syncOnStartup — checking server...');
    try {
      final online = await ConnectivityService.isOnline();
      if (!online) {
        Log.d(
          'User',
          'UserService: syncOnStartup — server offline, using local cache',
        );
        final count = await LocalDatabase.getLocalUsersCount();
        Log.d(
          'User',
          'UserService: syncOnStartup — $count cached users available',
        );
        return;
      }
      Log.d(
        'User',
        'UserService: syncOnStartup — server reachable, forcing full sync',
      );
      await LocalDatabase.syncUsersFromServer(api);
      final count = await LocalDatabase.getLocalUsersCount();
      Log.d(
        'User',
        'UserService: syncOnStartup — done, local cache has $count users',
      );
    } catch (e) {
      Log.e('User', 'UserService: syncOnStartup — error: $e');
    }
  }

  /// Checks whether the local user cache matches the server.
  /// Compares count + IDs only (fast, no full data comparison).
  /// Returns `true` if consistent, `false` if mismatch detected.
  /// Returns `true` if server is offline (can't verify).
  static Future<bool> isConsistentWithServer(dynamic api) async {
    try {
      if (!await ConnectivityService.isOnline()) return true;

      final serverUsers = await api.getCashiersForOffline();
      if (serverUsers is! List || serverUsers.isEmpty) {
        Log.d('User', 'UserService: no server users to compare against');
        return true;
      }

      final localCount = await LocalDatabase.getLocalUsersCount();
      if (serverUsers.length != localCount) {
        Log.d(
          'User',
          'UserService: COUNT MISMATCH — server=${serverUsers.length}, local=$localCount',
        );
        return false;
      }

      final serverIds = serverUsers.map((u) => u['id'] as String).toSet();
      final localIds = await LocalDatabase.getAllLocalUserIds();

      if (serverIds.length != localIds.length ||
          !serverIds.containsAll(localIds)) {
        final missing = serverIds.difference(localIds);
        final extra = localIds.difference(serverIds);
        Log.d(
          'User',
          'UserService: ID MISMATCH — missing=$missing, extra=$extra',
        );
        return false;
      }

      Log.d(
        'User',
        'UserService: local cache is consistent with server ($localCount users)',
      );
      return true;
    } catch (e) {
      Log.e('User', 'UserService: consistency check error: $e');
      return false;
    }
  }

  /// Forces a full replacement of the local user cache from the server.
  /// Deletes ALL local users first, then downloads fresh from server.
  static Future<void> forceSyncFromServer(dynamic api) async {
    Log.d('User', 'UserService: forceSyncFromServer — starting forced sync...');
    final before = await LocalDatabase.getLocalUsersCount();
    Log.d(
      'User',
      'UserService: forceSyncFromServer — local cache had $before users before sync',
    );
    await LocalDatabase.syncUsersFromServer(api);
    final after = await LocalDatabase.getLocalUsersCount();
    Log.d(
      'User',
      'UserService: forceSyncFromServer — complete, local now has $after users',
    );
    if (after == 0) {
      Log.e(
        'User',
        'UserService: forceSyncFromServer — ⚠️ 0 users after sync (server may have 0 or API may have failed)',
      );
    }
  }
}

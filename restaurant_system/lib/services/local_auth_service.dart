import 'package:bcrypt/bcrypt.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quickserve_shared/models/user_model.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';

import 'connectivity_service.dart';
import 'local_database.dart';

// ── Login result constants ────────────────────────────────────────────────────
class LoginResult {
  static const ok               = 'ok';
  static const wrongPin         = 'wrong_pin';
  static const locked           = 'locked';
  static const blockedDeleted   = 'blocked_deleted';   // server says user deleted
  static const blockedInactive  = 'blocked_inactive';  // server says user inactive
  static const noCacheOffline   = 'no_cache_offline';  // offline + no local cache
  static const notFound         = 'not_found';
}

/// Local-only auth service — no server dependency.
///
/// Login checks lockout, then verifies PIN against `local_users` cache or
/// the shared `"user"` table. Session stored in SQLite `current_session`.
class LocalAuthService {
  static User? _currentUser;
  static bool  _isOfflineMode = false;

  static const _kDeviceToken  = 'device_branch_token';  // JWT refreshed on every login
  static const _kDeviceBranchId = 'device_branch_id';
  static const _kSessionHours  = 24;

  static const _kMaxAttempts    = 5;
  static const _kLockoutSeconds = 60;

  // ─── Getters ──────────────────────────────────────────────────────────────

  static User?   get currentUser     => _currentUser;
  static bool    get isLoggedIn      => _currentUser != null;
  static bool    get isOfflineMode   => _isOfflineMode;
  static String? get currentRestaurantId => _currentUser?.restaurantId;
  static String? get currentBranchId    => _currentUser?.branchId;
  static bool    get isAdmin =>
      (_currentUser?.role.toUpperCase() ?? '') == 'ADMIN' ||
      (_currentUser?.role.toUpperCase() ?? '') == 'MANAGER';

  // ─── Startup auto-login ───────────────────────────────────────────────────

  /// Restores session from SQLite on app start (< 24h).
  static Future<bool> tryAutoLogin() async {
    try {
      final session = await LocalDatabase.getCurrentSession();
      if (session == null) return false;

      final startedAt = session['started_at'] as int? ?? 0;
      final expiryMs  = startedAt + (_kSessionHours * 60 * 60 * 1000);
      if (DateTime.now().millisecondsSinceEpoch > expiryMs) {
        await LocalDatabase.clearCurrentSession();
        debugPrint('LocalAuthService: session expired');
        return false;
      }

      _currentUser = User(
        id:           session['user_id']   as String? ?? '',
        name:         session['user_name'] as String? ?? '',
        username:     '',
        pin:          '',
        role:         session['user_role'] as String? ?? '',
        phone:        '',
        restaurantId: session['branch_id'] as String? ?? '',
        branchId:     session['branch_id'] as String?,
        isActive:     true,
        createdAt:    DateTime.now(),
      );

      await LocalDatabase.touchSession();
      debugPrint('LocalAuthService: auto-login: ${_currentUser!.name}');

      // Restore the saved JWT so API calls (sync, catalog, etc.) work immediately.
      // The token is set on the API service by the caller after reading it via
      // [getDeviceToken].
      return true;
    } catch (e) {
      debugPrint('LocalAuthService: tryAutoLogin error: $e');
      return false;
    }
  }

  // ─── Login ────────────────────────────────────────────────────────────────

  static const _kGlobalLockKey     = 'auth_lockout_global';
  static const _kGlobalAttemptsKey = 'auth_attempts_global';

  /// PIN-first login: searches all active users for a matching PIN.
  /// No user pre-selection required.
  static Future<String> loginByPin(String pin) async {
    final prefs = await SharedPreferences.getInstance();

    // Global lockout check
    final lockUntil = prefs.getInt(_kGlobalLockKey);
    if (lockUntil != null) {
      if (DateTime.now().millisecondsSinceEpoch < lockUntil) {
        return LoginResult.locked;
      }
      await prefs.remove(_kGlobalLockKey);
      await prefs.remove(_kGlobalAttemptsKey);
    }

    final db = await LocalDatabase.database;

    // 1. Try "user" table (locally created + server-synced users)
    final rows = await db.rawQuery(
        'SELECT id, name, role, pin, branch_id, restaurant_id, is_active FROM "user"');
    debugPrint('🔑 loginByPin: found ${rows.length} total users in "user" table');
    for (final row in rows) {
      final active = row['is_active'];
      final name   = row['name'] as String? ?? '?';
      final stored = row['pin'] as String? ?? '';
      debugPrint('  user: $name | is_active=$active | pin_prefix=${stored.length > 6 ? stored.substring(0, 6) : stored}');
    }

    for (final row in rows) {
      if ((row['is_active'] as int? ?? 0) != 1) continue;
      final stored = row['pin'] as String? ?? '';
      if (stored.isEmpty) continue;
      try {
        final hash = stored.startsWith('\$2b') ? stored.replaceFirst('\$2b', '\$2a') : stored;
        final match = hash.startsWith('\$2')
            ? BCrypt.checkpw(pin, hash)
            : pin == stored;
        debugPrint('  checking ${row['name']}: match=$match');
        if (match) {
          await _clearGlobalFailures(prefs);
          _isOfflineMode = true;
          final role     = row['role'] as String? ?? '';
          final storedBid = (row['branch_id'] as String?) ?? (row['restaurant_id'] as String?) ?? '';
          final branchId = await _resolveBranchId(role, storedBid);
          await _setCurrentUserFromCache(
            row['id']   as String,
            row['name'] as String? ?? '',
            role,
            branchId,
          );
          debugPrint('LocalAuthService: PIN login via "user" table — ${row['name']} (branch: $branchId)');
          return LoginResult.ok;
        }
      } catch (e) {
        debugPrint('LocalAuthService: BCrypt error for user ${row['id']}: $e');
      }
    }

    // 2. Try local_users cache (server-synced with pinHash)
    final localRows = await db.rawQuery(
        'SELECT * FROM local_users WHERE is_active = 1');
    debugPrint('🔑 loginByPin: found ${localRows.length} users in local_users cache');
    for (final row in localRows) {
      final stored = row['pin_hash'] as String? ?? '';
      if (stored.isEmpty) continue;
      try {
        final hash = stored.startsWith('\$2b') ? stored.replaceFirst('\$2b', '\$2a') : stored;
        final match = hash.startsWith('\$2')
            ? BCrypt.checkpw(pin, hash)
            : pin == stored;
        if (match) {
          await _clearGlobalFailures(prefs);
          _isOfflineMode = true;
          final role     = row['role'] as String? ?? '';
          final storedBid = row['branch_id'] as String? ?? '';
          final branchId = await _resolveBranchId(role, storedBid);
          await _setCurrentUserFromCache(
            row['id']   as String,
            row['name'] as String? ?? '',
            role,
            branchId,
          );
          debugPrint('LocalAuthService: PIN login via local_users cache (branch: $branchId)');
          return LoginResult.ok;
        }
      } catch (e) {
        debugPrint('LocalAuthService: BCrypt error for local_user ${row['id']}: $e');
      }
    }

    // No match — record failure
    final attempts = (prefs.getInt(_kGlobalAttemptsKey) ?? 0) + 1;
    await prefs.setInt(_kGlobalAttemptsKey, attempts);
    if (attempts >= _kMaxAttempts) {
      final until = DateTime.now().millisecondsSinceEpoch + (_kLockoutSeconds * 1000);
      await prefs.setInt(_kGlobalLockKey, until);
      await prefs.remove(_kGlobalAttemptsKey);
      debugPrint('LocalAuthService: global lockout applied ($_kLockoutSeconds s)');
      return LoginResult.locked;
    }
    debugPrint('LocalAuthService: wrong PIN — attempt $attempts / $_kMaxAttempts');
    return LoginResult.wrongPin;
  }

  static Future<void> _clearGlobalFailures(SharedPreferences prefs) async {
    await prefs.remove(_kGlobalLockKey);
    await prefs.remove(_kGlobalAttemptsKey);
  }

  /// One-time server bootstrap: called when local PIN lookup finds no match.
  /// Tries server login with just the PIN (server uses main branch).
  /// On success, caches the user + pin hash locally so future logins are offline.
  /// Returns true if bootstrap succeeded and [_currentUser] is now set.
  static Future<bool> tryServerBootstrap(String pin, dynamic api) async {
    if (api == null) return false;
    try {
      final online = await ConnectivityService.isOnline();
      if (!online) return false;

      // Call server login with PIN only (no branchSlug → server uses main branch)
      final data = await api.loginWithPinOnly(pin) as Map<String, dynamic>?;
      if (data == null) return false;

      final token    = data['token']  as String?;
      final userData = data['user']   as Map<String, dynamic>?;
      if (token == null || userData == null) return false;

      final userId   = userData['id']       as String? ?? '';
      final name     = userData['name']     as String? ?? '';
      final role     = userData['role']     as String? ?? '';
      final branchId = userData['branchId'] as String? ?? '';
      final pinHash  = userData['pin']      as String? ?? '';

      // Cache pin hash locally so next login is fully offline
      if (pinHash.isNotEmpty && userId.isNotEmpty) {
        await LocalDatabase.upsertLocalUser(
          id:       userId,
          name:     name,
          role:     role,
          branchId: branchId,
          pinHash:  pinHash,
        );
        debugPrint('LocalAuthService: bootstrap cached user $name');
      }

      // Persist token + branch ID so they survive app restarts.
      // Must be stored BEFORE _resolveBranchId so it returns the correct ID.
      final prefs2 = await SharedPreferences.getInstance();
      await prefs2.setString(_kDeviceToken, token);
      if (branchId.isNotEmpty) {
        await prefs2.setString(_kDeviceBranchId, branchId);
        await OfflineDatabaseService.savePreference('device_branch_id', branchId);
      }

      // Save the branch API key so CatalogServerSync can use it instead of the
      // JWT (API keys never expire; JWTs expire after 24h causing 401s on sync).
      final restaurant = data['restaurant'] as Map<String, dynamic>?;
      final apiKey = restaurant?['apiKey'] as String?;
      if (apiKey != null && apiKey.isNotEmpty && branchId.isNotEmpty) {
        await LocalDatabase.saveBranchConfig(branchId: branchId, apiKey: apiKey);
        debugPrint('LocalAuthService: saved apiKey for offline-first sync');
      }

      // Set token on API service for subsequent requests
      api.setToken(token);

      final resolvedBranch = await _resolveBranchId(role, branchId);
      _isOfflineMode = false;
      await _setCurrentUserFromCache(userId, name, role, resolvedBranch);
      return true;
    } catch (e) {
      debugPrint('LocalAuthService: server bootstrap failed: $e');
      return false;
    }
  }

  /// Remaining global lockout seconds (0 = not locked).
  static Future<int> getGlobalLockoutRemaining() async {
    final prefs    = await SharedPreferences.getInstance();
    final until    = prefs.getInt(_kGlobalLockKey);
    if (until == null) return 0;
    final remaining = until - DateTime.now().millisecondsSinceEpoch;
    return remaining > 0 ? (remaining / 1000).ceil() : 0;
  }

  /// Remaining attempts before global lockout.
  static Future<int> getGlobalRemainingAttempts() async {
    final prefs    = await SharedPreferences.getInstance();
    final attempts = prefs.getInt(_kGlobalAttemptsKey) ?? 0;
    return (_kMaxAttempts - attempts).clamp(0, _kMaxAttempts);
  }

  /// Legacy per-user login — kept for compatibility.
  static Future<String> login(
    String userId,
    String pin, {
    dynamic api,
  }) async {
    final lockResult = await _checkLockout(userId);
    if (lockResult != null) return lockResult;
    return _localCacheLogin(userId, pin);
  }

  /// Local-cache-only login path (offline).
  static Future<String> _localCacheLogin(String userId, String pin) async {
    // Try local_users cache first (server-synced, includes pinHash)
    final cached = await LocalDatabase.getLocalUser(userId);
    if (cached != null) {
      final pinHash = cached['pin_hash'] as String? ?? '';
      final match   = pinHash.startsWith('\$2')
          ? BCrypt.checkpw(pin, pinHash)
          : pin == pinHash;

      if (!match) {
        await _recordFailure(userId);
        await _checkAndApplyLockout(userId);
        return LoginResult.wrongPin;
      }

      await _clearFailures(userId);
      _isOfflineMode = true;
      final name     = cached['name']      as String? ?? '';
      final role     = cached['role']      as String? ?? '';
      final branchId = cached['branch_id'] as String? ?? '';
      await _setCurrentUserFromCache(userId, name, role, branchId);
      debugPrint('LocalAuthService: offline login via local_users cache');
      return LoginResult.ok;
    }

    // Fall back to the shared "user" table (from old arch or direct create)
    final db   = await OfflineDatabaseService.database;
    final rows = await db.query('"user"',
        where: 'id = ? AND is_active = 1', whereArgs: [userId], limit: 1);

    if (rows.isNotEmpty) {
      final row     = rows.first;
      final stored  = row['pin'] as String? ?? '';
      final match   = stored.startsWith('\$2')
          ? BCrypt.checkpw(pin, stored)
          : pin == stored;

      if (!match) {
        await _recordFailure(userId);
        await _checkAndApplyLockout(userId);
        return LoginResult.wrongPin;
      }

      await _clearFailures(userId);
      _isOfflineMode = true;
      final name     = row['name']      as String? ?? '';
      final role     = row['role']      as String? ?? '';
      final branchId = row['branch_id'] as String? ??
                       row['restaurant_id'] as String? ?? '';
      await _setCurrentUserFromCache(userId, name, role, branchId);
      debugPrint('LocalAuthService: offline login via "user" table');
      return LoginResult.ok;
    }

    debugPrint('LocalAuthService: no local cache for user $userId');
    return LoginResult.noCacheOffline;
  }

  // ─── Session helpers ──────────────────────────────────────────────────────

  static Future<void> _setCurrentUserFromCache(
    String userId,
    String name,
    String role,
    String branchId,
  ) async {
    _currentUser = User(
      id:           userId,
      name:         name,
      username:     '',
      pin:          '',
      role:         role,
      phone:        '',
      restaurantId: branchId,
      branchId:     branchId,
      isActive:     true,
      createdAt:    DateTime.now(),
    );

    await LocalDatabase.saveCurrentSession(
      userId:   userId,
      userName: name,
      userRole: role,
      branchId: branchId,
    );
    debugPrint('LocalAuthService: session saved — $name ($role)');
  }

  /// Stores the JWT token as a device-level token for future validate-user calls.
  /// Called after every successful API login — NOT after logout.
  /// Persists in BOTH SharedPreferences (fast path) and SQLite preferences
  /// (survives logout or SharedPreferences reset).
  static Future<void> saveDeviceToken(String token, String branchId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDeviceToken, token);
    await prefs.setString(_kDeviceBranchId, branchId);
    // ALSO persist in SQLite preferences — survives SharedPreferences wipe
    if (branchId.isNotEmpty) {
      await OfflineDatabaseService.savePreference('device_branch_id', branchId);
    }
    debugPrint('LocalAuthService: device token saved (branch: $branchId)');
  }

  static Future<String?> getDeviceToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kDeviceToken);
  }

  /// Silently re-fetches a fresh JWT from the server after a successful local
  /// login, while online. The server JWT expires after 24h, but cached PIN
  /// logins take the offline path and never refresh it — so admin API calls
  /// (category/product upload, sync) eventually fail with 401. Fire-and-forget:
  /// never blocks the login flow and swallows all errors when offline.
  static Future<void> refreshDeviceTokenIfOnline(String pin, dynamic api) async {
    if (api == null) return;
    try {
      if (!await ConnectivityService.isOnline()) return;
      final data = await api.loginWithPinOnly(pin) as Map<String, dynamic>?;
      final token = data?['token'] as String?;
      if (token == null || token.isEmpty) return;
      final branchId =
          (data?['user'] as Map<String, dynamic>?)?['branchId'] as String? ?? '';
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kDeviceToken, token);
      if (branchId.isNotEmpty) {
        await prefs.setString(_kDeviceBranchId, branchId);
        await OfflineDatabaseService.savePreference('device_branch_id', branchId);
      }
      api.setToken(token);
      debugPrint('LocalAuthService: device token refreshed after login');
    } catch (e) {
      debugPrint('LocalAuthService: token refresh skipped: $e');
    }
  }

  // ─── Logout ───────────────────────────────────────────────────────────────

  static Future<void> logout() async {
    _currentUser  = null;
    _isOfflineMode = false;
    await LocalDatabase.clearCurrentSession();
    debugPrint('LocalAuthService: logged out (shift continues)');
  }

  // ─── Background active-user check ────────────────────────────────────────

  /// No-op in local-only mode — always returns false (no force logout).
  static Future<bool> validateActiveUser({dynamic api}) async => false;

  // ─── Lockout helpers ──────────────────────────────────────────────────────

  static String _attemptsKey(String uid) => 'auth_attempts_$uid';
  static String _lockoutKey(String uid)  => 'auth_lockout_$uid';

  static Future<String?> _checkLockout(String userId) async {
    final prefs       = await SharedPreferences.getInstance();
    final lockoutUntil = prefs.getInt(_lockoutKey(userId));
    if (lockoutUntil == null) return null;
    if (DateTime.now().millisecondsSinceEpoch < lockoutUntil) {
      return LoginResult.locked;
    }
    await prefs.remove(_lockoutKey(userId));
    await prefs.remove(_attemptsKey(userId));
    return null;
  }

  static Future<void> _recordFailure(String userId) async {
    final prefs    = await SharedPreferences.getInstance();
    final attempts = (prefs.getInt(_attemptsKey(userId)) ?? 0) + 1;
    await prefs.setInt(_attemptsKey(userId), attempts);
  }

  static Future<void> _checkAndApplyLockout(String userId) async {
    final prefs    = await SharedPreferences.getInstance();
    final attempts = prefs.getInt(_attemptsKey(userId)) ?? 0;
    if (attempts >= _kMaxAttempts) {
      final lockUntil =
          DateTime.now().millisecondsSinceEpoch + (_kLockoutSeconds * 1000);
      await prefs.setInt(_lockoutKey(userId), lockUntil);
      await prefs.remove(_attemptsKey(userId));
      debugPrint(
          'LocalAuthService: user $userId locked for $_kLockoutSeconds s');
    }
  }

  static Future<void> _clearFailures(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_attemptsKey(userId));
    await prefs.remove(_lockoutKey(userId));
  }

  static Future<int> getLockoutRemaining(String userId) async {
    final prefs       = await SharedPreferences.getInstance();
    final lockoutUntil = prefs.getInt(_lockoutKey(userId));
    if (lockoutUntil == null) return 0;
    final remaining   = lockoutUntil - DateTime.now().millisecondsSinceEpoch;
    return remaining > 0 ? (remaining / 1000).ceil() : 0;
  }

  static Future<int> getRemainingAttempts(String userId) async {
    final prefs    = await SharedPreferences.getInstance();
    final attempts = prefs.getInt(_attemptsKey(userId)) ?? 0;
    return (_kMaxAttempts - attempts).clamp(0, _kMaxAttempts);
  }

  // ─── Branch resolution ────────────────────────────────────────────────────

  /// Admin/Manager always logs in under the main branch so they can see all
  /// data regardless of which device or branch they're on.
  /// Cashier uses their stored branch_id.
  static Future<String> _resolveBranchId(String role, String storedBranchId) async {
    final isAdmin = role.toUpperCase() == 'ADMIN' || role.toUpperCase() == 'MANAGER';
    if (!isAdmin) return storedBranchId;

    // Prefer the server-validated branch ID if available.
    // This ensures API calls use the UUID the server recognises, not a locally
    // generated UUID that the server has never seen.
    try {
      final prefs = await SharedPreferences.getInstance();
      String? serverBranchId = prefs.getString(_kDeviceBranchId);
      if (serverBranchId == null || serverBranchId.isEmpty) {
        // Fallback to SQLite preferences (survives SharedPreferences wipe)
        serverBranchId = await OfflineDatabaseService.getPreference('device_branch_id');
      }
      if (serverBranchId != null && serverBranchId.isNotEmpty) {
        debugPrint('LocalAuthService: admin → using server branch $serverBranchId');
        return serverBranchId;
      }
    } catch (_) {}

    // Fallback: main branch from local DB
    try {
      final branches = await LocalDatabase.getLocalBranches();
      if (branches.isEmpty) return storedBranchId;
      final main = branches.firstWhere(
        (b) => (b['is_main'] as int? ?? 0) == 1,
        orElse: () => branches.first,
      );
      final mainId = main['id'] as String? ?? storedBranchId;
      debugPrint('LocalAuthService: admin → local branch $mainId');
      return mainId;
    } catch (_) {
      return storedBranchId;
    }
  }

  /// Reliable branchId getter with three fallback layers:
  ///   1. SharedPreferences (fast path, set during login)
  ///   2. SQLite preferences (survives logout/SharedPreferences wipe)
  ///   3. Current session table (last resort)
  static Future<String> getDeviceBranchId() async {
    // Priority 1: SharedPreferences (fast path)
    final prefs = await SharedPreferences.getInstance();
    final fromPrefs = prefs.getString(_kDeviceBranchId);
    if (fromPrefs != null && fromPrefs.isNotEmpty) return fromPrefs;

    // Priority 2: SQLite preferences (survives SharedPreferences wipe)
    try {
      final fromDb = await OfflineDatabaseService.getPreference('device_branch_id');
      if (fromDb != null && fromDb.isNotEmpty) {
        // Restore to SharedPreferences for next fast read
        await prefs.setString(_kDeviceBranchId, fromDb);
        return fromDb;
      }
    } catch (_) {}

    // Priority 3: current_session branch_id (last resort)
    try {
      final session = await LocalDatabase.getCurrentSession();
      final fromSession = session?['branch_id'] as String?;
      if (fromSession != null && fromSession.isNotEmpty) return fromSession;
    } catch (_) {}

    return '';
  }

}

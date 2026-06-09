import 'package:bcrypt/bcrypt.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quickserve_shared/models/user_model.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/services/session_service.dart';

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
  static const noUsers          = 'no_users';          // server has 0 users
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

      // Persist branch ID to SharedPreferences for _initPos() and ShiftButton.
      final autoBranchId = _currentUser!.branchId;
      if (autoBranchId != null && autoBranchId.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kDeviceBranchId, autoBranchId);
      }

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

  /// PIN-first login: tries server API first, falls back to local cache.
  /// No user pre-selection required.
  static Future<String> loginByPin(String pin, {dynamic api}) async {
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

    // 1. Try server first (online authentication)
    if (api != null) {
      try {
        final online = await ConnectivityService.isOnline();
        if (online) {
          final result = await _serverLogin(pin, api);
          if (result != null) return result;
        }
      } catch (_) {}
    }

    // 2. Fall back to local cache
    final db = await LocalDatabase.database;

    // 2a. Try "user" table (locally created + server-synced users)
    final rows = await db.rawQuery(
        'SELECT id, name, role, pin, branch_id, restaurant_id, is_active FROM "user"');
    debugPrint('🔑 loginByPin: found ${rows.length} total users in "user" table');
    bool foundInactiveMatch = false;
    for (final row in rows) {
      final stored = row['pin'] as String? ?? '';
      if (stored.isEmpty) continue;
      try {
        final hash = stored.startsWith('\$2b') ? stored.replaceFirst('\$2b', '\$2a') : stored;
        final match = hash.startsWith('\$2')
            ? BCrypt.checkpw(pin, hash)
            : pin == stored;
        if (match) {
          if ((row['is_active'] as int? ?? 0) == 1) {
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
          foundInactiveMatch = true;
        }
      } catch (e) {
        debugPrint('LocalAuthService: BCrypt error for user ${row['id']}: $e');
      }
    }
    // If the user exists in the synced "user" table but is disabled, do NOT
    // fall through to local_users (which may still have a stale is_active=1).
    if (foundInactiveMatch) {
      debugPrint('LocalAuthService: user found in "user" table but inactive — rejecting');
      final attempts = (prefs.getInt(_kGlobalAttemptsKey) ?? 0) + 1;
      await prefs.setInt(_kGlobalAttemptsKey, attempts);
      if (attempts >= _kMaxAttempts) {
        final until = DateTime.now().millisecondsSinceEpoch + (_kLockoutSeconds * 1000);
        await prefs.setInt(_kGlobalLockKey, until);
        await prefs.remove(_kGlobalAttemptsKey);
        return LoginResult.locked;
      }
      return LoginResult.wrongPin;
    }

    // 2b. Try local_users cache (server-synced with pinHash)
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

  /// Server-side PIN authentication via /api/auth/login-pin.
  /// Returns [LoginResult.ok] on success, null if server unavailable.
  static Future<String?> _serverLogin(String pin, dynamic api) async {
    try {
      final data = await api.loginWithPinOnly(pin) as Map<String, dynamic>?;
      if (data == null) return null;

      // Detect error codes from server
      final error = data['error'] as String?;
      if (error != null) {
        if (error == 'NO_USERS') {
          debugPrint('LocalAuthService: server has 0 users — redirecting to setup');
          return LoginResult.noUsers;
        }
        if (error == 'USER_NOT_FOUND') {
          debugPrint('LocalAuthService: PIN not found on server');
          return LoginResult.notFound;
        }
        if (error == 'USER_DISABLED') {
          debugPrint('LocalAuthService: user is disabled on server');
          return LoginResult.blockedInactive;
        }
      }

      final userData = data['user'] as Map<String, dynamic>?;
      if (userData == null) return null;

      final userId   = userData['id']       as String? ?? '';
      final name     = userData['name']     as String? ?? '';
      final role     = userData['role']     as String? ?? '';
      final branchId =
          (data['branch'] as Map<String, dynamic>?)?['id'] as String?
          ?? userData['branchId'] as String?
          ?? '';
      final pinHash  = userData['pin']      as String? ?? '';

      // Cache user locally for future offline login
      if (pinHash.isNotEmpty && userId.isNotEmpty) {
        await LocalDatabase.upsertLocalUser(
          id:       userId,
          name:     name,
          role:     role,
          branchId: branchId,
          pinHash:  pinHash,
        );
      }

      // Persist token + branch ID
      final token = data['token'] as String?;
      if (token != null) {
        final prefs2 = await SharedPreferences.getInstance();
        await prefs2.setString(_kDeviceToken, token);
        if (branchId.isNotEmpty) {
          await prefs2.setString(_kDeviceBranchId, branchId);
          await OfflineDatabaseService.savePreference('device_branch_id', branchId);
        }
      }

      // The /login-pin response puts apiKey in branch, not restaurant
      final branchData = data['branch'] as Map<String, dynamic>?;
      final apiKey = branchData?['apiKey'] as String?;
      if (apiKey != null && apiKey.isNotEmpty && branchId.isNotEmpty) {
        await LocalDatabase.saveBranchConfig(branchId: branchId, apiKey: apiKey);
      }

      if (token != null) api.setToken(token);

      // Sync ALL users from server to local DB so the same PIN works offline
      // and deleted/stale users are removed.
      await LocalDatabase.syncUsersFromServer(api);

      final resolvedBranch = await _resolveBranchId(role, branchId);
      _isOfflineMode = false;
      await _setCurrentUserFromCache(userId, name, role, resolvedBranch);

      final prefs = await SharedPreferences.getInstance();
      await _clearGlobalFailures(prefs);
      debugPrint('LocalAuthService: server PIN login — $name (branch: $resolvedBranch)');
      return LoginResult.ok;
    } catch (e) {
      debugPrint('LocalAuthService: server login failed: $e');
      return null;
    }
  }

  static Future<void> _clearGlobalFailures(SharedPreferences prefs) async {
    await prefs.remove(_kGlobalLockKey);
    await prefs.remove(_kGlobalAttemptsKey);
  }

  /// One-time server bootstrap: called when local PIN lookup finds no match.
  /// Tries server login with just the PIN against the Prisma users table.
  /// On success, syncs all users locally so future logins are fully offline.
  /// Returns true if bootstrap succeeded and [_currentUser] is now set.
  static Future<bool> tryServerBootstrap(String pin, dynamic api) async {
    if (api == null) return false;
    try {
      final online = await ConnectivityService.isOnline();
      if (!online) return false;

      // If loginByPin already tried server, skip duplicate attempt
      final prefs = await SharedPreferences.getInstance();
      final attempts = prefs.getInt(_kGlobalAttemptsKey) ?? 0;
      if (attempts > 0) {
        // loginByPin already attempted server login
      }

      final data = await api.loginWithPinOnly(pin) as Map<String, dynamic>?;
      if (data == null) return false;

      final token    = data['token']  as String?;
      final userData = data['user']   as Map<String, dynamic>?;
      if (token == null || userData == null) return false;

      final userId   = userData['id']       as String? ?? '';
      final name     = userData['name']     as String? ?? '';
      final role     = userData['role']     as String? ?? '';
      final branchId =
          (data['branch'] as Map<String, dynamic>?)?['id'] as String?
          ?? userData['branchId'] as String?
          ?? '';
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

      // Sync ALL users with PINs to local DB for future offline logins
      try {
        await LocalDatabase.syncUsersFromServer(api);
      } catch (_) {}

      // Persist token + branch ID so they survive app restarts.
      final prefs2 = await SharedPreferences.getInstance();
      await prefs2.setString(_kDeviceToken, token);
      if (branchId.isNotEmpty) {
        await prefs2.setString(_kDeviceBranchId, branchId);
        await OfflineDatabaseService.savePreference('device_branch_id', branchId);
      }

      // Save the branch API key so CatalogServerSync can use it instead of the
      // JWT (API keys never expire; JWTs expire after 24h causing 401s on sync).
      final branch = data['branch'] as Map<String, dynamic>?;
      final apiKey = branch?['apiKey'] as String?;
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

    // Persist branch ID to SharedPreferences so _initPos() and ShiftButton
    // can read it after app startup / login.
    if (branchId.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kDeviceBranchId, branchId);
      await OfflineDatabaseService.savePreference('device_branch_id', branchId);
    }

    // Save CASHIER session for auto-login across restarts
    if (role.toUpperCase() == 'CASHIER') {
      await SessionService.instance.saveSession(_currentUser!);
    } else {
      // Ensure ADMIN/DEVELOPER never have auto-login
      await SessionService.instance.clearSession();
    }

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
      // Server returns branch id at data.branch.id (NOT data.user.branchId).
      final serverBranchId =
          (data?['branch'] as Map<String, dynamic>?)?['id'] as String?
          ?? (data?['user'] as Map<String, dynamic>?)?['branchId'] as String?
          ?? '';
      if (serverBranchId.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kDeviceToken, token);
        await prefs.setString(_kDeviceBranchId, serverBranchId);
        await OfflineDatabaseService.savePreference('device_branch_id', serverBranchId);
        // Migrate any local DB records that still reference the old local
        // branch ID so they are consistent with the server branch ID.
        await _migrateLocalBranchIds(serverBranchId);
      }
      api.setToken(token);
      debugPrint('LocalAuthService: device token refreshed after login');
    } catch (e) {
      debugPrint('LocalAuthService: token refresh skipped: $e');
    }
  }

  /// Migrate local DB records from old (local) branch IDs to [branchId].
  /// Called once after the first successful server login so the local DB
  /// branch IDs remain consistent with the server's branch ID.
  static Future<void> _migrateLocalBranchIds(String branchId) async {
    try {
      // Check if migration is needed by comparing with session branch_id.
      final session = await LocalDatabase.getCurrentSession();
      final oldId = session?['branch_id'] as String?;
      if (oldId == null || oldId == branchId) return;
      final db = await LocalDatabase.database;
      await db.update('current_session', {'branch_id': branchId}, where: 'id = 1');
      await db.update('cashier_shifts', {'branch_id': branchId}, where: 'branch_id = ?', whereArgs: [oldId]);
      if (_currentUser?.branchId == oldId) {
        _currentUser = User(
          id: _currentUser!.id,
          name: _currentUser!.name,
          username: _currentUser!.username,
          pin: _currentUser!.pin,
          role: _currentUser!.role,
          phone: _currentUser!.phone,
          restaurantId: branchId,
          branchId: branchId,
          isActive: _currentUser!.isActive,
          createdAt: _currentUser!.createdAt,
        );
      }
      debugPrint('LocalAuthService: migrated local branch IDs $oldId → $branchId');
    } catch (e) {
      debugPrint('LocalAuthService: branch ID migration skipped: $e');
    }
  }

  // ─── Logout ───────────────────────────────────────────────────────────────

  static Future<void> logout() async {
    _currentUser  = null;
    _isOfflineMode = false;
    await LocalDatabase.clearCurrentSession();
    await SessionService.instance.clearSession();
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

  /// Returns the branch ID saved after the first successful server login.
  /// Set by [refreshDeviceTokenIfOnline] — single source of truth.
  /// Returns '' before the first server login.
  static Future<String> getDeviceBranchId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kDeviceBranchId) ?? '';
  }

}

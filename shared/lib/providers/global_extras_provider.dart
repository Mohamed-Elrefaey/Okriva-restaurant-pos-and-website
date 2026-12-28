import 'dart:async';

import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/global_extra_model.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/services/api_service.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import '../utils/log.dart';

class GlobalExtrasProvider extends ChangeNotifier {
  final ApiService _apiService;
  AuthProvider _authProvider;
  List<GlobalExtra> _extras = [];
  bool _isLoading = false;
  bool _isOffline = false;
  bool _hasLoadedOnce = false;
  String? _error;
  Future<void>? _loadFuture;

  /// When the last attempt finished empty. Paired with [needsLoad] it lets a
  /// failed load be retried without the screen asking on every single rebuild,
  /// which would hammer the server for a branch that genuinely has no extras.
  DateTime? _retryAfter;

  /// Drives the retry itself rather than waiting to be asked.
  ///
  /// The previous attempt relied on the cart rebuilding after the backoff had
  /// passed. A till sitting idle never rebuilds, so the retry never ran and the
  /// extras button stayed missing until someone signed out and back in.
  Timer? _retryTimer;

  /// Bounded, so a branch with genuinely no extras stops asking.
  ///
  /// Starts full rather than empty. The first load of a session is triggered by
  /// the cart, not by a sign-in, so a counter starting at zero made that very
  /// first attempt — the one racing the token on a fresh launch — the one that
  /// gave up immediately.
  int _retriesLeft = _maxRetries;
  static const int _maxRetries = 5;

  GlobalExtrasProvider(this._apiService, this._authProvider) {
    _authProvider.addListener(_onAuthChanged);
  }

  List<GlobalExtra> get extras => _extras;
  bool get isLoading => _isLoading;
  bool get isOffline => _isOffline;
  bool get hasLoadedOnce => _hasLoadedOnce;
  String? get error => _error;

  void _onAuthChanged() {
    if (_authProvider.isLoggedIn) {
      // A fresh sign-in earns a fresh set of attempts.
      _retriesLeft = _maxRetries;
      loadExtras();
    }
  }

  void updateAuthProvider(AuthProvider authProvider) {
    if (identical(_authProvider, authProvider)) return;
    _authProvider.removeListener(_onAuthChanged);
    _authProvider = authProvider;
    _authProvider.addListener(_onAuthChanged);
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    _authProvider.removeListener(_onAuthChanged);
    super.dispose();
  }

  /// Try again shortly, on our own schedule.
  void _scheduleRetry() {
    _retryTimer?.cancel();
    if (_retriesLeft <= 0) {
      Log.w(
          'GlobalExtras',
          'no extras after $_maxRetries attempts — giving up until the next '
              'sign-in');
      return;
    }
    _retriesLeft--;
    // Widening gap: the first launch of the day usually just needs the token,
    // which lands in a second or two.
    final delay = Duration(seconds: (_maxRetries - _retriesLeft) * 3);
    Log.i(
        'GlobalExtras',
        'extras came back empty — retrying in ${delay.inSeconds}s '
            '($_retriesLeft attempt(s) left)');
    _retryTimer = Timer(delay, loadExtras);
  }

  /// True when the cart should ask for extras again.
  ///
  /// Not simply `!hasLoadedOnce`: a branch with no extras at all would then be
  /// asked on every rebuild. A short backoff keeps the retry honest.
  bool get needsLoad {
    if (_hasLoadedOnce || _isLoading) return false;
    final after = _retryAfter;
    return after == null || DateTime.now().isAfter(after);
  }

  Future<void> loadExtras() async {
    final running = _loadFuture;
    if (running != null) return running;

    final operation = _loadExtras();
    _loadFuture = operation;
    try {
      await operation;
    } finally {
      if (identical(_loadFuture, operation)) {
        _loadFuture = null;
      }
    }
  }

  Future<void> _loadExtras() async {
    _isLoading = true;
    _error = null;
    _isOffline = false;
    notifyListeners();

    final localExtras = await _loadFromLocalCache();
    if (localExtras.isNotEmpty) {
      _extras = localExtras;
      _isLoading = false;
      _isOffline = true;
      notifyListeners();
    }

    try {
      final serverExtras = await _apiService
          .getGlobalExtras()
          .timeout(const Duration(seconds: 8));
      // An empty list is a response we could not read far more often than it
      // is a branch with no extras, and acting on one wipes the cache and
      // hides the button. Treated as a failure so the cached copy stands.
      if (serverExtras.isEmpty) {
        throw StateError('Received an empty extras list from the server');
      }

      _extras = serverExtras;
      _isOffline = false;
      final cacheId = await _resolvePrimaryCacheId();
      if (cacheId != null) {
        await OfflineDatabaseService.syncGlobalExtras(
          serverExtras.map((extra) => extra.toJson()).toList(),
          cacheId,
        );
      }
    } catch (e) {
      _error = e.toString();
      if (localExtras.isNotEmpty) {
        _extras = localExtras;
        _isOffline = true;
      }
    }
    // Only a load that produced something counts as having loaded.
    //
    // The cart uses hasLoadedOnce to decide whether to ask again, so setting it
    // after a failure meant one bad attempt disabled every retry for the life
    // of the session. On the first launch of the day the request goes out
    // before the token is ready — the same race the log shows as
    // "Authentication is required for getCashiersForOffline" — the list came
    // back empty, and the extras button stayed hidden until a sign-out and
    // sign-in built the provider again.
    _hasLoadedOnce = _extras.isNotEmpty;
    _isLoading = false;
    if (_hasLoadedOnce) {
      _retryAfter = null;
      _retryTimer?.cancel();
    } else {
      _retryAfter = DateTime.now().add(const Duration(seconds: 3));
      _scheduleRetry();
    }
    notifyListeners();
  }

  Future<List<GlobalExtra>> _loadFromLocalCache() async {
    try {
      for (final id in await _resolveCacheIds()) {
        final rows = await OfflineDatabaseService.getGlobalExtras(id);
        if (rows.isEmpty) continue;
        return rows.map((row) {
          final updatedAt = row['updated_at'];
          return GlobalExtra.fromJson({
            'id': row['id'],
            'name': row['name'],
            'nameAr': row['name_ar'] ?? row['name'],
            'description': row['description'],
            'price': (row['price'] as num?)?.toDouble() ?? 0.0,
            'isActive': (row['is_active'] as int? ?? 1) == 1,
            'updatedAt': updatedAt is int
                ? DateTime.fromMillisecondsSinceEpoch(updatedAt)
                    .toIso8601String()
                : DateTime.now().toIso8601String(),
          });
        }).toList();
      }
    } catch (e) {
      Log.e(
          'GlobalExtras', 'GlobalExtrasProvider: local cache load failed: $e');
    }
    return [];
  }

  /// The id extras are *written* under.
  ///
  /// global_extra.restaurant_id is a foreign key onto the restaurant table,
  /// and the session's restaurantId is not always a row in it — the log shows
  /// it arriving as "branch-my-restaurant", which is a branch. Writing that
  /// fails the constraint, the cache stays empty, and with no cached extras
  /// the till hides the "add extras" button entirely.
  Future<String?> _resolvePrimaryCacheId() async {
    try {
      final db = await OfflineDatabaseService.database;
      final fromAuth = _authProvider.currentUser?.restaurantId;
      if (fromAuth != null && fromAuth.isNotEmpty) {
        final match = await db.query('restaurant',
            columns: ['id'], where: 'id = ?', whereArgs: [fromAuth], limit: 1);
        if (match.isNotEmpty) return fromAuth;
        Log.w(
            'GlobalExtras',
            'restaurantId "$fromAuth" from the session is not a local '
                'restaurant row — using the local one instead');
      }
      final rows = await db.query('restaurant', columns: ['id'], limit: 1);
      if (rows.isNotEmpty) return rows.first['id'] as String?;
    } catch (e) {
      Log.w('GlobalExtras', '_resolvePrimaryCacheId failed', e);
    }
    final ids = await _resolveCacheIds();
    return ids.isEmpty ? null : ids.first;
  }

  Future<List<String>> _resolveCacheIds() async {
    final ids = <String>[];
    final user = _authProvider.currentUser;
    if (user?.restaurantId.isNotEmpty == true) {
      ids.add(user!.restaurantId);
    }
    final branchId = user?.branchId;
    if (branchId != null && branchId.isNotEmpty && !ids.contains(branchId)) {
      ids.add(branchId);
    }
    try {
      final db = await OfflineDatabaseService.database;
      final rows = await db.query(
        'restaurant',
        columns: ['id'],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        final id = rows.first['id'] as String?;
        if (id != null && id.isNotEmpty && !ids.contains(id)) ids.add(id);
      }
    } catch (e) {
      Log.w('GlobalExtras', '_resolvePrimaryCacheId failed', e);
    }
    return ids;
  }

  Future<void> addExtra(
      {required String name,
      required String nameAr,
      required double price}) async {
    try {
      final newExtra = await _apiService.createGlobalExtra(
          name: name, nameAr: nameAr, price: price);
      _extras.add(newExtra);
      notifyListeners();
    } catch (e) {
      _error = e.toString();
    }
  }

  Future<void> updateExtra(
      {required String id,
      String? name,
      String? nameAr,
      double? price,
      bool? isActive}) async {
    try {
      final updated = await _apiService.updateGlobalExtra(
          id: id, name: name, nameAr: nameAr, price: price, isActive: isActive);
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
}

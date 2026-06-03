import 'dart:async';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'local_database.dart';
import 'restaurant_api_service.dart';

/// خدمة المزامنة الكاملة — تعالج قائمة الانتظار المحلية كل 10 ثوانٍ وتسحب
/// التغييرات من السيرفر مع حل التعارضات (الأحدث يفوز).
class SyncService {
  static RestaurantApiService? _api;
  static String? _restaurantSlug;
  static Timer? _syncTimer;
  static bool _isSyncing = false;
  static int _consecutiveFailures = 0;
  static const int _maxRetries = 5;
  static const int _syncIntervalSeconds = 10;
  static const int _maxBackoffSeconds = 300;

  static final StreamController<void> _ordersChangedController =
      StreamController<void>.broadcast();

  /// Fires whenever orders are added or updated in the local DB from a server
  /// sync (initial sync or web-order push). Screens can listen to reload.
  static Stream<void> get ordersChangedStream => _ordersChangedController.stream;

  static void notifyOrdersChanged() {
    if (!_ordersChangedController.isClosed) _ordersChangedController.add(null);
  }

  // ─── Configuration ─────────────────────────────────────────

  static void configure({
    RestaurantApiService? apiService,
    String? restaurantSlug,
  }) {
    if (apiService != null) _api = apiService;
    if (restaurantSlug != null) _restaurantSlug = restaurantSlug;
    debugPrint('SyncService configured: slug=$_restaurantSlug');
  }

  static void startPeriodicSync({
    String? token,
    String? restaurantSlug,
    RestaurantApiService? apiService,
  }) {
    if (apiService != null) _api = apiService;
    if (restaurantSlug != null) _restaurantSlug = restaurantSlug;
    if (token != null && _api != null) _api!.setToken(token);

    _syncTimer?.cancel();
    _consecutiveFailures = 0;
    _scheduleNextSync();
    debugPrint('SyncService: بدأت المزامنة الدورية');
  }

  static Future<bool> performInitialSync(String restaurantSlug, String token) async {
    debugPrint('SyncService.performInitialSync: مُفوَّض لـ InitialSyncService');
    return false;
  }

  static void stop() {
    _syncTimer?.cancel();
    _syncTimer = null;
    _isSyncing = false;
    _consecutiveFailures = 0;
    debugPrint('SyncService: متوقف');
  }

  static void _scheduleNextSync() {
    final delay = _backoffDelay();
    _syncTimer = Timer(delay, () async {
      await trySync();
      if (_syncTimer != null) _scheduleNextSync();
    });
  }

  // 10s → 10s → 20s → 40s → 80s → 160s → 300s (cap)
  static Duration _backoffDelay() {
    if (_consecutiveFailures <= 0) {
      return const Duration(seconds: _syncIntervalSeconds);
    }
    final factor = 1 << (_consecutiveFailures - 1).clamp(0, 5);
    final seconds = (_syncIntervalSeconds * factor).clamp(0, _maxBackoffSeconds);
    return Duration(seconds: seconds);
  }

  // ─── Main Sync Cycle ───────────────────────────────────────

  /// نقطة الدخول الرئيسية — آمنة للاستدعاء المتعدد (لا يعمل مرتين في آنٍ واحد).
  static Future<bool> trySync() async {
    if (_isSyncing) return false;
    if (_api == null) return false;

    final connectivity = await Connectivity().checkConnectivity();
    final hasInternet = connectivity.contains(ConnectivityResult.wifi) ||
        connectivity.contains(ConnectivityResult.mobile) ||
        connectivity.contains(ConnectivityResult.ethernet);

    if (!hasInternet) return false;

    _isSyncing = true;
    try {
      await _processSyncQueue();
      await _retryPaidOrders(); // markOrderPaid for locally-paid orders whose push already succeeded
      // NOTE: _pullServerChanges is intentionally disabled.
      // Local SQLite is the source of truth for all catalog data.
      // Pulling from server would overwrite locally-edited/deleted data.
      // CatalogServerSync handles the reverse direction (local→server push).
      _consecutiveFailures = 0;
      return true;
    } catch (e) {
      _consecutiveFailures++;
      final nextDelay = _backoffDelay();
      debugPrint('SyncService.trySync خطأ (failure #$_consecutiveFailures, next in ${nextDelay.inSeconds}s): $e');
      return false;
    } finally {
      _isSyncing = false;
    }
  }

  // ─── Push: إرسال قائمة الانتظار للسيرفر ───────────────────

  static Future<void> _processSyncQueue() async {
    final pending = await LocalDatabase.getPendingRetryable(maxRetries: _maxRetries);

    // W2: warn about items permanently stuck at max retries
    final stuck = await LocalDatabase.getStuckItems(maxRetries: _maxRetries);
    if (stuck.isNotEmpty) {
      debugPrint(
        'SyncService ⚠️ ${stuck.length} item(s) stuck at max retries '
        '(retry_count=$_maxRetries) — manual intervention required. '
        'IDs: ${stuck.map((r) => r['local_id']).join(', ')}',
      );
    }

    if (pending.isEmpty) return;

    debugPrint('SyncService: معالجة ${pending.length} عنصر في قائمة الانتظار');

    // تجميع العناصر حسب الكيان
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final item in pending) {
      final entity = item['entity'] as String;
      grouped.putIfAbsent(entity, () => []).add(item);
    }

    for (final entry in grouped.entries) {
      await _pushEntity(entry.key, entry.value);
    }

    // تنظيف العناصر المتزامنة القديمة
    await LocalDatabase.clearSynced();
  }

  static Future<void> _pushEntity(
    String entity,
    List<Map<String, dynamic>> queueItems,
  ) async {
    if (_api == null) return;

    final records = queueItems.map((item) {
      Map<String, dynamic> data;
      try {
        data = jsonDecode(item['data'] as String) as Map<String, dynamic>;
      } catch (_) {
        data = {};
      }
      return {
        'local_id': item['local_id'] as String,
        'server_id': item['server_id'],
        'sync_action': item['sync_action'] as String,
        'last_modified': item['last_modified'],
        'version': item['version'] ?? 1,
        'data': data,
      };
    }).toList();

    try {
      final results = await _api!.syncPush(entity, records);

      for (final result in results) {
        final localId = result['local_id'] as String?;
        final status = result['status'] as String? ?? '';
        if (localId == null) continue;

        // إيجاد العنصر المقابل في القائمة
        final queueItem = queueItems.firstWhere(
          (item) => item['local_id'] == localId,
          orElse: () => const {},
        );
        if (queueItem.isEmpty) continue;
        final queueId = queueItem['id'] as int;

        switch (status) {
          case 'created':
          case 'updated':
          case 'duplicate':
          case 'skipped':
            final serverId = result['server_id'] as String?;
            await LocalDatabase.markSynced(queueId, serverId: serverId);
            // تحديث حالة المزامنة في جدول الطلبات
            if (entity == 'orders') {
              await OfflineDatabaseService.markOrderAsSynced(localId);
            }
            debugPrint('SyncService: تمت مزامنة $entity:$localId → server:$serverId [$status]');
            break;

          case 'server_wins':
            // السيرفر أحدث — تطبيق بيانات السيرفر محلياً
            final serverData = result['serverData'];
            if (serverData is Map<String, dynamic>) {
              await _applyServerWins(entity, localId, serverData);
            }
            await LocalDatabase.markSynced(queueId);
            debugPrint('SyncService: السيرفر أحدث لـ $entity:$localId');
            break;

          case 'not_found':
          case 'error':
          default:
            await LocalDatabase.incrementRetry(queueId);
            debugPrint('SyncService: فشلت مزامنة $entity:$localId [$status] — زيادة عداد المحاولات');
        }
      }
    } catch (e) {
      // خطأ شبكة — زيادة عداد المحاولات لجميع العناصر في هذه الدفعة
      for (final item in queueItems) {
        await LocalDatabase.incrementRetry(item['id'] as int);
      }
      debugPrint('SyncService: خطأ push لـ $entity: $e');
      rethrow;
    }
  }

  /// تطبيق بيانات السيرفر عند فوزه في حل التعارض.
  static Future<void> _applyServerWins(
    String entity,
    String localId,
    Map<String, dynamic> serverData,
  ) async {
    if (entity == 'orders') {
      final status = serverData['status'] as String?;
      if (status != null) {
        await OfflineDatabaseService.updateOrderStatus(localId, status);
      }
      final isPaid = serverData['isPaid'];
      if (isPaid == true) {
        await OfflineDatabaseService.updateOrderPayment(localId, true);
      }
    }
  }

  // ─── Payment Retry: markOrderPaid for paid-but-unsynced orders ────────────

  /// Retries `markOrderPaid` for orders that are paid locally (is_paid=1,
  /// is_synced=0) and whose INSERT was already confirmed by the server
  /// (server_id exists in sync_queue).  This handles the common offline case:
  /// the order INSERT was eventually pushed, but the markOrderPaid call that
  /// followed either used the wrong (local) UUID or failed due to a network
  /// hiccup — the payment never landed on the server.
  static Future<void> _retryPaidOrders() async {
    if (_api == null) return;
    try {
      final db = await OfflineDatabaseService.database;
      // Find orders that are paid locally but their server hasn't been told yet.
      // Join on sync_queue to get the server-assigned UUID (needed for the API).
      // Only attempt when we have a server_id — no point calling with local UUID.
      final rows = await db.rawQuery('''
        SELECT o.id AS local_id, sq.server_id
        FROM "order" o
        INNER JOIN sync_queue sq
          ON  sq.entity      = 'orders'
          AND sq.local_id    = o.id
          AND sq.server_id   IS NOT NULL
          AND sq.is_synced   = 1
        WHERE o.is_paid   = 1
          AND o.is_synced = 0
        LIMIT 10
      ''');
      for (final row in rows) {
        final localId  = row['local_id']  as String? ?? '';
        final serverId = row['server_id'] as String?;
        if (localId.isEmpty || serverId == null) continue;
        try {
          final result = await _api!.markOrderPaid(serverId, paymentMethod: 'cash');
          if (result != null) {
            await OfflineDatabaseService.markOrderAsSynced(localId);
            debugPrint('SyncService: دفع مؤجل تمت مزامنته order:$localId → server:$serverId');
          }
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('SyncService: خطأ _retryPaidOrders: $e');
    }
  }

  // ─── Pull: جلب التغييرات من السيرفر ───────────────────────

  static Future<void> _pullServerChanges() async {
    if (_api == null) return;

    const entities = [
      'products',
      'categories',
      'customers',
      'areas',
      'drivers',
      'global_extras',
    ];

    for (final entity in entities) {
      try {
        final lastSync = await LocalDatabase.getLastSync(entity);
        final since = lastSync?.toIso8601String() ?? DateTime(2020).toIso8601String();

        final records = await _api!.syncPull(entity, since);
        if (records.isNotEmpty) {
          await _mergeServerRecords(entity, records);
          await LocalDatabase.updateLastSync(entity);
          debugPrint('SyncService: تم سحب ${records.length} سجل $entity من السيرفر');
        }
      } catch (e) {
        debugPrint('SyncService: خطأ pull لـ $entity: $e');
      }
    }
  }

  /// دمج السجلات القادمة من السيرفر مع البيانات المحلية (الأحدث يفوز).
  static Future<void> _mergeServerRecords(
    String entity,
    List<Map<String, dynamic>> serverRecords,
  ) async {
    switch (entity) {
      case 'orders':
        await _mergeOrders(serverRecords);
        break;
      case 'drivers':
        await _mergeDrivers(serverRecords);
        break;
      // البيانات الكتالوجية يديرها السيرفر — نكتفي بتحديث الـ last_sync
      // حتى يعيد BackgroundSyncService جلبها عبر نقاط النهاية الكاملة
      default:
        break;
    }
  }

  /// تحديث بيانات السواقين محلياً من السيرفر — upsert فردي لكل سواق.
  static Future<void> _mergeDrivers(List<Map<String, dynamic>> serverDrivers) async {
    if (_api == null) return;
    for (final driver in serverDrivers) {
      // Server returns branchId (not restaurantId) — branchId IS the restaurant_id
      // column value in local SQLite (backward-compat mapping, branch.id = restaurantId).
      final restaurantId = driver['branchId'] as String?
          ?? driver['restaurantId'] as String?
          ?? '';
      if (restaurantId.isEmpty) continue;
      try {
        await OfflineDatabaseService.saveDriver(driver, restaurantId);
      } catch (e) {
        debugPrint('SyncService: خطأ حفظ سواق ${driver['id']}: $e');
      }
    }
  }

  /// دمج الطلبات: حل التعارض بمبدأ "الأحدث يفوز".
  static Future<void> _mergeOrders(List<Map<String, dynamic>> serverOrders) async {
    for (final serverOrder in serverOrders) {
      final serverId = serverOrder['id'] as String?;
      if (serverId == null) continue;

      // البحث أولاً بـ offlineId (الطلبات المنشأة من POS)
      final offlineId = serverOrder['offlineId'] as String?;
      var lookupId = offlineId ?? serverId;

      var localOrder = await OfflineDatabaseService.getOrderById(lookupId);

      // If offlineId was absent, the server used its own UUID as lookupId.
      // Check sync_queue for a server_id→local_id mapping so we don't insert
      // a duplicate row for a POS order that was already synced.
      if (localOrder == null && lookupId == serverId) {
        final mappedLocalId =
            await LocalDatabase.getLocalIdByServerId('orders', serverId);
        if (mappedLocalId != null && mappedLocalId.isNotEmpty) {
          lookupId = mappedLocalId;
          localOrder = await OfflineDatabaseService.getOrderById(mappedLocalId);
        }
      }

      if (localOrder == null) {
        // طلب جديد من السيرفر (ويب أو جهاز آخر)
        await OfflineDatabaseService.saveOrder({
          ...serverOrder,
          'id': lookupId,
          'branchId': serverOrder['branchId'],
          'isSynced': true,
          'lastModified': _parseTimestamp(serverOrder['updatedAt']),
        });
      } else {
        // تعارض — حل بمبدأ الأحدث يفوز
        final serverTs = _parseTimestamp(serverOrder['updatedAt']);
        final localTs = (localOrder['last_modified'] as int?) ?? 0;

        if (serverTs > localTs) {
          // السيرفر أحدث — تحديث الحالة والدفع محلياً فقط إذا لم يكن محلياً مكتملاً
          final localStatus =
              (localOrder['status'] as String? ?? '').toUpperCase();
          final isPaidLocally = (localOrder['is_paid'] as int? ?? 0) == 1;
          // Don't overwrite a locally-completed+paid order with a stale server status
          if (!isPaidLocally &&
              localStatus != 'COMPLETED' &&
              localStatus != 'CANCELLED') {
            final status = serverOrder['status'] as String?;
            if (status != null) {
              await OfflineDatabaseService.updateOrderStatus(lookupId, status);
            }
          }
          final isPaid = serverOrder['isPaid'];
          if (isPaid == true) {
            await OfflineDatabaseService.updateOrderPayment(lookupId, true);
          }
          debugPrint('SyncService: تحديث محلي من السيرفر order:$lookupId');
        } else {
          // المحلي أحدث أو متساوٍ — ابقَ على البيانات المحلية
          debugPrint('SyncService: البيانات المحلية أحدث order:$lookupId — تخطّي');
        }
      }
    }
  }

  /// تحويل طابع زمني ISO إلى milliseconds.
  static int _parseTimestamp(dynamic value) {
    if (value == null) return 0;
    if (value is int) return value;
    if (value is String) {
      return DateTime.tryParse(value)?.millisecondsSinceEpoch ?? 0;
    }
    return 0;
  }
}

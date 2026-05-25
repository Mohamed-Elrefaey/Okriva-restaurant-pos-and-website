import 'package:flutter/foundation.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'local_database.dart';
import 'socket_service.dart';

/// Manages real-time branch-to-branch synchronisation via Socket.io.
///
/// **Main branch (admin HQ):**
/// - Registers as `main_branch_room` on every socket connect.
/// - Receives `branch:order_received` events and stores them in `branch_orders`.
///
/// **Other branches (cashier POS):**
/// - Registers as `branch_{branchId}` on every socket connect.
/// - Receives `catalog:sync` events and applies them to local SQLite.
/// - Emits `branch:order_created` when a new order is created locally.
///
/// Call [configure] after the user logs in and [start] once at startup.
class BranchSyncService {
  BranchSyncService._();

  static bool _configured = false;
  static bool _isMainBranch = false;
  static String _branchId = '';
  static String _branchName = '';
  static bool _listenersSetup = false;

  static bool get isConfigured => _configured;
  static bool get isMainBranch => _isMainBranch;
  static String get branchId => _branchId;

  // ── Initialisation ─────────────────────────────────────────────────────────

  /// Call once at app startup (before runApp) to wire permanent socket listeners.
  /// Safe to call multiple times — idempotent.
  static void start() {
    if (_listenersSetup) return;
    _listenersSetup = true;

    // Re-register on every socket connect / reconnect
    SocketService.onConnectPermanent(_onSocketConnected);

    // Main branch: store incoming branch orders
    SocketService.onBranchOrderReceived(_handleBranchOrder);

    // Other branches: apply catalog changes from main branch
    SocketService.onCatalogSync(_handleCatalogSync);

    debugPrint('🔧 BranchSyncService: listeners registered');
  }

  /// Configure which branch this device is.
  /// Triggers immediate socket registration if already connected.
  static void configure({
    required bool isMainBranch,
    required String branchId,
    String branchName = '',
  }) {
    if (_configured && _branchId == branchId && _isMainBranch == isMainBranch) return;

    _isMainBranch = isMainBranch;
    _branchId = branchId;
    _branchName = branchName;
    _configured = true;

    // Make sure listeners are set up
    start();

    // If socket is already connected, register immediately
    if (SocketService.isConnected) {
      _register();
    }

    debugPrint('⚙️  BranchSyncService: configured as ${isMainBranch ? "MAIN" : "branch"} ($branchId)');
  }

  // ── Socket event handlers ──────────────────────────────────────────────────

  static void _onSocketConnected() {
    if (_configured && _branchId.isNotEmpty) {
      _register();
    }
  }

  static void _register() {
    if (_isMainBranch) {
      SocketService.registerAsMainBranch(_branchId, _branchName);
    } else {
      SocketService.registerAsBranch(_branchId, _branchName);
    }
  }

  static Future<void> _handleBranchOrder(Map<String, dynamic> orderData) async {
    if (!_isMainBranch) return;
    try {
      await LocalDatabase.insertBranchOrder(orderData);
      debugPrint('📦 BranchSyncService: stored order ${orderData['orderNumber']} from ${orderData['sourceBranchId'] ?? orderData['branchId']}');
    } catch (e) {
      debugPrint('❌ BranchSyncService: failed to store branch order: $e');
    }
  }

  static Future<void> _handleCatalogSync(Map<String, dynamic> syncData) async {
    if (_isMainBranch) return; // Main branch doesn't receive catalog (it sends it)
    try {
      final entity = syncData['entity'] as String? ?? '';
      final action = syncData['action'] as String? ?? '';
      final rawPayload = syncData['payload'];
      if (rawPayload == null || entity.isEmpty) return;

      final payload = rawPayload is Map
          ? Map<String, dynamic>.from(rawPayload)
          : <String, dynamic>{};
      final restaurantId = payload['branchId'] ?? payload['restaurantId'] ?? _branchId;

      switch (entity) {
        case 'products':
          if (action == 'INSERT' || action == 'UPDATE') {
            await OfflineDatabaseService.syncProducts([payload], restaurantId as String);
          }
          break;
        case 'categories':
          if (action == 'INSERT' || action == 'UPDATE') {
            await OfflineDatabaseService.syncCategories([payload], restaurantId as String);
          }
          break;
        case 'areas':
          if (action == 'INSERT' || action == 'UPDATE') {
            await OfflineDatabaseService.syncAreas([payload], restaurantId as String);
          }
          break;
      }

      debugPrint('📡 BranchSyncService: applied catalog sync $action $entity');
    } catch (e) {
      debugPrint('❌ BranchSyncService: catalog sync error: $e');
    }
  }

  // ── Outbound: emit order from this branch ──────────────────────────────────

  /// Called after a new order is created locally on a non-main branch.
  /// Sends the order data to the server which forwards it to main_branch_room.
  static void emitNewOrder(Map<String, dynamic> orderData) {
    if (_isMainBranch) return; // Main branch doesn't need to forward to itself
    final payload = {
      ...orderData,
      'sourceBranchId': _branchId,
      'sourceBranchName': _branchName,
    };
    SocketService.emitBranchOrder(payload);
    debugPrint('📤 BranchSyncService: emitted branch:order_created for ${orderData['orderNumber']}');
  }

  // ── Outbound: emit catalog changes from main branch ─────────────────────────

  /// Called by admin when a product is created or updated.
  static void emitProductSync(
    Map<String, dynamic> product, {
    String action = 'UPDATE',
    String targetBranchId = 'ALL',
  }) {
    if (!_isMainBranch) return;
    SocketService.emitCatalogSync({
      'entity': 'products',
      'action': action,
      'payload': {...product, 'branchId': _branchId},
      'targetBranchId': targetBranchId,
    });
    debugPrint('📡 BranchSyncService: emitting product sync (${product['id']}) → $targetBranchId');
  }

  /// Called by admin when a category is created or updated.
  static void emitCategorySync(
    Map<String, dynamic> category, {
    String action = 'UPDATE',
    String targetBranchId = 'ALL',
  }) {
    if (!_isMainBranch) return;
    SocketService.emitCatalogSync({
      'entity': 'categories',
      'action': action,
      'payload': {...category, 'branchId': _branchId},
      'targetBranchId': targetBranchId,
    });
  }

  /// Called by admin when an area is created or updated.
  static void emitAreaSync(
    Map<String, dynamic> area, {
    String action = 'UPDATE',
    String targetBranchId = 'ALL',
  }) {
    if (!_isMainBranch) return;
    SocketService.emitCatalogSync({
      'entity': 'areas',
      'action': action,
      'payload': {...area, 'branchId': _branchId},
      'targetBranchId': targetBranchId,
    });
  }
}

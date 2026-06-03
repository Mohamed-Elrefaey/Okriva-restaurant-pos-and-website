import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:quickserve_shared/utils/constants.dart';

/// Safely invokes a callback inside a microtask, catching any errors
/// to prevent unhandled exceptions from crashing the app.
void _safeInvoke(void Function() fn, {String label = ''}) {
  Future.microtask(() {
    try {
      fn();
    } catch (e, stack) {
      debugPrint('❌ SocketService: callback error ($label): $e\n$stack');
    }
  });
}

class SocketService {
  static io.Socket? _socket;
  static bool _isConnected = false;
  static String? _currentToken;
  static String? _currentRestaurantId;
  static String? _currentType;
  static final StreamController<bool> _connectionController = StreamController<bool>.broadcast();
  static Stream<bool> get connectionStatus => _connectionController.stream;
  static final List<Function(Map<String, dynamic>)> _newOrderCallbacks = [];
  static final List<Function(Map<String, dynamic>)> _orderStatusCallbacks = [];
  static final List<Function(Map<String, dynamic>)> _webOrdersStatusCallbacks = [];
  static final List<Function(Map<String, dynamic>)> _cancelledCallbacks = [];
  static final List<Function(Map<String, dynamic>)> _forceLogoutCallbacks = [];
  static final List<Function(Map<String, dynamic>)> _orderAcceptedCallbacks = [];
  static final List<Function(Map<String, dynamic>)> _orderRejectedCallbacks = [];
  static final List<Function(Map<String, dynamic>)> _orderCancelledByCustomerCallbacks = [];
  static final List<Function(Map<String, dynamic>)> _orderExpiredCallbacks = [];
  static final List<Function(Map<String, dynamic>)> _orderStatusBroadcastCallbacks = [];
  static final List<Function(Map<String, dynamic>)> _areasUpdatedCallbacks = [];
  static final List<VoidCallback> _connectCallbacks = [];
  static final List<VoidCallback> _disconnectCallbacks = [];

  // ── Permanent callbacks (survive disconnect/reconnect) ──────────────────
  // Used by BranchSyncService which must re-register on every socket connect.
  static final List<VoidCallback> _permanentConnectCallbacks = [];
  static final List<Function(Map<String, dynamic>)> _branchOrderCallbacks = [];
  static final List<Function(Map<String, dynamic>)> _catalogSyncCallbacks = [];

  static bool get isConnected => _isConnected;
  static String? get currentToken => _currentToken;
  static String? get currentRestaurantId => _currentRestaurantId;

  static void connect(String restaurantId, String token, {String type = 'pos'}) {
    if (_socket != null && _isConnected) {
      debugPrint('🔌 Socket already connected, disconnecting first...');
      disconnect();
    }

    _currentToken = token;
    _currentRestaurantId = restaurantId;
    _currentType = type;

    debugPrint('🔌 Connecting socket for restaurant: $restaurantId (type: $type)');

    _socket = io.io(ApiConstants.socketUrl, <String, dynamic>{
      'transports': ['websocket'],
      'autoConnect': false,
      'reconnection': true,
      'reconnectionAttempts': 10,   // stop after 10 attempts (~5 min with max backoff)
      'reconnectionDelay': 2000,
      'reconnectionDelayMax': 30000,
      'query': {
        'restaurantId': restaurantId,
        'type': type,
        'token': token,
      },
      'extraHeaders': {'Authorization': 'Bearer $token'},
    });

    _socket?.onConnect((_) {
      _isConnected = true;
      _connectionController.add(true);
      debugPrint('✅ Socket connected successfully!');
      debugPrint('   Socket ID: ${_socket?.id}');
      debugPrint('   Connected to room: ${type}_$restaurantId');
      _registerServerListeners();
      for (var cb in _permanentConnectCallbacks) { _safeInvoke(cb, label: 'onConnectPermanent'); }
      for (var cb in _connectCallbacks) { _safeInvoke(cb, label: 'onConnect'); }
    });

    _socket?.onDisconnect((_) {
      _isConnected = false;
      _connectionController.add(false);
      debugPrint('❌ Socket disconnected');
      for (var cb in _disconnectCallbacks) { _safeInvoke(cb, label: 'onDisconnect'); }
    });

    _socket?.onConnectError((error) {
      _isConnected = false;
      _connectionController.add(false);
      debugPrint('❌ Socket connection error: $error');
    });

    _socket?.onReconnect((attempt) {
      // socket.io also fires 'connect' on reconnect — callbacks are handled
      // there. Only update state here to avoid double-firing everything.
      _isConnected = true;
      _connectionController.add(true);
      debugPrint('✅ Socket reconnected (attempt $attempt)');
    });

    _socket?.onReconnectAttempt((_) {
      _isConnected = false;
      _connectionController.add(false);
      debugPrint('🔄 Socket reconnecting...');
    });

    _socket?.onReconnectError((error) {
      _isConnected = false;
      _connectionController.add(false);
      debugPrint('❌ Socket reconnect error: $error');
    });

    _socket?.onReconnectFailed((_) {
      _isConnected = false;
      _connectionController.add(false);
      debugPrint('❌ Socket reconnect failed - all attempts exhausted');
    });

    _socket?.onError((error) {
      _isConnected = false;
      _connectionController.add(false);
      debugPrint('❌ Socket error: $error');
    });

    _socket?.connect();
  }

  static void _registerServerListeners() {
    // Always off() first to prevent duplicate listeners on reconnect
    _socket?.off('web_order:new');
    _socket?.on('web_order:new', (data) {
      debugPrint('📦 Socket event: web_order:new received');
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        for (var callback in _newOrderCallbacks) {
          final cb = callback;
          _safeInvoke(() => cb(map), label: 'web_order:new');
        }
      }
    });

    _socket?.off('order:push');
    _socket?.on('order:push', (data) {
      debugPrint('📦 Socket event: order:push received');
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        if (map['type'] == 'NEW_ORDER' && map['order'] is Map && map['order']['source'] == 'WEB') {
          for (var callback in _newOrderCallbacks) {
            final cb = callback;
            _safeInvoke(() => cb(map), label: 'order:push');
          }
        }
      }
    });

    _socket?.off('order:status_updated');
    _socket?.on('order:status_updated', (data) {
      debugPrint('📦 Socket event: order:status_updated received');
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        for (var callback in _orderStatusCallbacks) {
          final cb = callback;
          _safeInvoke(() => cb(map), label: 'order:status_updated');
        }
      }
    });

    _socket?.off('web_order:accepted');
    _socket?.on('web_order:accepted', (data) {
      debugPrint('📦 Socket event: web_order:accepted received');
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        for (var callback in _orderStatusCallbacks) {
          final cb = callback;
          _safeInvoke(() => cb(map), label: 'web_order:accepted');
        }
      }
    });

    _socket?.off('web_order:rejected');
    _socket?.on('web_order:rejected', (data) {
      debugPrint('📦 Socket event: web_order:rejected received');
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        for (var callback in _orderStatusCallbacks) {
          final cb = callback;
          _safeInvoke(() => cb(map), label: 'web_order:rejected');
        }
      }
    });

    _socket?.off('web_orders_status_changed');
    _socket?.on('web_orders_status_changed', (data) {
      debugPrint('📦 Socket event: web_orders_status_changed received');
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        for (var callback in _webOrdersStatusCallbacks) {
          final cb = callback;
          _safeInvoke(() => cb(map), label: 'web_orders_status_changed');
        }
      }
    });

    _socket?.off('order:cancelled');
    _socket?.on('order:cancelled', (data) {
      debugPrint('🚫 Socket event: order:cancelled received');
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        for (var callback in _cancelledCallbacks) {
          final cb = callback;
          _safeInvoke(() => cb(map), label: 'order:cancelled');
        }
      }
    });

    _socket?.off('order:accepted');
    _socket?.on('order:accepted', (data) {
      debugPrint('✅ Socket: order:accepted received');
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        for (var callback in _orderAcceptedCallbacks) {
          _safeInvoke(() => callback(map), label: 'order:accepted');
        }
      }
    });

    _socket?.off('order:rejected');
    _socket?.on('order:rejected', (data) {
      debugPrint('❌ Socket: order:rejected received');
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        for (var callback in _orderRejectedCallbacks) {
          _safeInvoke(() => callback(map), label: 'order:rejected');
        }
      }
    });

    _socket?.off('order:cancelled_by_customer');
    _socket?.on('order:cancelled_by_customer', (data) {
      debugPrint('🚫 Socket: order:cancelled_by_customer received');
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        for (var callback in _orderCancelledByCustomerCallbacks) {
          _safeInvoke(() => callback(map), label: 'order:cancelled_by_customer');
        }
      }
    });

    _socket?.off('order:expired');
    _socket?.on('order:expired', (data) {
      debugPrint('⏰ Socket: order:expired received');
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        for (var callback in _orderExpiredCallbacks) {
          _safeInvoke(() => callback(map), label: 'order:expired');
        }
      }
    });

    _socket?.off('order:status:broadcast');
    _socket?.on('order:status:broadcast', (data) {
      debugPrint('📡 Socket: order:status:broadcast received');
      final map = data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
      for (var callback in _orderStatusBroadcastCallbacks) {
        _safeInvoke(() => callback(map), label: 'order:status:broadcast');
      }
    });

    _socket?.off('areas:updated');
    _socket?.on('areas:updated', (data) {
      debugPrint('📡 Socket: areas:updated received');
      final map = data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
      for (var callback in _areasUpdatedCallbacks) {
        _safeInvoke(() => callback(map), label: 'areas:updated');
      }
    });

    _socket?.off('force_logout');
    _socket?.on('force_logout', (data) {
      debugPrint('🔴 Force logout received: ${data['reason']}');
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        for (var callback in _forceLogoutCallbacks) {
          final cb = callback;
          _safeInvoke(() => cb(map), label: 'force_logout');
        }
      }
    });

    // ── Branch-to-branch events ─────────────────────────────────────────────

    _socket?.off('branch:order_received');
    _socket?.on('branch:order_received', (data) {
      debugPrint('📦 Socket: branch:order_received');
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        for (var callback in _branchOrderCallbacks) {
          _safeInvoke(() => callback(map), label: 'branch:order_received');
        }
      }
    });

    _socket?.off('catalog:sync');
    _socket?.on('catalog:sync', (data) {
      debugPrint('📡 Socket: catalog:sync received');
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        for (var callback in _catalogSyncCallbacks) {
          _safeInvoke(() => callback(map), label: 'catalog:sync');
        }
      }
    });
  }

  static void onConnect(VoidCallback callback) {
    _connectCallbacks.add(callback);
  }

  static void onDisconnect(VoidCallback callback) {
    _disconnectCallbacks.add(callback);
  }

  static void onNewOrder(Function(Map<String, dynamic>) callback) {
    _newOrderCallbacks.add(callback);
  }

  static void onOrderStatus(Function(Map<String, dynamic>) callback) {
    _orderStatusCallbacks.add(callback);
  }

  static void onWebOrdersStatus(Function(Map<String, dynamic>) callback) {
    _webOrdersStatusCallbacks.add(callback);
  }

  static void onForceLogout(Function(Map<String, dynamic>) callback) {
    _forceLogoutCallbacks.add(callback);
  }

  static void onOrderCancelled(Function(Map<String, dynamic>) callback) {
    _cancelledCallbacks.add(callback);
  }

  static void onOrderAccepted(Function(Map<String, dynamic>) callback) {
    _orderAcceptedCallbacks.add(callback);
  }

  static void onOrderRejected(Function(Map<String, dynamic>) callback) {
    _orderRejectedCallbacks.add(callback);
  }

  static void onOrderCancelledByCustomer(Function(Map<String, dynamic>) callback) {
    _orderCancelledByCustomerCallbacks.add(callback);
  }

  static void onOrderExpired(Function(Map<String, dynamic>) callback) {
    _orderExpiredCallbacks.add(callback);
  }

  static void onOrderStatusBroadcast(Function(Map<String, dynamic>) callback) {
    _orderStatusBroadcastCallbacks.add(callback);
  }

  static void onAreasUpdated(Function(Map<String, dynamic>) callback) {
    _areasUpdatedCallbacks.add(callback);
  }

  static void on(String event, Function(dynamic) callback) {
    _socket?.on(event, (data) {
      debugPrint('📡 Socket event received: $event');
      callback(data);
    });
  }

  static void off(String event) {
    _socket?.off(event);
  }

  static void emit(String event, dynamic data) {
    _socket?.emit(event, data);
  }

  static void removeCallback(Function(Map<String, dynamic>) callback) {
    _newOrderCallbacks.remove(callback);
    _orderStatusCallbacks.remove(callback);
    _webOrdersStatusCallbacks.remove(callback);
    _cancelledCallbacks.remove(callback);
    _forceLogoutCallbacks.remove(callback);
    _orderAcceptedCallbacks.remove(callback);
    _orderRejectedCallbacks.remove(callback);
    _orderCancelledByCustomerCallbacks.remove(callback);
    _orderExpiredCallbacks.remove(callback);
    _orderStatusBroadcastCallbacks.remove(callback);
    _areasUpdatedCallbacks.remove(callback);
  }

  static void removeConnectCallback(VoidCallback callback) {
    _connectCallbacks.remove(callback);
    _permanentConnectCallbacks.remove(callback);
  }

  static void removeDisconnectCallback(VoidCallback callback) {
    _disconnectCallbacks.remove(callback);
  }

  // ── Branch-to-branch API ──────────────────────────────────────────────────

  /// Register permanently called on every connect — survives disconnect().
  static void onConnectPermanent(VoidCallback callback) {
    if (!_permanentConnectCallbacks.contains(callback)) {
      _permanentConnectCallbacks.add(callback);
    }
  }

  /// Listen for orders forwarded from other branches (main branch only).
  static void onBranchOrderReceived(Function(Map<String, dynamic>) callback) {
    if (!_branchOrderCallbacks.contains(callback)) {
      _branchOrderCallbacks.add(callback);
    }
  }

  /// Listen for catalog sync events from main branch (other branches only).
  static void onCatalogSync(Function(Map<String, dynamic>) callback) {
    if (!_catalogSyncCallbacks.contains(callback)) {
      _catalogSyncCallbacks.add(callback);
    }
  }

  /// Emit branch registration as main branch (admin HQ).
  static void registerAsMainBranch(String branchId, String branchName) {
    _socket?.emit('register_main_branch', {
      'branchId': branchId,
      'branchName': branchName,
    });
    debugPrint('🏢 SocketService: register_main_branch emitted for $branchId');
  }

  /// Emit branch registration as a regular branch (cashier POS).
  static void registerAsBranch(String branchId, String branchName) {
    _socket?.emit('register_branch', {
      'branchId': branchId,
      'branchName': branchName,
    });
    debugPrint('🏪 SocketService: register_branch emitted for $branchId');
  }

  /// Emit a newly created order to the server for forwarding to main branch.
  static void emitBranchOrder(Map<String, dynamic> orderData) {
    _socket?.emit('branch:order_created', orderData);
  }

  /// Emit a catalog change from main branch to target branches.
  static void emitCatalogSync(Map<String, dynamic> syncData) {
    _socket?.emit('catalog:sync', syncData);
  }

  // ─────────────────────────────────────────────────────────────────────────

  /// Update the token used by the socket without reconnecting
  static void refreshToken(String newToken) {
    _currentToken = newToken;
    if (_socket?.connected == true) {
      debugPrint('🔄 Refreshing socket token');
      _socket?.emit('refresh_token', {'token': newToken});
    } else {
      debugPrint('⚠️ Socket not connected — reconnecting with new token');
      if (_currentRestaurantId != null && _currentType != null) {
        disconnect();
        connect(_currentRestaurantId!, newToken, type: _currentType!);
      }
    }
  }

  static void disconnect() {
    _socket?.dispose();
    _socket = null;
    _isConnected = false;
    _currentRestaurantId = null;
    _currentToken = null;
    _currentType = null;
    _newOrderCallbacks.clear();
    _orderStatusCallbacks.clear();
    _webOrdersStatusCallbacks.clear();
    _cancelledCallbacks.clear();
    _forceLogoutCallbacks.clear();
    _orderAcceptedCallbacks.clear();
    _orderRejectedCallbacks.clear();
    _orderCancelledByCustomerCallbacks.clear();
    _orderExpiredCallbacks.clear();
    _orderStatusBroadcastCallbacks.clear();
    _areasUpdatedCallbacks.clear();
    _connectCallbacks.clear();
    _disconnectCallbacks.clear();
    _connectionController.add(false);
    // NOTE: _permanentConnectCallbacks, _branchOrderCallbacks, and
    // _catalogSyncCallbacks are intentionally kept — BranchSyncService
    // must survive login/logout cycles.
    debugPrint('🔌 Socket disconnected and cleaned up');
  }
}

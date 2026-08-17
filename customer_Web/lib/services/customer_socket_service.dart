import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:quickserve_shared/utils/constants.dart';
import 'package:quickserve_shared/models/web_order_model.dart';
import 'package:quickserve_shared/utils/log.dart';

class CustomerSocketService {
  static io.Socket? _socket;
  static bool _isConnected = false;
  static Timer? _reconnectTimer;

  /// The order this client is tracking. Order events are broadcast to ALL
  /// connected customers, so we must ignore any event whose order id doesn't
  /// match — otherwise one customer sees another customer's order.
  static String? _currentOrderId;

  /// Parses an order event and forwards it only if it belongs to [_currentOrderId].
  static void _handleOrderEvent(dynamic data, String label) {
    if (data is! Map) return;
    try {
      final map = Map<String, dynamic>.from(data);
      final raw = map['webOrder'] ?? data;
      final rawMap = Map<String, dynamic>.from(raw as Map);
      final eventId =
          (map['orderId'] ?? rawMap['id'] ?? rawMap['orderId'])?.toString();
      if (_currentOrderId != null &&
          eventId != null &&
          eventId != _currentOrderId) {
        Log.d('CustomerSocket', '↩️ Ignoring $label for $eventId (tracking $_currentOrderId)');
        return;
      }
      _orderStatusController.add(WebOrder.fromJson(rawMap));
    } catch (e) {
      Log.e('CustomerSocket', '❌ Failed to parse $label: $e');
    }
  }

  static final StreamController<WebOrder> _orderStatusController =
      StreamController<WebOrder>.broadcast();
  static Stream<WebOrder> get onOrderStatus => _orderStatusController.stream;

  static bool get isConnected => _isConnected;

  static void connect(String orderId) {
    disconnect();
    _currentOrderId = orderId;

    final query = <String, String>{
      'type': 'customer',
      'orderId': orderId,
    };

    _socket = io.io(ApiConstants.socketUrl, <String, dynamic>{
      // 'polling' first — see restaurant_menu_provider.dart for rationale.
      'transports': ['polling', 'websocket'],
      'autoConnect': false,
      'reconnection': true,
      'reconnectionAttempts': 10,
      'reconnectionDelay': 1000,
      'reconnectionDelayMax': 5000,
      'timeout': 20000,
      'query': query,
    });

    _socket?.onConnect((_) {
      _isConnected = true;
      Log.d('CustomerSocket', '✅ Customer socket connected for order $orderId');
    });

    _socket?.onDisconnect((_) {
      _isConnected = false;
      Log.e('CustomerSocket', '❌ Customer socket disconnected');
    });

    _socket?.onConnectError((error) {
      _isConnected = false;
      Log.e('CustomerSocket', '❌ Customer socket error: $error');
    });

    _socket?.on('web_order:status', (data) {
      Log.d('CustomerSocket', '📦 Socket: web_order:status received');
      _handleOrderEvent(data, 'web_order:status');
    });

    _socket?.on('web_order:accepted', (data) {
      Log.d('CustomerSocket', '✅ Socket: web_order:accepted received');
      _handleOrderEvent(data, 'web_order:accepted');
    });

    _socket?.on('web_order:rejected', (data) {
      Log.e('CustomerSocket', '❌ Socket: web_order:rejected received');
      _handleOrderEvent(data, 'web_order:rejected');
    });

    _socket?.on('web_order:completed', (data) {
      Log.d('CustomerSocket', '🏁 Socket: web_order:completed received');
      _handleOrderEvent(data, 'web_order:completed');
    });

    _socket?.on('order:cancelled', (data) {
      Log.d('CustomerSocket', '🚫 Socket: order:cancelled received');
      _handleOrderEvent(data, 'order:cancelled');
    });

    _socket?.connect();
  }

  static void disconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _socket?.disconnect();
    _socket?.dispose();
    _socket = null;
    _isConnected = false;
  }

  static void dispose() {
    disconnect();
    _orderStatusController.close();
  }
}

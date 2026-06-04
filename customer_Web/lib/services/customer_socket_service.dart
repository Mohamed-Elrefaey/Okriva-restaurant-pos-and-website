import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:quickserve_shared/utils/constants.dart';
import 'package:quickserve_shared/models/web_order_model.dart';

class CustomerSocketService {
  static io.Socket? _socket;
  static bool _isConnected = false;
  static Timer? _reconnectTimer;

  static final StreamController<WebOrder> _orderStatusController =
      StreamController<WebOrder>.broadcast();
  static Stream<WebOrder> get onOrderStatus => _orderStatusController.stream;

  static bool get isConnected => _isConnected;

  static void connect(String orderId, {String? restaurantSlug}) {
    disconnect();

    final query = <String, String>{
      'type': 'customer',
      'orderId': orderId,
    };
    if (restaurantSlug != null) {
      query['restaurantSlug'] = restaurantSlug;
    }

    _socket = io.io(ApiConstants.socketUrl, <String, dynamic>{
      'transports': ['websocket'],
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
      debugPrint('✅ Customer socket connected for order $orderId');
    });

    _socket?.onDisconnect((_) {
      _isConnected = false;
      debugPrint('❌ Customer socket disconnected');
    });

    _socket?.onConnectError((error) {
      _isConnected = false;
      debugPrint('❌ Customer socket error: $error');
    });

    _socket?.on('web_order:status', (data) {
      debugPrint('📦 Socket: web_order:status received');
      if (data is Map) {
        try {
          final map = Map<String, dynamic>.from(data);
          final raw = map['webOrder'] ?? data;
          final order = WebOrder.fromJson(Map<String, dynamic>.from(raw as Map));
          _orderStatusController.add(order);
        } catch (e) {
          debugPrint('❌ Failed to parse web_order:status: $e');
        }
      }
    });

    _socket?.on('web_order:accepted', (data) {
      debugPrint('✅ Socket: web_order:accepted received');
      if (data is Map) {
        try {
          final map = Map<String, dynamic>.from(data);
          final raw = map['webOrder'] ?? data;
          final order = WebOrder.fromJson(Map<String, dynamic>.from(raw as Map));
          _orderStatusController.add(order);
        } catch (e) {
          debugPrint('❌ Failed to parse web_order:accepted: $e');
        }
      }
    });

    _socket?.on('web_order:rejected', (data) {
      debugPrint('❌ Socket: web_order:rejected received');
      if (data is Map) {
        try {
          final map = Map<String, dynamic>.from(data);
          final raw = map['webOrder'] ?? data;
          final order = WebOrder.fromJson(Map<String, dynamic>.from(raw as Map));
          _orderStatusController.add(order);
        } catch (e) {
          debugPrint('❌ Failed to parse web_order:rejected: $e');
        }
      }
    });

    _socket?.on('web_order:completed', (data) {
      debugPrint('🏁 Socket: web_order:completed received');
      if (data is Map) {
        try {
          final map = Map<String, dynamic>.from(data);
          final raw = map['webOrder'] ?? data;
          final order = WebOrder.fromJson(Map<String, dynamic>.from(raw as Map));
          _orderStatusController.add(order);
        } catch (e) {
          debugPrint('❌ Failed to parse web_order:completed: $e');
        }
      }
    });

    _socket?.on('order:cancelled', (data) {
      debugPrint('🚫 Socket: order:cancelled received');
      if (data is Map) {
        try {
          final map = Map<String, dynamic>.from(data);
          final raw = map['webOrder'] ?? data;
          if (raw is Map) {
            final order = WebOrder.fromJson(Map<String, dynamic>.from(raw));
            _orderStatusController.add(order);
          }
        } catch (e) {
          debugPrint('❌ Failed to parse order:cancelled: $e');
        }
      }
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

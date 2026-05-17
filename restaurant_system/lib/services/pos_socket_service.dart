import 'dart:ui';
import 'package:socket_io_client/socket_io_client.dart' as io;

class PosSocketService {
  io.Socket? _socket;

  void connect({
    required String deviceId,
    required String restaurantId,
    required String token,
    required Function(Map<String, dynamic>) onNewOrder,
    required Function(Map<String, dynamic>) onOrderStatusUpdate,
    required VoidCallback onConnected,
    required VoidCallback onDisconnected,
    Function(Map<String, dynamic>)? onWebOrderNew,
    Function(Map<String, dynamic>)? onWebOrderAccepted,
    Function(Map<String, dynamic>)? onWebOrderRejected,
    Function(Map<String, dynamic>)? onOrderPaid,
  }) {
    _socket = io.io('http://localhost:4000', <String, dynamic>{
      'transports': ['websocket'],
      'query': {
        'deviceId': deviceId,
        'restaurantId': restaurantId,
        'type': 'pos',
        'token': token,
      },
    });

    _socket?.onConnect((_) => onConnected());
    _socket?.onDisconnect((_) => onDisconnected());
    _socket?.on(
      'order:push',
      (data) => onNewOrder(Map<String, dynamic>.from(data)),
    );
    _socket?.on(
      'order:status:broadcast',
      (data) => onOrderStatusUpdate(Map<String, dynamic>.from(data)),
    );
    _socket?.on(
      'order:paid',
      (data) => onOrderPaid?.call(Map<String, dynamic>.from(data)),
    );
    _socket?.on(
      'web_order:new',
      (data) => onWebOrderNew?.call(Map<String, dynamic>.from(data)),
    );
    _socket?.on(
      'web_order:accepted',
      (data) => onWebOrderAccepted?.call(Map<String, dynamic>.from(data)),
    );
    _socket?.on(
      'web_order:rejected',
      (data) => onWebOrderRejected?.call(Map<String, dynamic>.from(data)),
    );
  }

  void disconnect() {
    _socket?.disconnect();
    _socket = null;
  }

  void emit(String event, dynamic data) {
    _socket?.emit(event, data);
  }

  void on(String event, Function(dynamic) handler) {
    _socket?.on(event, handler);
  }
}

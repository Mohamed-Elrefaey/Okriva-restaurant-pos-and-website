import 'dart:async';
import 'package:flutter/material.dart';
import 'package:restaurant_system/services/socket_service.dart';

class ConnectionProvider extends ChangeNotifier {
  bool _isConnected = false;
  StreamSubscription<bool>? _subscription;

  ConnectionProvider() {
    _subscription = SocketService.connectionStatus.listen((connected) {
      if (_isConnected != connected) {
        _isConnected = connected;
        notifyListeners();
        debugPrint(
          '🔌 Connection status changed to: ${connected ? "متصل" : "غير متصل"}',
        );
      }
    });
    _isConnected = SocketService.isConnected;
  }

  bool get isConnected => _isConnected;

  /// Check current socket state and attempt reconnect if disconnected.
  void checkConnection() {
    final connected = SocketService.isConnected;
    if (_isConnected != connected) {
      _isConnected = connected;
      notifyListeners();
    }
    // If socket thinks it's disconnected but we have saved credentials,
    // force a reconnection attempt.
    if (!connected) {
      debugPrint('🔌 ConnectionProvider: socket disconnected, attempting reconnect...');
      SocketService.reconnect();
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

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

  void checkConnection() {
    final connected = SocketService.isConnected;
    if (_isConnected != connected) {
      _isConnected = connected;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

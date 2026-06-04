import 'package:flutter/material.dart';

class WebOrdersStatusState {
  final bool isAvailable;
  final bool acceptingWebOrders;
  final bool isPosConnected;
  final bool isLoading;

  const WebOrdersStatusState({
    this.isAvailable = false,
    this.acceptingWebOrders = false,
    this.isPosConnected = false,
    this.isLoading = false,
  });

  WebOrdersStatusState copyWith({
    bool? isAvailable,
    bool? acceptingWebOrders,
    bool? isPosConnected,
    bool? isLoading,
  }) {
    return WebOrdersStatusState(
      isAvailable: isAvailable ?? this.isAvailable,
      acceptingWebOrders: acceptingWebOrders ?? this.acceptingWebOrders,
      isPosConnected: isPosConnected ?? this.isPosConnected,
      isLoading: isLoading ?? this.isLoading,
    );
  }
}

class WebOrdersStatusNotifier extends ChangeNotifier {
  WebOrdersStatusState _state = const WebOrdersStatusState();

  WebOrdersStatusState get state => _state;

  void updateFromSocketEvent(Map<String, dynamic> data) {
    final acceptingWebOrders = data['acceptingWebOrders'] as bool? ?? false;
    final isPosConnected = data['isPosConnected'] as bool? ?? false;
    _state = _state.copyWith(
      acceptingWebOrders: acceptingWebOrders,
      isPosConnected: isPosConnected,
      isAvailable: acceptingWebOrders && isPosConnected,
    );
    notifyListeners();
  }

  void updateFromHttpResponse({
    required bool acceptingWebOrders,
    required bool isPosConnected,
  }) {
    _state = _state.copyWith(
      acceptingWebOrders: acceptingWebOrders,
      isPosConnected: isPosConnected,
      isAvailable: acceptingWebOrders && isPosConnected,
      isLoading: false,
    );
    notifyListeners();
  }

  void setLoading() {
    _state = _state.copyWith(isLoading: true);
    notifyListeners();
  }

  void reset() {
    _state = const WebOrdersStatusState();
    notifyListeners();
  }
}

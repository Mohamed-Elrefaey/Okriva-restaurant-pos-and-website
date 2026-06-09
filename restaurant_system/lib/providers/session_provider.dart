import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/session_model.dart';
import 'package:quickserve_shared/services/api_service.dart';

class SessionProvider extends ChangeNotifier {
  final ApiService _apiService;
  CashierSession? _currentSession;

  SessionProvider(this._apiService);

  CashierSession? get currentSession => _currentSession;
  bool get hasOpenSession =>
      _currentSession != null && _currentSession!.status == 'OPEN';

  Future<bool> openSession(double openingBalance) async {
    try {
      final session = await _apiService.openSession(openingBalance);
      if (session != null) {
        _currentSession = session;
        notifyListeners();
        return true;
      }
    } catch (e) {
      // TODO: handle error
    }
    return false;
  }

  Future<bool> closeSession(double closingBalance, String? notes) async {
    if (_currentSession == null) return false;
    try {
      final session = await _apiService.closeSession(
        _currentSession!.id,
        closingBalance,
        notes: notes,
      );
      if (session != null) {
        _currentSession = session;
        notifyListeners();
        return true;
      }
    } catch (e) {
      // TODO: handle error
    }
    return false;
  }
}

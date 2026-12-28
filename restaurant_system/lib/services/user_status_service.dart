import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import 'package:quickserve_shared/utils/log.dart';

class UserStatusService {
  static UserStatusService? _instance;
  static UserStatusService get instance => _instance ??= UserStatusService._();

  UserStatusService._();

  Timer? _checkTimer;
  String? _currentUserId;
  bool _isLoggingOut = false;

  void startMonitoring(String userId) {
    _currentUserId = userId;
    _isLoggingOut = false;
    _checkTimer?.cancel();
    _checkTimer = Timer.periodic(const Duration(seconds: 30), (_) async {
      await _checkUserStatus();
    });
    Log.d(
      'UserStatus',
      'UserStatusService: monitoring started for user $userId',
    );
  }

  Future<void> _checkUserStatus() async {
    if (_isLoggingOut || _currentUserId == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('device_branch_token');
      if (token == null || token.isEmpty) return;

      final response = await http
          .get(
            Uri.parse('${UrlHelper.getApiUrl()}/users/me/status'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final isActive = data['isActive'] as bool? ?? true;
        if (!isActive) {
          Log.d(
            'UserStatus',
            'UserStatusService: user $_currentUserId is now inactive — logging out',
          );
          await _handleUserDisabled();
        }
      }
    } catch (e) {
      Log.e('UserStatus', 'UserStatusService: status check failed: $e');
    }
  }

  Future<void> _handleUserDisabled() async {
    if (_isLoggingOut) return;
    _isLoggingOut = true;
    stopMonitoring();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('device_branch_token');
      await prefs.remove('current_user');
    } catch (e) {
      Log.e('UserStatus', 'UserStatusService: clear session error: $e');
    }
  }

  void stopMonitoring() {
    _checkTimer?.cancel();
    _checkTimer = null;
    _currentUserId = null;
    Log.d('UserStatus', 'UserStatusService: monitoring stopped');
  }
}

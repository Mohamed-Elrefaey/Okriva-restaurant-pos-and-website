import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../services/developer_auth_service.dart';
import 'developer_login_screen.dart';
import 'developer_users_screen.dart';

class DeveloperDashboardScreen extends StatelessWidget {
  const DeveloperDashboardScreen({super.key});

  void _showLogoutDialog(BuildContext context, DeveloperAuthService auth) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('تسجيل الخروج'),
        content: const Text('هل تريد تسجيل الخروج من لوحة المطور؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: () {
              auth.logout();
              Navigator.of(context).pop();
            },
            child: const Text('تسجيل خروج'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final authService = context.watch<DeveloperAuthService>();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (!authService.isAuthenticated) {
      return DeveloperLoginScreen(
        onAuthenticated: () {
          // DeveloperAuthService.notifyListeners() will trigger a rebuild
          // via context.watch above, so no navigation needed.
        },
      );
    }

    final remaining = authService.remainingSessionTime;
    final remainingStr = remaining != null
        ? '${remaining.inMinutes.toString().padLeft(2, '0')}:${(remaining.inSeconds % 60).toString().padLeft(2, '0')}'
        : '--:--';

    return Scaffold(
      appBar: AppBar(
        title: const Text('لوحة المطور'),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.timer,
                  size: 16,
                  color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                ),
                const SizedBox(width: 4),
                Text(
                  remainingStr,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'تسجيل الخروج',
            onPressed: () => _showLogoutDialog(context, authService),
          ),
        ],
      ),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.admin_panel_settings,
              size: 80,
              color: Color(0xFF4F46E5),
            ),
            const SizedBox(height: 20),
            const Text(
              'مرحباً بك في لوحة المطور',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'يمكنك إدارة المستخدمين وإعدادات النظام',
              style: TextStyle(color: Colors.grey.shade600),
            ),
            const SizedBox(height: 40),
            ElevatedButton.icon(
              onPressed: () {
                authService.onUserActivity();
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const DeveloperUsersScreen(),
                  ),
                );
              },
              icon: const Icon(Icons.people),
              label: const Text('إدارة المستخدمين'),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 32,
                  vertical: 14,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

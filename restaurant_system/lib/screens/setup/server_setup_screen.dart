import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/utils/url_helper.dart';

import '../../services/local_database.dart';
import 'package:quickserve_shared/utils/log.dart';

class ServerSetupScreen extends StatefulWidget {
  final VoidCallback onConfigured;
  const ServerSetupScreen({required this.onConfigured, super.key});

  @override
  State<ServerSetupScreen> createState() => _ServerSetupScreenState();
}

class _ServerSetupScreenState extends State<ServerSetupScreen> {
  final _ipCtrl = TextEditingController(text: '192.168.1.');
  final _portCtrl = TextEditingController(text: '5000');

  bool _testing = false;
  bool _success = false;
  String _message = '';

  @override
  void dispose() {
    _ipCtrl.dispose();
    _portCtrl.dispose();
    super.dispose();
  }

  String get _serverUrl =>
      'http://${_ipCtrl.text.trim()}:${_portCtrl.text.trim()}';

  Future<void> _testConnection() async {
    final url = _serverUrl;
    if (_ipCtrl.text.trim().isEmpty || _portCtrl.text.trim().isEmpty) {
      setState(() {
        _message = '❌ أدخل الـ IP والـ Port أولاً';
        _success = false;
      });
      return;
    }
    setState(() {
      _testing = true;
      _message = 'جاري الاتصال...';
      _success = false;
    });
    try {
      final res = await http
          .get(Uri.parse('$url/health'))
          .timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        setState(() {
          _testing = false;
          _success = true;
          _message = '✅ تم الاتصال بالسيرفر بنجاح';
        });
      } else {
        setState(() {
          _testing = false;
          _message = '❌ السيرفر رد بخطأ ${res.statusCode}';
        });
      }
    } catch (_) {
      setState(() {
        _testing = false;
        _message = '❌ تعذر الاتصال — تأكد من الـ IP والشبكة';
      });
    }
  }

  Future<void> _save() async {
    if (!_success) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('اختبر الاتصال أولاً'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    final url = _serverUrl;
    setState(() {
      _testing = true;
      _message = 'جاري مزامنة المستخدمين...';
    });

    try {
      // Persist URL and setup flag
      await OfflineDatabaseService.savePreference('server_url', url);
      await OfflineDatabaseService.savePreference('setup_complete', '1');
      UrlHelper.setOverride(url);

      // Sync users from server so PINs work on login screen
      final synced = await LocalDatabase.syncUsersFromServerDirect(url);
      Log.d('ServerSetup', 'ServerSetupScreen: sync result=$synced, url=$url');
    } catch (e) {
      Log.e('ServerSetup', 'ServerSetupScreen: save error: $e');
    }

    if (!mounted) return;
    setState(() {
      _testing = false;
    });
    widget.onConfigured();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Container(
              padding: const EdgeInsets.all(32),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Center(
                    child: Icon(
                      Icons.restaurant,
                      color: Colors.orange,
                      size: 48,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Center(
                    child: Text(
                      'RestoPOS',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Center(
                    child: Text(
                      'إعداد الاتصال بالسيرفر',
                      style: TextStyle(
                        color: Colors.grey.shade400,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  const SizedBox(height: 32),

                  // IP field
                  Text(
                    'IP السيرفر',
                    style: TextStyle(
                      color: Colors.grey.shade300,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _ipCtrl,
                    textAlign: TextAlign.left,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontFamily: 'monospace',
                    ),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[\d.]')),
                    ],
                    onChanged: (_) => setState(() {
                      _success = false;
                      _message = '';
                    }),
                    decoration: InputDecoration(
                      hintText: '192.168.1.6',
                      hintStyle: TextStyle(color: Colors.grey.shade600),
                      filled: true,
                      fillColor: const Color(0xFF0F172A),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(
                          color: Colors.orange,
                          width: 1.5,
                        ),
                      ),
                      prefixIcon: const Icon(
                        Icons.router,
                        color: Colors.grey,
                        size: 20,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Port field
                  Text(
                    'البورت',
                    style: TextStyle(
                      color: Colors.grey.shade300,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _portCtrl,
                    textAlign: TextAlign.left,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontFamily: 'monospace',
                    ),
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (_) => setState(() {
                      _success = false;
                      _message = '';
                    }),
                    decoration: InputDecoration(
                      hintText: '5000',
                      hintStyle: TextStyle(color: Colors.grey.shade600),
                      filled: true,
                      fillColor: const Color(0xFF0F172A),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(
                          color: Colors.orange,
                          width: 1.5,
                        ),
                      ),
                      prefixIcon: const Icon(
                        Icons.numbers,
                        color: Colors.grey,
                        size: 20,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // URL preview
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: AnimatedBuilder(
                      animation: Listenable.merge([_ipCtrl, _portCtrl]),
                      builder: (_, _) => Text(
                        _serverUrl,
                        style: const TextStyle(
                          color: Color(0xFF60A5FA),
                          fontFamily: 'monospace',
                          fontSize: 12,
                        ),
                        textDirection: TextDirection.ltr,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Status message
                  if (_message.isNotEmpty) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: _success
                            ? Colors.green.withValues(alpha: 0.1)
                            : Colors.red.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: _success
                              ? Colors.green.withValues(alpha: 0.3)
                              : Colors.red.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Text(
                        _message,
                        style: TextStyle(
                          color: _success
                              ? Colors.green.shade400
                              : Colors.red.shade400,
                          fontSize: 13,
                        ),
                        textAlign: TextAlign.right,
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Test button
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _testing ? null : _testConnection,
                      icon: _testing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.blue,
                              ),
                            )
                          : const Icon(Icons.wifi_tethering, size: 18),
                      label: Text(
                        _testing ? 'جاري الاختبار...' : 'اختبار الاتصال',
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.blue,
                        side: const BorderSide(color: Colors.blue),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Save button
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: (_success && !_testing) ? _save : null,
                      icon: const Icon(Icons.check, size: 18),
                      label: const Text('حفظ والمتابعة'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.orange,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: Colors.grey.shade800,
                        disabledForegroundColor: Colors.grey.shade500,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

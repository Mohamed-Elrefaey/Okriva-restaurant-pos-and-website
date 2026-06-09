import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../services/developer_auth_service.dart';

class DeveloperLoginScreen extends StatefulWidget {
  final VoidCallback? onAuthenticated;

  const DeveloperLoginScreen({super.key, this.onAuthenticated});

  @override
  State<DeveloperLoginScreen> createState() => _DeveloperLoginScreenState();
}

class _DeveloperLoginScreenState extends State<DeveloperLoginScreen> {
  final _passwordCtrl = TextEditingController();
  final _focusNode = FocusNode();
  bool _isLoading = false;
  String? _error;

  @override
  void dispose() {
    _passwordCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _authenticate() async {
    final password = _passwordCtrl.text.trim();
    if (password.isEmpty) {
      setState(() => _error = 'الرجاء إدخال كلمة المرور');
      return;
    }

    setState(() {
      _isLoading = true;
      _error = null;
    });

    final authService = context.read<DeveloperAuthService>();
    final success = await authService.authenticate(password);

    if (!mounted) return;
    setState(() => _isLoading = false);

    if (success) {
      widget.onAuthenticated?.call();
    } else {
      setState(() => _error = 'كلمة المرور غير صحيحة');
      _passwordCtrl.clear();
      _focusNode.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text('لوحة المطور - تسجيل الدخول'),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.admin_panel_settings,
                  size: 80,
                  color: isDark ? Colors.orange.shade300 : Colors.orange,
                ),
                const SizedBox(height: 20),
                Text(
                  'تتطلب لوحة المطور مصادقة إضافية',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : null,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'أدخل رقمك السري للوصول إلى إعدادات المطور',
                  style: TextStyle(
                    color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
                  ),
                ),
                const SizedBox(height: 40),
                TextField(
                  controller: _passwordCtrl,
                  focusNode: _focusNode,
                  obscureText: true,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 20, letterSpacing: 8),
                  decoration: InputDecoration(
                    labelText: 'كلمة مرور المطور',
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.lock),
                    errorText: _error,
                  ),
                  onSubmitted: (_) => _authenticate(),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed: _isLoading ? null : _authenticate,
                    icon: _isLoading
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.login),
                    label: Text(_isLoading ? 'جاري التحقق...' : 'دخول'),
                    style: ElevatedButton.styleFrom(
                      textStyle: const TextStyle(fontSize: 16),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('رجوع'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

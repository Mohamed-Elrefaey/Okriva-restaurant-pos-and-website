import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/providers/settings_provider.dart';

import '../../services/local_auth_service.dart';
import '../../services/restaurant_api_service.dart';

class LocalLoginScreen extends StatefulWidget {
  final Widget? adminDestination;
  final Widget? cashierDestination;
  final bool showDefaultPinWarning;

  const LocalLoginScreen({
    super.key,
    this.adminDestination,
    this.cashierDestination,
    this.showDefaultPinWarning = false,
  });

  @override
  State<LocalLoginScreen> createState() => _LocalLoginScreenState();
}

class _LocalLoginScreenState extends State<LocalLoginScreen>
    with SingleTickerProviderStateMixin {
  static const _indigo = Color(0xFF4F46E5);
  static const _violet = Color(0xFF7C3AED);

  final _pinCtrl  = TextEditingController();
  final _focusNode = FocusNode();
  bool _isLoading = false;
  String? _errorMsg;
  int _lockoutRemaining = 0;

  late AnimationController _shakeCtrl;
  late Animation<double> _shakeAnim;

  @override
  void initState() {
    super.initState();
    _shakeCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 400));
    _shakeAnim = TweenSequence([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: -8.0), weight: 1),
      TweenSequenceItem(tween: Tween(begin: -8.0, end: 8.0), weight: 2),
      TweenSequenceItem(tween: Tween(begin: 8.0, end: -8.0), weight: 2),
      TweenSequenceItem(tween: Tween(begin: -8.0, end: 8.0), weight: 2),
      TweenSequenceItem(tween: Tween(begin: 8.0, end: 0.0), weight: 1),
    ]).animate(_shakeCtrl);
    _checkInitialLockout();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusNode.requestFocus());
  }

  @override
  void dispose() {
    _shakeCtrl.dispose();
    _pinCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _checkInitialLockout() async {
    final secs = await LocalAuthService.getGlobalLockoutRemaining();
    if (!mounted || secs <= 0) return;
    setState(() => _lockoutRemaining = secs);
    _startLockoutCountdown();
  }

  void _startLockoutCountdown() {
    Future.doWhile(() async {
      await Future.delayed(const Duration(seconds: 1));
      if (!mounted) return false;
      final remaining = await LocalAuthService.getGlobalLockoutRemaining();
      setState(() {
        _lockoutRemaining = remaining;
        if (remaining <= 0) _errorMsg = null;
      });
      return remaining > 0;
    });
  }

  Future<void> _submit() async {
    final pin = _pinCtrl.text.trim();
    if (pin.isEmpty || _isLoading || _lockoutRemaining > 0) return;

    setState(() { _isLoading = true; _errorMsg = null; });

    final result = await LocalAuthService.loginByPin(pin);

    if (!mounted) return;

    if (result == LoginResult.ok) {
      final user = LocalAuthService.currentUser!;
      context.read<AuthProvider>().setCurrentUser(user);
      // Refresh the JWT in the background so admin API calls don't 401 once the
      // previously stored token passes its 24h expiry.
      unawaited(LocalAuthService.refreshDeviceTokenIfOnline(
        pin,
        context.read<RestaurantApiService>(),
      ));
      _routeByRole(user.role);
      return;
    }

    // Local lookup failed — try server bootstrap (first-time or stale PIN cache)
    if (result == LoginResult.wrongPin && mounted) {
      final api = context.read<RestaurantApiService>();
      final bootstrapped = await LocalAuthService.tryServerBootstrap(pin, api);
      if (bootstrapped && mounted) {
        final user = LocalAuthService.currentUser!;
        context.read<AuthProvider>().setCurrentUser(user);
        _routeByRole(user.role);
        return;
      }
    }

    _pinCtrl.clear();
    setState(() => _isLoading = false);
    _shakeCtrl.forward(from: 0);

    if (result == LoginResult.locked) {
      final secs = await LocalAuthService.getGlobalLockoutRemaining();
      if (mounted) setState(() => _lockoutRemaining = secs);
      _startLockoutCountdown();
      setState(() => _errorMsg = 'تم تجاوز الحد المسموح. انتظر $_lockoutRemaining ثانية.');
    } else {
      setState(() => _errorMsg = 'رقم سري خاطئ');
    }

    _focusNode.requestFocus();
  }

  void _routeByRole(String role) {
    final isAdmin = role.toUpperCase() == 'ADMIN' || role.toUpperCase() == 'MANAGER';
    final dest = isAdmin
        ? (widget.adminDestination ?? _fallback('admin'))
        : (widget.cashierDestination ?? _fallback('cashier'));
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (_, __, ___) => dest,
        transitionsBuilder: (_, a, __, child) =>
            FadeTransition(opacity: a, child: child),
        transitionDuration: const Duration(milliseconds: 250),
      ),
    );
  }

  Widget _fallback(String role) =>
      Scaffold(body: Center(child: Text('Missing $role destination')));

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? [const Color(0xFF1E1B4B), const Color(0xFF312E81)]
                : [_indigo, _violet],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _buildHeader(isDark),
                    const SizedBox(height: 32),
                    if (widget.showDefaultPinWarning) ...[
                      _buildDefaultPinWarning(),
                      const SizedBox(height: 16),
                    ],
                    _buildCard(isDark),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(bool isDark) {
    return Consumer<SettingsProvider>(
      builder: (_, sp, __) {
        Widget? logoWidget;
        if (sp.isLogoNetworkUrl && sp.logoUrl != null) {
          logoWidget = Image.network(sp.logoUrl!, height: 64, fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const SizedBox.shrink());
        } else if (sp.logoBytes != null) {
          logoWidget = Image.memory(sp.logoBytes!, height: 64, fit: BoxFit.contain);
        }

        return Column(
          children: [
            if (logoWidget != null) ...[
              ClipRRect(borderRadius: BorderRadius.circular(12), child: logoWidget),
              const SizedBox(height: 12),
            ] else ...[
              Container(
                width: 64, height: 64,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(Icons.restaurant, size: 36, color: Colors.white),
              ),
              const SizedBox(height: 12),
            ],
            Text(
              sp.nameAr ?? 'QuickServe',
              style: const TextStyle(
                  fontSize: 22, fontWeight: FontWeight.bold, color: Colors.white),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDefaultPinWarning() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.orange.shade100,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.orange.shade300),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: Colors.orange.shade700),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'يرجى تغيير PIN الافتراضي من إعدادات المستخدمين\n'
              'أدمن: 1234 • كاشير: 0000',
              style: TextStyle(fontSize: 12, color: Colors.brown),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCard(bool isDark) {
    final cardColor = isDark
        ? Colors.white.withOpacity(0.07)
        : Colors.white.withOpacity(0.95);
    final borderColor = Colors.white.withOpacity(isDark ? 0.12 : 0.6);

    return AnimatedBuilder(
      animation: _shakeAnim,
      builder: (_, child) =>
          Transform.translate(offset: Offset(_shakeAnim.value, 0), child: child),
      child: Container(
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: borderColor),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(isDark ? 0.4 : 0.15),
              blurRadius: 40,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Label
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.lock_outline_rounded, size: 18,
                    color: isDark ? Colors.white54 : Colors.grey.shade500),
                const SizedBox(width: 8),
                Text(
                  'أدخل رقمك السري',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white70 : const Color(0xFF374151),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            // PIN text field
            _buildPinField(isDark),

            // Error
            if (_lockoutRemaining > 0) ...[
              const SizedBox(height: 12),
              Text(
                'محظور لمدة $_lockoutRemaining ثانية',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.orange.shade700, fontSize: 13),
              ),
            ] else if (_errorMsg != null) ...[
              const SizedBox(height: 12),
              Text(
                _errorMsg!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.red, fontSize: 13),
              ),
            ],

            const SizedBox(height: 20),

            // Submit button
            SizedBox(
              height: 48,
              child: ElevatedButton(
                onPressed: (_isLoading || _lockoutRemaining > 0) ? null : _submit,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _indigo,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: Colors.grey.shade300,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                  elevation: 0,
                ),
                child: _isLoading
                    ? const SizedBox(
                        width: 22, height: 22,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('دخول',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPinField(bool isDark) {
    final locked = _lockoutRemaining > 0;
    return TextField(
      controller: _pinCtrl,
      focusNode: _focusNode,
      obscureText: true,
      obscuringCharacter: '●',
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      textAlign: TextAlign.center,
      enabled: !locked,
      style: TextStyle(
        fontSize: 28,
        letterSpacing: 12,
        color: isDark ? Colors.white : const Color(0xFF111827),
        fontWeight: FontWeight.bold,
      ),
      decoration: InputDecoration(
        hintText: '● ● ● ●',
        hintStyle: TextStyle(
          fontSize: 22,
          letterSpacing: 8,
          color: isDark ? Colors.white24 : Colors.grey.shade300,
          fontWeight: FontWeight.normal,
        ),
        filled: true,
        fillColor: isDark
            ? Colors.white.withOpacity(0.05)
            : Colors.grey.shade100,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: _indigo, width: 2),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      onSubmitted: (_) => _submit(),
      onChanged: (v) {
        setState(() => _errorMsg = null);
      },
    );
  }
}

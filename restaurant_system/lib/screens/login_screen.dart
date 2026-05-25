import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import '../services/local_auth_service.dart';
import '../services/background_sync_service.dart';
import '../services/sync_service.dart';
import '../themes/admin_theme.dart';

class PosLoginScreen extends StatefulWidget {
  final Widget adminDestination;
  final Widget cashierDestination;

  const PosLoginScreen({
    super.key,
    required this.adminDestination,
    required this.cashierDestination,
  });

  @override
  State<PosLoginScreen> createState() => _PosLoginScreenState();
}

class _PosLoginScreenState extends State<PosLoginScreen>
    with TickerProviderStateMixin {
  late AnimationController _entranceController;
  late AnimationController _shakeController;

  late Animation<Offset> _panelSlide;
  late Animation<double> _panelFade;
  late Animation<double> _shakeAnim;

  final _slugController = TextEditingController();
  String _pin = '';
  int _activeRole = 0; // 0 = Admin, 1 = Cashier
  bool _isLoading = false;
  String? _errorMessage;

  static const _maxPin = 6;

  @override
  void initState() {
    super.initState();

    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );

    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );

    _panelSlide = Tween<Offset>(
      begin: const Offset(0.06, 0),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _entranceController,
      curve: Curves.easeOutCubic,
    ));

    _panelFade = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _entranceController, curve: Curves.easeOut),
    );

    _shakeAnim = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _shakeController, curve: Curves.elasticIn),
    );

    _entranceController.forward();
    _loadSavedSlug();
  }

  @override
  void dispose() {
    _entranceController.dispose();
    _shakeController.dispose();
    _slugController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedSlug() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('last_restaurant_slug') ?? '';
    if (saved.isNotEmpty) {
      setState(() => _slugController.text = saved);
    }
  }

  Future<void> _saveSlug(String slug) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('last_restaurant_slug', slug);
  }

  void _pressKey(int digit) {
    if (_pin.length >= _maxPin || _isLoading) return;
    setState(() {
      _pin += digit.toString();
      _errorMessage = null;
    });
  }

  void _backspace() {
    if (_pin.isEmpty || _isLoading) return;
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _errorMessage = null;
    });
  }

  void _clearPin() {
    setState(() {
      _pin = '';
      _errorMessage = null;
    });
  }

  void _triggerShake(String error) {
    setState(() => _errorMessage = error);
    _shakeController.forward(from: 0);
    HapticFeedback.heavyImpact();
  }

  Future<void> _login() async {
    final slug = _slugController.text.trim();
    if (slug.isEmpty) {
      _triggerShake('Enter the restaurant slug first');
      return;
    }
    if (_pin.isEmpty) {
      _triggerShake('Enter your PIN');
      return;
    }

    setState(() => _isLoading = true);

    try {
      await _saveSlug(slug);

      if (_activeRole == 1) {
        // Cashier — offline-first local auth
        final success = await LocalAuthService.login(_pin, slug);
        if (success) {
          BackgroundSyncService.setRestaurantSlug(slug);
          BackgroundSyncService.startPeriodicSync();
          SyncService.startPeriodicSync(restaurantSlug: slug);
          if (mounted) {
            Navigator.of(context).pushReplacement(
              _fadeRoute(widget.cashierDestination),
            );
          }
          return;
        }
        // Offline not found — try online as fallback
      }

      // Admin (always online) or cashier online fallback
      if (!mounted) return;
      final auth = context.read<AuthProvider>();
      final success = await auth.login(
        _pin,
        restaurantSlug: slug,
        appType: 'unified',
      );

      if (!mounted) return;

      if (success) {
        BackgroundSyncService.setRestaurantSlug(slug);
        final role = auth.currentUser?.role.toUpperCase() ?? '';
        if (role == 'ADMIN' || role == 'MANAGER') {
          Navigator.of(context).pushReplacement(_fadeRoute(widget.adminDestination));
        } else {
          Navigator.of(context).pushReplacement(_fadeRoute(widget.cashierDestination));
        }
      } else {
        _clearPin();
        _triggerShake(auth.error ?? 'Invalid PIN or restaurant');
      }
    } catch (_) {
      _clearPin();
      _triggerShake('Connection error. Check your network.');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  PageRoute _fadeRoute(Widget page) => PageRouteBuilder(
        pageBuilder: (_, __, ___) => page,
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
        transitionDuration: const Duration(milliseconds: 300),
      );

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final size = MediaQuery.of(context).size;
    final isWide = size.width > 900;

    return Scaffold(
      backgroundColor:
          isDark ? AdminTheme.darkBackground : AdminTheme.lightBackground,
      body: isWide ? _wideLayout(isDark) : _narrowLayout(isDark),
    );
  }

  // ─── Wide layout (desktop) ─────────────────────────────────────────────

  Widget _wideLayout(bool isDark) {
    return Row(
      children: [
        Expanded(flex: 2, child: _brandPanel()),
        Expanded(
          flex: 3,
          child: FadeTransition(
            opacity: _panelFade,
            child: SlideTransition(
              position: _panelSlide,
              child: _loginPanel(isDark),
            ),
          ),
        ),
      ],
    );
  }

  Widget _narrowLayout(bool isDark) {
    return FadeTransition(
      opacity: _panelFade,
      child: SlideTransition(
        position: _panelSlide,
        child: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF1E3A5F), Color(0xFF0F1F3D)],
            ),
          ),
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  const SizedBox(height: 24),
                  _logo(compact: true),
                  const SizedBox(height: 32),
                  _loginCard(isDark: false, narrowMode: true),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ─── Brand panel ──────────────────────────────────────────────────────

  Widget _brandPanel() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1E3A5F), Color(0xFF0F1F3D), Color(0xFF0A1628)],
          stops: [0.0, 0.55, 1.0],
        ),
      ),
      child: Stack(
        children: [
          // Decorative circles
          Positioned(
            top: -80,
            left: -80,
            child: _circle(300, Colors.white.withOpacity(0.03)),
          ),
          Positioned(
            bottom: -100,
            right: -60,
            child: _circle(350, Colors.white.withOpacity(0.04)),
          ),
          Positioned(
            top: 200,
            right: -40,
            child: _circle(180, AdminTheme.adminPrimary.withOpacity(0.08)),
          ),
          // Content
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 64),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _logo(compact: false),
                const Spacer(),
                _featureBadge(Icons.bolt, 'Fast & Reliable'),
                const SizedBox(height: 16),
                _featureBadge(Icons.wifi_off_rounded, 'Works Offline'),
                const SizedBox(height: 16),
                _featureBadge(Icons.bar_chart_rounded, 'Live Analytics'),
                const SizedBox(height: 16),
                _featureBadge(Icons.print_rounded, 'Auto Printing'),
                const Spacer(),
                Text(
                  '© ${DateTime.now().year} QuickServe',
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.3),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _circle(double size, Color color) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      );

  Widget _logo({required bool compact}) {
    return Row(
      children: [
        Container(
          width: compact ? 44 : 56,
          height: compact ? 44 : 56,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              colors: [Color(0xFF3B82F6), Color(0xFF8B5CF6)],
            ),
            boxShadow: [
              BoxShadow(
                color: AdminTheme.adminPrimary.withOpacity(0.4),
                blurRadius: 16,
                spreadRadius: 2,
              ),
            ],
          ),
          child: Icon(
            Icons.restaurant,
            color: Colors.white,
            size: compact ? 22 : 28,
          ),
        ),
        const SizedBox(width: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'QuickServe',
              style: TextStyle(
                color: Colors.white,
                fontSize: compact ? 18 : 22,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.3,
              ),
            ),
            Text(
              'POS System',
              style: TextStyle(
                color: Colors.white.withOpacity(0.55),
                fontSize: compact ? 11 : 13,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _featureBadge(IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: AdminTheme.adminPrimary.withOpacity(0.15),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: AdminTheme.adminPrimaryLight, size: 17),
        ),
        const SizedBox(width: 12),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withOpacity(0.75),
            fontSize: 14,
          ),
        ),
      ],
    );
  }

  // ─── Login panel ──────────────────────────────────────────────────────

  Widget _loginPanel(bool isDark) {
    return Container(
      color: isDark ? AdminTheme.darkBackground : AdminTheme.lightBackground,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 40),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: _loginCard(isDark: isDark, narrowMode: false),
          ),
        ),
      ),
    );
  }

  Widget _loginCard({required bool isDark, required bool narrowMode}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Welcome back',
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.bold,
            color: narrowMode ? Colors.white : (isDark ? Colors.white : const Color(0xFF111827)),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Sign in to your account',
          style: TextStyle(
            fontSize: 14,
            color: narrowMode
                ? Colors.white.withOpacity(0.6)
                : (isDark ? AdminTheme.darkTextSecondary : AdminTheme.lightTextSecondary),
          ),
        ),
        const SizedBox(height: 28),

        // Role selector
        _roleSelector(isDark, narrowMode),
        const SizedBox(height: 20),

        // Slug field
        _slugField(isDark, narrowMode),
        const SizedBox(height: 20),

        // PIN display
        _pinDisplay(isDark, narrowMode),
        const SizedBox(height: 20),

        // PIN pad
        _pinPad(isDark, narrowMode),
        const SizedBox(height: 20),

        // Sign in button
        _signInButton(isDark, narrowMode),

        if (_errorMessage != null) ...[
          const SizedBox(height: 14),
          _errorBanner(isDark, narrowMode),
        ],
      ],
    );
  }

  Widget _roleSelector(bool isDark, bool narrowMode) {
    final bgColor = narrowMode
        ? Colors.white.withOpacity(0.1)
        : (isDark ? AdminTheme.darkSurface : const Color(0xFFF1F5F9));
    final activeColor = AdminTheme.adminPrimary;
    final inactiveTextColor = narrowMode
        ? Colors.white.withOpacity(0.6)
        : (isDark ? AdminTheme.darkTextSecondary : const Color(0xFF6B7280));

    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          _roleTab(0, 'Admin', Icons.admin_panel_settings_outlined,
              activeColor, inactiveTextColor, isDark, narrowMode),
          _roleTab(1, 'Cashier', Icons.point_of_sale_outlined,
              activeColor, inactiveTextColor, isDark, narrowMode),
        ],
      ),
    );
  }

  Widget _roleTab(
    int index,
    String label,
    IconData icon,
    Color activeColor,
    Color inactiveColor,
    bool isDark,
    bool narrowMode,
  ) {
    final isActive = _activeRole == index;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          if (_activeRole != index) {
            setState(() {
              _activeRole = index;
              _pin = '';
              _errorMessage = null;
            });
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          margin: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: isActive
                ? activeColor
                : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            boxShadow: isActive
                ? [
                    BoxShadow(
                      color: activeColor.withOpacity(0.35),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : [],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: isActive ? Colors.white : inactiveColor,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isActive ? Colors.white : inactiveColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _slugField(bool isDark, bool narrowMode) {
    final borderColor = narrowMode
        ? Colors.white.withOpacity(0.2)
        : (isDark ? AdminTheme.darkBorder : AdminTheme.lightBorder);
    final fillColor = narrowMode
        ? Colors.white.withOpacity(0.08)
        : (isDark ? AdminTheme.darkSurface : Colors.white);
    final textColor = narrowMode ? Colors.white : (isDark ? Colors.white : const Color(0xFF111827));
    final labelColor = narrowMode
        ? Colors.white.withOpacity(0.65)
        : (isDark ? AdminTheme.darkTextSecondary : const Color(0xFF6B7280));

    return TextField(
      controller: _slugController,
      style: TextStyle(color: textColor, fontSize: 14),
      decoration: InputDecoration(
        labelText: 'Restaurant Slug',
        hintText: 'e.g. my-restaurant',
        prefixIcon: Icon(Icons.storefront_outlined, size: 19, color: labelColor),
        labelStyle: TextStyle(color: labelColor, fontSize: 13),
        hintStyle: TextStyle(color: labelColor.withOpacity(0.6), fontSize: 13),
        filled: true,
        fillColor: fillColor,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AdminTheme.adminPrimary, width: 2),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      ),
      onChanged: (_) => setState(() => _errorMessage = null),
    );
  }

  Widget _pinDisplay(bool isDark, bool narrowMode) {
    return AnimatedBuilder(
      animation: _shakeAnim,
      builder: (_, child) {
        final offset = math.sin(_shakeAnim.value * math.pi * 5) * 6;
        return Transform.translate(
          offset: Offset(offset, 0),
          child: child,
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'PIN',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
              color: narrowMode
                  ? Colors.white.withOpacity(0.65)
                  : (isDark ? AdminTheme.darkTextSecondary : const Color(0xFF6B7280)),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(_maxPin, (i) {
              final filled = i < _pin.length;
              final hasError = _errorMessage != null;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: filled
                      ? (hasError
                          ? Colors.red
                          : AdminTheme.adminPrimary)
                      : (narrowMode
                          ? Colors.white.withOpacity(0.12)
                          : (isDark ? AdminTheme.darkSurface : const Color(0xFFF1F5F9))),
                  border: Border.all(
                    color: filled
                        ? Colors.transparent
                        : (narrowMode
                            ? Colors.white.withOpacity(0.2)
                            : (isDark ? AdminTheme.darkBorder : AdminTheme.lightBorder)),
                    width: 1.5,
                  ),
                  boxShadow: filled && !hasError
                      ? [
                          BoxShadow(
                            color: AdminTheme.adminPrimary.withOpacity(0.35),
                            blurRadius: 8,
                          ),
                        ]
                      : [],
                ),
                child: filled
                    ? const Icon(Icons.circle, color: Colors.white, size: 10)
                    : null,
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _pinPad(bool isDark, bool narrowMode) {
    const keys = [
      [1, 2, 3],
      [4, 5, 6],
      [7, 8, 9],
    ];

    return Column(
      children: [
        for (final row in keys) ...[
          Row(
            children: row
                .map((k) => Expanded(child: _numKey(k, isDark, narrowMode)))
                .toList(),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            Expanded(child: _actionKey(Icons.refresh, _clearPin, isDark, narrowMode, tooltip: 'Clear')),
            Expanded(child: _numKey(0, isDark, narrowMode)),
            Expanded(child: _actionKey(Icons.backspace_outlined, _backspace, isDark, narrowMode, tooltip: 'Delete')),
          ],
        ),
      ],
    );
  }

  Widget _numKey(int digit, bool isDark, bool narrowMode) {
    return Padding(
      padding: const EdgeInsets.all(4),
      child: _KeyButton(
        onTap: () => _pressKey(digit),
        isDark: isDark,
        narrowMode: narrowMode,
        child: Text(
          '$digit',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w600,
            color: narrowMode
                ? Colors.white
                : (isDark ? Colors.white : const Color(0xFF111827)),
          ),
        ),
      ),
    );
  }

  Widget _actionKey(
    IconData icon,
    VoidCallback onTap,
    bool isDark,
    bool narrowMode, {
    String? tooltip,
  }) {
    return Padding(
      padding: const EdgeInsets.all(4),
      child: _KeyButton(
        onTap: onTap,
        isDark: isDark,
        narrowMode: narrowMode,
        isAction: true,
        tooltip: tooltip,
        child: Icon(
          icon,
          size: 20,
          color: narrowMode
              ? Colors.white.withOpacity(0.75)
              : (isDark ? AdminTheme.darkTextSecondary : const Color(0xFF6B7280)),
        ),
      ),
    );
  }

  Widget _signInButton(bool isDark, bool narrowMode) {
    return SizedBox(
      width: double.infinity,
      height: 50,
      child: ElevatedButton(
        onPressed: _isLoading ? null : _login,
        style: ElevatedButton.styleFrom(
          backgroundColor: AdminTheme.adminPrimary,
          foregroundColor: Colors.white,
          disabledBackgroundColor: AdminTheme.adminPrimary.withOpacity(0.6),
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: _isLoading
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            : const Text(
                'Sign In',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.3,
                ),
              ),
      ),
    );
  }

  Widget _errorBanner(bool isDark, bool narrowMode) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.red.withOpacity(0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.red.withOpacity(0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: Colors.red, size: 17),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _errorMessage!,
              style: const TextStyle(
                color: Colors.red,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Key button ──────────────────────────────────────────────────────────

class _KeyButton extends StatefulWidget {
  final VoidCallback onTap;
  final Widget child;
  final bool isDark;
  final bool narrowMode;
  final bool isAction;
  final String? tooltip;

  const _KeyButton({
    required this.onTap,
    required this.child,
    required this.isDark,
    required this.narrowMode,
    this.isAction = false,
    this.tooltip,
  });

  @override
  State<_KeyButton> createState() => _KeyButtonState();
}

class _KeyButtonState extends State<_KeyButton>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _scale;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 120),
    );
    _scale = Tween<double>(begin: 1.0, end: 0.90).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeOut),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _onDown(_) {
    setState(() => _pressed = true);
    _ctrl.forward();
  }

  void _onUp(_) {
    setState(() => _pressed = false);
    _ctrl.reverse();
    widget.onTap();
  }

  void _onCancel() {
    setState(() => _pressed = false);
    _ctrl.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final bg = widget.isAction
        ? (widget.narrowMode
            ? Colors.white.withOpacity(_pressed ? 0.18 : 0.08)
            : (widget.isDark
                ? AdminTheme.darkSurface.withOpacity(_pressed ? 0.8 : 1.0)
                : const Color(0xFFF8FAFC)))
        : (widget.narrowMode
            ? Colors.white.withOpacity(_pressed ? 0.22 : 0.12)
            : (widget.isDark
                ? AdminTheme.darkSurface
                : Colors.white));

    final shadow = widget.narrowMode
        ? <BoxShadow>[]
        : [
            BoxShadow(
              color: Colors.black.withOpacity(0.06),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ];

    Widget btn = GestureDetector(
      onTapDown: _onDown,
      onTapUp: _onUp,
      onTapCancel: _onCancel,
      child: ScaleTransition(
        scale: _scale,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          height: 56,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: widget.narrowMode
                  ? Colors.white.withOpacity(0.12)
                  : (widget.isDark
                      ? AdminTheme.darkBorder
                      : AdminTheme.lightBorder),
            ),
            boxShadow: shadow,
          ),
          child: Center(child: widget.child),
        ),
      ),
    );

    if (widget.tooltip != null) {
      btn = Tooltip(message: widget.tooltip!, child: btn);
    }
    return btn;
  }
}

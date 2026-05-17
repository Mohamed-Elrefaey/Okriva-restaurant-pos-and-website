import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';

class LoginScreen extends StatefulWidget {
  final Widget adminDestination;
  final Widget cashierDestination;
  final Future<bool> Function(String pin, String restaurantSlug)?
      localLoginCallback;
  final VoidCallback? onLoginSuccess;

  const LoginScreen({
    super.key,
    required this.adminDestination,
    required this.cashierDestination,
    this.localLoginCallback,
    this.onLoginSuccess,
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with TickerProviderStateMixin {
  late AnimationController _entranceCtrl;
  late AnimationController _errorCtrl;

  late Animation<double> _cardFade;
  late Animation<Offset> _cardSlide;
  late Animation<double> _errorFade;
  late Animation<Offset> _errorSlide;

  final _pinController = TextEditingController();

  // Restaurant + branch selection state
  String? _selectedSlug; // selected main restaurant slug
  String?
      _selectedBranchSlug; // selected branch slug (null if restaurant has no branches)
  List<Map<String, dynamic>> _restaurants = [];
  List<Map<String, dynamic>> _branches = [];

  bool _restaurantsLoading = true;
  bool _branchesLoading = false;
  bool _obscurePin = true;
  bool _loginLoading = false;
  String? _errorMessage;

  static const _indigo = Color(0xFF4F46E5);
  static const _violet = Color(0xFF7C3AED);

  // The effective slug used for auth — branch slug if available, otherwise restaurant slug
  String? get _effectiveSlug =>
      _branches.isNotEmpty ? _selectedBranchSlug : _selectedSlug;

  @override
  void initState() {
    super.initState();

    _entranceCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 500));
    _errorCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 300));

    _cardFade = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _entranceCtrl, curve: Curves.easeOut),
    );
    _cardSlide =
        Tween<Offset>(begin: const Offset(0, 0.08), end: Offset.zero).animate(
      CurvedAnimation(parent: _entranceCtrl, curve: Curves.easeOutCubic),
    );
    _errorFade = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _errorCtrl, curve: Curves.easeOut),
    );
    _errorSlide =
        Tween<Offset>(begin: const Offset(0, -0.5), end: Offset.zero).animate(
      CurvedAnimation(parent: _errorCtrl, curve: Curves.easeOut),
    );

    _entranceCtrl.forward();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadRestaurants());
  }

  @override
  void dispose() {
    _entranceCtrl.dispose();
    _errorCtrl.dispose();
    _pinController.dispose();
    super.dispose();
  }

  // ─── Data loading ─────────────────────────────────────────────────────────

  Future<void> _loadRestaurants() async {
    try {
      final api = context.read<AuthProvider>().apiService;
      final data = await api.getActiveRestaurants();
      if (!mounted) return;
      setState(() {
        _restaurants = data;
        _restaurantsLoading = false;
      });
      await _preselectSavedSlug();
    } catch (_) {
      if (mounted) setState(() => _restaurantsLoading = false);
    }
  }

  Future<void> _preselectSavedSlug() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('last_restaurant_slug');
    if (saved == null || !mounted) return;
    // Check if saved slug is a main restaurant
    final isMain = _restaurants.any((r) => r['slug'] == saved);
    if (isMain) {
      setState(() => _selectedSlug = saved);
      await _loadBranches(saved);
      // Also try to preselect saved branch
      final savedBranch = prefs.getString('last_branch_slug');
      if (savedBranch != null && mounted) {
        final branchExists = _branches.any((b) => b['slug'] == savedBranch);
        if (branchExists) setState(() => _selectedBranchSlug = savedBranch);
      }
    } else {
      // saved slug might be a branch slug — try to find which restaurant it belongs to
      // For simplicity, just show no preselection; user re-selects
    }
  }

  Future<void> _loadBranches(String restaurantSlug) async {
    setState(() {
      _branchesLoading = true;
      _branches = [];
      _selectedBranchSlug = null;
    });
    try {
      final api = context.read<AuthProvider>().apiService;
      final data = await api.getBranchesForRestaurant(restaurantSlug);
      if (!mounted) return;
      setState(() {
        _branches = data;
        _branchesLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _branchesLoading = false);
    }
  }

  // ─── Login ────────────────────────────────────────────────────────────────

  void _showError(String msg) {
    setState(() => _errorMessage = msg);
    _errorCtrl.forward(from: 0);
  }

  void _clearError() {
    if (_errorMessage != null) {
      setState(() => _errorMessage = null);
      _errorCtrl.reverse();
    }
  }

  Future<void> _login(String pin) async {
    if (_selectedSlug == null || _selectedSlug!.isEmpty) {
      _showError('يرجى اختيار المطعم أولاً');
      return;
    }
    if (_branches.isNotEmpty &&
        (_selectedBranchSlug == null || _selectedBranchSlug!.isEmpty)) {
      _showError('يرجى اختيار الفرع أولاً');
      return;
    }
    if (pin.isEmpty) {
      _showError('يرجى إدخال الرقم السري');
      return;
    }

    final authSlug = _effectiveSlug!;
    _clearError();
    setState(() => _loginLoading = true);

    try {
      // Offline-first: try local cashier auth
      if (widget.localLoginCallback != null) {
        final localOk = await widget.localLoginCallback!(pin, authSlug);
        if (localOk && mounted) {
          await _saveSlugs();
          await Navigator.of(context)
              .pushReplacement(_route(widget.cashierDestination));
          widget.onLoginSuccess?.call();
          return;
        }
      }

      if (!mounted) return;
      final auth = context.read<AuthProvider>();
      final ok =
          await auth.login(pin, restaurantSlug: authSlug, appType: 'unified');
      if (!mounted) return;

      if (ok) {
        await _saveSlugs();
        final role = auth.currentUser?.role.toUpperCase() ?? '';
        final dest = (role == 'ADMIN' || role == 'MANAGER')
            ? widget.adminDestination
            : widget.cashierDestination;
        await Navigator.of(context).pushReplacement(_route(dest));
        widget.onLoginSuccess?.call();
      } else {
        _showError(auth.error ?? 'رقم سري أو مطعم غير صحيح');
      }
    } catch (_) {
      _showError('خطأ في الاتصال. تحقق من الشبكة.');
    } finally {
      if (mounted) setState(() => _loginLoading = false);
    }
  }

  Future<void> _saveSlugs() async {
    final prefs = await SharedPreferences.getInstance();
    if (_selectedSlug != null)
      await prefs.setString('last_restaurant_slug', _selectedSlug!);
    if (_selectedBranchSlug != null) {
      await prefs.setString('last_branch_slug', _selectedBranchSlug!);
    } else {
      await prefs.remove('last_branch_slug');
    }
  }

  void _quickLogin(String pin) {
    _pinController.text = pin;
    _clearError();
    _login(pin);
  }

  PageRoute _route(Widget page) => PageRouteBuilder(
        pageBuilder: (_, __, ___) => page,
        transitionsBuilder: (_, a, __, child) =>
            FadeTransition(opacity: a, child: child),
        transitionDuration: const Duration(milliseconds: 300),
      );

  // ─── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final size = MediaQuery.of(context).size;

    return Scaffold(
      body: Stack(
        children: [
          _buildBackground(isDark, size),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: FadeTransition(
                  opacity: _cardFade,
                  child: SlideTransition(
                    position: _cardSlide,
                    child: _buildCard(isDark, size),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBackground(bool isDark, Size size) {
    return Stack(
      children: [
        Container(
          width: double.infinity,
          height: double.infinity,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? const [
                      Color(0xFF1a1a2e),
                      Color(0xFF16213e),
                      Color(0xFF0f3460)
                    ]
                  : const [
                      Color(0xFF667eea),
                      Color(0xFF764ba2),
                      Color(0xFFf093fb)
                    ],
              stops: const [0.0, 0.5, 1.0],
            ),
          ),
        ),
        Positioned(
            top: -100,
            left: -100,
            child: _blob(350, Colors.white.withOpacity(0.04))),
        Positioned(
            bottom: -120,
            right: -80,
            child: _blob(400, Colors.white.withOpacity(0.05))),
        Positioned(
            top: size.height * 0.35,
            right: -50,
            child: _blob(200, _violet.withOpacity(0.12))),
        Positioned(
            top: size.height * 0.1,
            left: size.width * 0.15,
            child: _blob(120, Colors.white.withOpacity(0.06))),
      ],
    );
  }

  Widget _blob(double size, Color color) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      );

  Widget _buildCard(bool isDark, Size size) {
    final cardWidth = size.width > 800
        ? 460.0
        : size.width > 600
            ? 410.0
            : size.width * 0.92;
    return ClipRRect(
      borderRadius: BorderRadius.circular(32),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
        child: Container(
          width: cardWidth,
          padding: const EdgeInsets.all(40),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.grey[900]!.withOpacity(0.92)
                : Colors.white.withOpacity(0.92),
            borderRadius: BorderRadius.circular(32),
            border: Border.all(color: Colors.white.withOpacity(0.2)),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withOpacity(0.25),
                  blurRadius: 50,
                  offset: const Offset(0, 25))
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildLogo(isDark),
              const SizedBox(height: 28),
              _buildRestaurantDropdown(isDark),
              // Branch dropdown appears only when restaurant has branches
              if (_branches.isNotEmpty || _branchesLoading) ...[
                const SizedBox(height: 14),
                _buildBranchDropdown(isDark),
              ],
              const SizedBox(height: 14),
              _buildPinField(isDark),
              if (_errorMessage != null) ...[
                const SizedBox(height: 10),
                _buildErrorBanner(),
              ],
              const SizedBox(height: 22),
              _buildLoginButton(),
              const SizedBox(height: 18),
              _buildQuickLoginSection(isDark),
            ],
          ),
        ),
      ),
    );
  }

  // ─── Sections ─────────────────────────────────────────────────────────────

  Widget _buildLogo(bool isDark) {
    return Column(
      children: [
        Container(
          width: 78,
          height: 78,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
                colors: [_indigo, _violet],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                  color: _indigo.withOpacity(0.4),
                  blurRadius: 20,
                  offset: const Offset(0, 8))
            ],
          ),
          child: const Icon(Icons.restaurant, size: 38, color: Colors.white),
        ),
        const SizedBox(height: 14),
        Text(
          'QuickServe',
          textAlign: TextAlign.center,
          style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : const Color(0xFF111827)),
        ),
        const SizedBox(height: 6),
        Text(
          'نظام إدارة المطاعم المتكامل',
          textAlign: TextAlign.center,
          style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.grey[400] : Colors.grey[600]),
        ),
      ],
    );
  }

  Widget _buildRestaurantDropdown(bool isDark) {
    return _buildDropdownField(
      isDark: isDark,
      label: 'المطعم',
      icon: Icons.store,
      hintText: _restaurantsLoading ? 'جاري التحميل...' : 'اختر المطعم',
      isLoading: _restaurantsLoading,
      value: _selectedSlug,
      items: _restaurants.map((r) {
        final name = (r['nameAr'] as String?)?.isNotEmpty == true
            ? r['nameAr'] as String
            : (r['name'] as String? ?? '');
        return DropdownMenuItem<String>(
            value: r['slug'] as String? ?? '',
            child: Text(name, overflow: TextOverflow.ellipsis));
      }).toList(),
      onChanged: _loginLoading
          ? null
          : (v) {
              setState(() {
                _selectedSlug = v;
                _branches = [];
                _selectedBranchSlug = null;
              });
              _clearError();
              if (v != null && v.isNotEmpty) _loadBranches(v);
            },
    );
  }

  Widget _buildBranchDropdown(bool isDark) {
    return _buildDropdownField(
      isDark: isDark,
      label: 'الفرع',
      icon: Icons.account_tree_outlined,
      hintText: _branchesLoading ? 'جاري تحميل الفروع...' : 'اختر الفرع',
      isLoading: _branchesLoading,
      value: _selectedBranchSlug,
      items: _branches.map((b) {
        final name = (b['nameAr'] as String?)?.isNotEmpty == true
            ? b['nameAr'] as String
            : (b['name'] as String? ?? '');
        return DropdownMenuItem<String>(
            value: b['slug'] as String? ?? '',
            child: Text(name, overflow: TextOverflow.ellipsis));
      }).toList(),
      onChanged: _loginLoading
          ? null
          : (v) {
              setState(() => _selectedBranchSlug = v);
              _clearError();
            },
    );
  }

  Widget _buildDropdownField({
    required bool isDark,
    required String label,
    required IconData icon,
    required String hintText,
    required bool isLoading,
    required String? value,
    required List<DropdownMenuItem<String>> items,
    required void Function(String?)? onChanged,
  }) {
    final fill = isDark ? Colors.grey[800]! : Colors.grey[50]!;
    final border = isDark ? Colors.grey[700]! : Colors.grey[300]!;
    final labelColor = isDark ? Colors.grey[300]! : Colors.grey[600]!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(
                fontSize: 13, fontWeight: FontWeight.w600, color: labelColor)),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          value: value,
          isExpanded: true,
          decoration: InputDecoration(
            filled: true,
            fillColor: fill,
            prefixIcon: Icon(icon, color: _indigo, size: 20),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            hintText: hintText,
            hintStyle: TextStyle(
                color: isDark ? Colors.grey[500] : Colors.grey[400],
                fontSize: 14),
            suffixIcon: isLoading
                ? Padding(
                    padding: const EdgeInsets.all(14),
                    child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: _indigo.withOpacity(0.6))),
                  )
                : null,
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: border)),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: border)),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: _indigo, width: 2)),
          ),
          dropdownColor: isDark ? const Color(0xFF2C2C2C) : Colors.white,
          style: TextStyle(
              fontSize: 14,
              color: isDark ? Colors.white : const Color(0xFF111827)),
          items: items,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _buildPinField(bool isDark) {
    final fill = isDark ? Colors.grey[800]! : Colors.grey[50]!;
    final border = isDark ? Colors.grey[700]! : Colors.grey[300]!;
    final labelColor = isDark ? Colors.grey[300]! : Colors.grey[600]!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('الرقم السري',
            style: TextStyle(
                fontSize: 13, fontWeight: FontWeight.w600, color: labelColor)),
        const SizedBox(height: 8),
        TextField(
          controller: _pinController,
          obscureText: _obscurePin,
          textAlign: TextAlign.center,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6)
          ],
          style: TextStyle(
              fontSize: 24,
              letterSpacing: 10,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : const Color(0xFF111827)),
          onChanged: (_) => _clearError(),
          onSubmitted: (v) => _login(v),
          decoration: InputDecoration(
            filled: true,
            fillColor: fill,
            counterText: '',
            prefixIcon: const Icon(Icons.lock, color: _indigo, size: 20),
            suffixIcon: IconButton(
              icon: Icon(
                  _obscurePin
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  color: isDark ? Colors.grey[400] : Colors.grey[500],
                  size: 20),
              onPressed: () => setState(() => _obscurePin = !_obscurePin),
            ),
            hintText: '• • • • • •',
            hintStyle: TextStyle(
                fontSize: 18,
                letterSpacing: 6,
                color: isDark ? Colors.grey[600] : Colors.grey[400]),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: border)),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: border)),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: _indigo, width: 2)),
          ),
        ),
      ],
    );
  }

  Widget _buildErrorBanner() {
    return FadeTransition(
      opacity: _errorFade,
      child: SlideTransition(
        position: _errorSlide,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.red.withOpacity(0.08),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.red.withOpacity(0.35)),
          ),
          child: Row(
            children: [
              const Icon(Icons.error_outline, color: Colors.red, size: 18),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(_errorMessage!,
                      style: const TextStyle(
                          color: Colors.red,
                          fontSize: 13,
                          fontWeight: FontWeight.w500))),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLoginButton() {
    return _PressButton(
      onTap: _loginLoading ? null : () => _login(_pinController.text.trim()),
      child: Container(
        height: 52,
        decoration: BoxDecoration(
          gradient: _loginLoading
              ? null
              : const LinearGradient(colors: [_indigo, _violet]),
          color: _loginLoading ? _indigo.withOpacity(0.55) : null,
          borderRadius: BorderRadius.circular(16),
          boxShadow: _loginLoading
              ? null
              : [
                  BoxShadow(
                      color: _indigo.withOpacity(0.35),
                      blurRadius: 16,
                      offset: const Offset(0, 6))
                ],
        ),
        child: _loginLoading
            ? const Center(
                child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        strokeWidth: 2.5, color: Colors.white)))
            : const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.login, color: Colors.white, size: 20),
                  SizedBox(width: 10),
                  Text('تسجيل الدخول',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold)),
                ],
              ),
      ),
    );
  }

  Widget _buildQuickLoginSection(bool isDark) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: isDark ? Colors.grey[800] : Colors.grey[100],
          borderRadius: BorderRadius.circular(18)),
      child: Column(
        children: [
          Text('تسجيل سريع للاختبار',
              style: TextStyle(
                  fontSize: 12,
                  color: isDark ? Colors.grey[400] : Colors.grey[500])),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _loginLoading ? null : () => _quickLogin('1111'),
                  icon: const Icon(Icons.admin_panel_settings, size: 17),
                  label:
                      const Text('أدمن (1111)', style: TextStyle(fontSize: 12)),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.orange,
                      side: const BorderSide(color: Colors.orange),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10))),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _loginLoading ? null : () => _quickLogin('2222'),
                  icon: const Icon(Icons.point_of_sale, size: 17),
                  label: const Text('كاشير (2222)',
                      style: TextStyle(fontSize: 12)),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.green,
                      side: const BorderSide(color: Colors.green),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10))),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─── Press-scale button ───────────────────────────────────────────────────────

class _PressButton extends StatefulWidget {
  final VoidCallback? onTap;
  final Widget child;
  const _PressButton({required this.onTap, required this.child});

  @override
  State<_PressButton> createState() => _PressButtonState();
}

class _PressButtonState extends State<_PressButton>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 100));
    _scale = Tween<double>(begin: 1.0, end: 0.98).animate(_ctrl);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: widget.onTap != null ? (_) => _ctrl.forward() : null,
      onTapUp: widget.onTap != null
          ? (_) {
              _ctrl.reverse();
              widget.onTap!();
            }
          : null,
      onTapCancel: () => _ctrl.reverse(),
      child: ScaleTransition(scale: _scale, child: widget.child),
    );
  }
}

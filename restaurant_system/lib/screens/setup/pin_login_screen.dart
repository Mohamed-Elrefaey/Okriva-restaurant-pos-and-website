import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';

import '../../config/app_config.dart';
import '../../services/background_sync_service.dart';
import '../../services/local_auth_service.dart';
import '../../services/local_database.dart';
import '../../services/secure_credentials_store.dart';
import '../../services/sync_service.dart';
import 'developer_password_screen.dart';
import 'restaurant_selection_screen.dart';

class PinLoginScreen extends StatefulWidget {
  final String restaurantName;
  final String branchName;

  /// Called after a successful online login so the app can trigger
  /// InitialSyncService and other post-login background work.
  final VoidCallback? onLoginSuccess;

  /// Navigation destinations supplied by main.dart.
  final Widget? adminDestination;
  final Widget? cashierDestination;

  const PinLoginScreen({
    super.key,
    required this.restaurantName,
    required this.branchName,
    this.onLoginSuccess,
    this.adminDestination,
    this.cashierDestination,
  });

  @override
  State<PinLoginScreen> createState() => _PinLoginScreenState();
}

class _PinLoginScreenState extends State<PinLoginScreen>
    with TickerProviderStateMixin {
  static const _indigo = Color(0xFF4F46E5);
  static const _violet = Color(0xFF7C3AED);

  final _pinCtrl = TextEditingController();

  late AnimationController _entranceCtrl;
  late AnimationController _errorCtrl;
  late Animation<double> _cardFade;
  late Animation<Offset> _cardSlide;
  late Animation<double> _errorFade;
  late Animation<Offset> _errorSlide;

  bool _obscurePin = true;
  bool _isLoading  = false;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();

    _entranceCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 450));
    _errorCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 300));

    _cardFade = Tween<double>(begin: 0, end: 1).animate(
        CurvedAnimation(parent: _entranceCtrl, curve: Curves.easeOut));
    _cardSlide =
        Tween<Offset>(begin: const Offset(0, 0.08), end: Offset.zero).animate(
            CurvedAnimation(
                parent: _entranceCtrl, curve: Curves.easeOutCubic));
    _errorFade = Tween<double>(begin: 0, end: 1).animate(
        CurvedAnimation(parent: _errorCtrl, curve: Curves.easeOut));
    _errorSlide =
        Tween<Offset>(begin: const Offset(0, -0.5), end: Offset.zero).animate(
            CurvedAnimation(parent: _errorCtrl, curve: Curves.easeOut));

    _entranceCtrl.forward();
  }

  @override
  void dispose() {
    _entranceCtrl.dispose();
    _errorCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  // ─── Helpers ──────────────────────────────────────────────────────────────

  Future<bool> _isOnline() async {
    final result = await Connectivity().checkConnectivity();
    return result.contains(ConnectivityResult.wifi) ||
        result.contains(ConnectivityResult.mobile) ||
        result.contains(ConnectivityResult.ethernet);
  }

  void _showError(String msg) {
    setState(() => _errorMsg = msg);
    _errorCtrl.forward(from: 0);
  }

  void _clearError() {
    if (_errorMsg != null) {
      setState(() => _errorMsg = null);
      _errorCtrl.reverse();
    }
  }

  // ─── Login ────────────────────────────────────────────────────────────────

  Future<void> _handlePinSubmit(String pin) async {
    if (pin.isEmpty) {
      _showError('يرجى إدخال الرقم السري');
      return;
    }
    setState(() => _isLoading = true);
    _clearError();

    final prefs          = await SharedPreferences.getInstance();
    final restaurantSlug = prefs.getString(StorageKeys.restaurantSlug) ?? '';
    final branchSlug     = prefs.getString(StorageKeys.branchSlug) ?? '';
    // The effective login slug: branch slug when set, else restaurant slug
    final loginSlug = branchSlug.isNotEmpty ? branchSlug : restaurantSlug;

    // ── Online path ──────────────────────────────────────────────────────────
    if (await _isOnline()) {
      try {
        final auth = context.read<AuthProvider>();
        final ok   = await auth
            .login(pin, restaurantSlug: loginSlug, appType: 'unified')
            .timeout(const Duration(seconds: 8));

        if (!mounted) return;

        if (ok && auth.currentUser != null) {
          // Immediately persist restaurant so offline login works next time
          await _cacheForOffline(auth, loginSlug, pin, prefs);
          // Restart background sync timers (they were stopped on the previous logout)
          SyncService.startPeriodicSync();
          BackgroundSyncService.startPeriodicSync();
          widget.onLoginSuccess?.call();
          _routeByRole(auth.currentUser!.role);
          return;
        }

        // auth.login returned false (wrong PIN, disabled user, etc.)
        _showError(auth.error ?? 'رقم سري غير صحيح');
        setState(() => _isLoading = false);
        return;

      } catch (e) {
        // 401-style errors from ApiException bubble up as auth.error = false path above.
        // Any other exception (timeout, socket) → fall through to offline.
        if (!mounted) return;
      }
    }

    // ── Offline path ─────────────────────────────────────────────────────────
    // 1. Try SecureStorage first — supports any role, survives logout.
    final cred = await SecureCredentialsStore.verifyPin(
      pin: pin,
      restaurantSlug: loginSlug,
    );
    if (!mounted) return;

    if (cred != null) {
      await LocalAuthService.setFromSecureCredential(cred);
      if (!mounted) return;
      _routeByRole(cred.role);
      return;
    }

    // 2. Fall back to SQLite (cashier only — PIN hash seeded by InitialSyncService).
    final offlineOk = await LocalAuthService.login(pin, loginSlug);
    if (!mounted) return;

    if (!offlineOk) {
      _showError(
        'لا توجد بيانات محلية لهذا الفرع.\n'
        'سجّل دخولك مرة واحدة عبر الإنترنت أولاً.',
      );
      setState(() => _isLoading = false);
      return;
    }

    _routeByRole(LocalAuthService.currentUser!.role);
  }

  Future<void> _cacheForOffline(
    AuthProvider auth,
    String loginSlug,
    String pin,
    SharedPreferences prefs,
  ) async {
    try {
      final user = auth.currentUser!;

      // 1. Persist restaurant to SQLite so LocalAuthService can find it.
      await LocalDatabase.upsertRestaurant({
        'id':   user.restaurantId,
        'slug': loginSlug,
        'name': widget.branchName.isNotEmpty
            ? widget.branchName
            : widget.restaurantName,
        'nameAr': '',
        'isActive': true,
        'acceptingWebOrders': true,
        'currentSerialNumber': 0,
      });

      await LocalDatabase.upsertUser(user.toJson());

      // 2. Persist hashed PIN to SecureStorage — survives logout, works for
      //    any role, expires after 15 days.
      await SecureCredentialsStore.saveCredential(
        userId:        user.id,
        name:          user.name,
        username:      user.username,
        role:          user.role,
        restaurantId:  user.restaurantId,
        restaurantSlug: loginSlug,
        pin:           pin,
      );
    } catch (_) {
      // Best-effort — don't block the login flow
    }
  }

  void _routeByRole(String role) {
    final isAdmin = role.toUpperCase() == 'ADMIN' ||
        role.toUpperCase() == 'MANAGER';

    final dest = isAdmin
        ? (widget.adminDestination ?? _fallback('admin'))
        : (widget.cashierDestination ?? _fallback('cashier'));

    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (_, __, ___) => dest,
        transitionsBuilder: (_, a, __, child) =>
            FadeTransition(opacity: a, child: child),
        transitionDuration: const Duration(milliseconds: 300),
      ),
    );
  }

  Widget _fallback(String role) => Scaffold(
        body: Center(child: Text('Missing $role destination')),
      );

  // ─── "تغيير المطعم" ───────────────────────────────────────────────────────

  void _onChangeRestaurant() {
    showDialog<void>(
      context: context,
      builder: (_) => DeveloperPasswordDialog(
        onSuccess: () {
          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(
              builder: (_) =>
                  const RestaurantSelectionScreen(isChanging: true),
            ),
            (_) => false,
          );
        },
      ),
    );
  }

  // ─── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final size   = MediaQuery.of(context).size;

    return Scaffold(
      body: Stack(
        children: [
          _buildBackground(isDark, size),
          SafeArea(
            child: Column(
              children: [
                _buildTopBar(isDark),
                Expanded(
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
          ),
        ],
      ),
    );
  }

  Widget _buildBackground(bool isDark, Size size) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? [const Color(0xFF1E1B4B), const Color(0xFF312E81)]
              : [_indigo, _violet],
        ),
      ),
    );
  }

  Widget _buildTopBar(bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          const Spacer(),
          TextButton.icon(
            icon: const Icon(Icons.swap_horiz, color: Colors.white70, size: 18),
            label: const Text(
              'تغيير المطعم',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
            onPressed: _onChangeRestaurant,
          ),
        ],
      ),
    );
  }

  Widget _buildCard(bool isDark, Size size) {
    return Container(
      width: 420,
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withOpacity(0.07)
            : Colors.white.withOpacity(0.95),
        borderRadius: BorderRadius.circular(24),
        border:
            Border.all(color: Colors.white.withOpacity(isDark ? 0.12 : 0.6)),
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
          _buildHeader(isDark),
          const SizedBox(height: 20),
          _buildLocationChip(isDark),
          const SizedBox(height: 20),
          if (_errorMsg != null) ...[
            FadeTransition(
              opacity: _errorFade,
              child: SlideTransition(
                position: _errorSlide,
                child: _buildErrorBanner(),
              ),
            ),
            const SizedBox(height: 14),
          ],
          _buildPinField(isDark),
          const SizedBox(height: 24),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _indigo,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: _isLoading
                ? null
                : () => _handlePinSubmit(_pinCtrl.text.trim()),
            child: _isLoading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Text('دخول', style: TextStyle(fontSize: 16)),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(bool isDark) {
    final textColor = isDark ? Colors.white : const Color(0xFF111827);
    return Column(
      children: [
        Container(
          width: 64, height: 64,
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [_indigo, _violet]),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: _indigo.withOpacity(0.4),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: const Icon(Icons.restaurant, size: 34, color: Colors.white),
        ),
        const SizedBox(height: 14),
        Text(
          'QuickServe',
          style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.bold,
              color: textColor),
        ),
        const SizedBox(height: 4),
        Text(
          'أدخل الرقم السري للدخول',
          style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.grey[400] : Colors.grey[600]),
        ),
      ],
    );
  }

  Widget _buildLocationChip(bool isDark) {
    final bg    = isDark ? Colors.white.withOpacity(0.08) : _indigo.withOpacity(0.06);
    final color = isDark ? Colors.grey[300]! : _indigo;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
          color: bg, borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          Icon(Icons.location_on_outlined, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${widget.restaurantName} — ${widget.branchName}',
              style: TextStyle(
                  fontSize: 13,
                  color: color,
                  fontWeight: FontWeight.w500),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.red.withOpacity(0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.red.withOpacity(0.2)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: Colors.red, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(_errorMsg!,
                style: const TextStyle(color: Colors.red, fontSize: 13)),
          ),
        ],
      ),
    );
  }

  Widget _buildPinField(bool isDark) {
    final fill   = isDark ? Colors.grey[800]! : Colors.grey[50]!;
    final border = isDark ? Colors.grey[700]! : Colors.grey[300]!;
    final label  = isDark ? Colors.grey[300]! : Colors.grey[600]!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('الرقم السري',
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: label)),
        const SizedBox(height: 8),
        TextField(
          controller:      _pinCtrl,
          obscureText:     _obscurePin,
          textAlign:       TextAlign.center,
          keyboardType:    TextInputType.number,
          textInputAction: TextInputAction.done,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
          style: TextStyle(
              fontSize: 24,
              letterSpacing: 10,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : const Color(0xFF111827)),
          onChanged: (_) => _clearError(),
          onSubmitted: (v) => _handlePinSubmit(v.trim()),
          enabled: !_isLoading,
          decoration: InputDecoration(
            filled: true, fillColor: fill,
            counterText: '',
            prefixIcon: const Icon(Icons.lock, color: _indigo, size: 20),
            suffixIcon: IconButton(
              icon: Icon(
                _obscurePin
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                color: isDark ? Colors.grey[400] : Colors.grey[500],
                size: 20,
              ),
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
}

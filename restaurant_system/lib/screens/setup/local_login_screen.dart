import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/providers/settings_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/utils/url_helper.dart';

import '../../services/local_auth_service.dart';
import '../../services/local_database.dart';
import '../../services/restaurant_api_service.dart';
import '../../services/user_service.dart';
import '../../services/developer_auth_service.dart';
import '../../services/user_status_service.dart';
import '../../providers/pos_provider.dart';
import '../developer/developer_dashboard_screen.dart';
import 'package:quickserve_shared/models/user_role.dart';
import 'package:quickserve_shared/utils/log.dart';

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

  final _pinCtrl = TextEditingController();
  final _focusNode = FocusNode();
  bool _isLoading = false;
  String? _errorMsg;

  bool _isConnected = false;
  String _serverUrl = 'https://qasr-elsham.up.railway.app';

  late AnimationController _shakeCtrl;
  late Animation<double> _shakeAnim;

  @override
  void initState() {
    super.initState();
    _shakeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
    _shakeAnim = TweenSequence([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: -8.0), weight: 1),
      TweenSequenceItem(tween: Tween(begin: -8.0, end: 8.0), weight: 2),
      TweenSequenceItem(tween: Tween(begin: 8.0, end: -8.0), weight: 2),
      TweenSequenceItem(tween: Tween(begin: -8.0, end: 8.0), weight: 2),
      TweenSequenceItem(tween: Tween(begin: 8.0, end: 0.0), weight: 1),
    ]).animate(_shakeCtrl);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusNode.requestFocus();
      _loadServerUrl();
      _syncUsersOnStartup();
    });
  }

  @override
  void dispose() {
    _shakeCtrl.dispose();
    _pinCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _syncUsersOnStartup() async {
    try {
      final api = context.read<RestaurantApiService>();
      await UserService.syncOnStartup(api);
    } catch (e) {
      Log.w('LocalLogin', '_syncUsersOnStartup failed', e);
    }
  }

  Future<void> _loadServerUrl() async {
    final saved = await OfflineDatabaseService.getPreference('server_url');
    // Honour a saved URL only if it's a real hosted server — ignore stale
    // localhost/LAN addresses so the app uses the hosted backend (Railway).
    if (saved != null && saved.isNotEmpty && !UrlHelper.isLocalUrl(saved)) {
      UrlHelper.setOverride(saved);
    }
    if (mounted) setState(() => _serverUrl = UrlHelper.getBaseUrl());
    _checkConnection();
  }

  Future<void> _checkConnection() async {
    if (!mounted) return;
    try {
      final res = await http
          .get(Uri.parse('$_serverUrl/health'))
          .timeout(const Duration(seconds: 3));
      if (mounted) setState(() => _isConnected = res.statusCode == 200);
    } catch (_) {
      if (mounted) setState(() => _isConnected = false);
    }
  }

  void _showServerSettings() {
    final urlCtrl = TextEditingController(
      text: _serverUrl.isNotEmpty ? _serverUrl : UrlHelper.productionUrl,
    );

    showDialog(
      context: context,
      builder: (ctx) {
        bool testing = false;
        bool success = false;
        String message = '';

        return StatefulBuilder(
          builder: (ctx, setDlg) {
            return Directionality(
              textDirection: TextDirection.rtl,
              child: AlertDialog(
                title: const Row(
                  children: [
                    Icon(Icons.wifi, color: Colors.blue),
                    SizedBox(width: 8),
                    Text('إعدادات السيرفر'),
                  ],
                ),
                content: SizedBox(
                  width: 340,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const Text(
                        'رابط السيرفر',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      TextField(
                        controller: urlCtrl,
                        textDirection: TextDirection.ltr,
                        keyboardType: TextInputType.url,
                        decoration: const InputDecoration(
                          hintText: 'https://qasr-elsham.up.railway.app',
                          isDense: true,
                          border: OutlineInputBorder(),
                          prefixIcon: Icon(Icons.link, size: 18),
                        ),
                        onChanged: (_) => setDlg(() {
                          success = false;
                          message = '';
                        }),
                      ),
                      if (message.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          message,
                          style: TextStyle(
                            color: success ? Colors.green : Colors.red,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('إلغاء'),
                  ),
                  OutlinedButton.icon(
                    onPressed: testing
                        ? null
                        : () async {
                            final url = urlCtrl.text.trim().replaceAll(
                              RegExp(r'/+$'),
                              '',
                            );
                            if (url.isEmpty) return;
                            setDlg(() {
                              testing = true;
                              message = 'جاري الاتصال...';
                              success = false;
                            });
                            try {
                              final res = await http
                                  .get(Uri.parse('$url/health'))
                                  .timeout(const Duration(seconds: 5));
                              setDlg(() {
                                testing = false;
                                success = res.statusCode == 200;
                                message = success
                                    ? '✅ تم الاتصال بنجاح'
                                    : '❌ رد ${res.statusCode}';
                              });
                            } catch (_) {
                              setDlg(() {
                                testing = false;
                                message = '❌ تعذر الاتصال — تأكد من الشبكة';
                              });
                            }
                          },
                    icon: testing
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.wifi_tethering, size: 16),
                    label: const Text('اختبار'),
                  ),
                  ElevatedButton.icon(
                    onPressed: success
                        ? () async {
                            final url = urlCtrl.text.trim().replaceAll(
                              RegExp(r'/+$'),
                              '',
                            );
                            await OfflineDatabaseService.savePreference(
                              'server_url',
                              url,
                            );
                            UrlHelper.setOverride(url);
                            if (mounted) {
                              setState(() {
                                _serverUrl = url;
                                _isConnected = true;
                              });
                            }
                            try {
                              await LocalDatabase.syncUsersFromServerDirect(
                                url,
                              );
                            } catch (e) {
                              Log.w(
                                'LocalLogin',
                                '_showServerSettings failed',
                                e,
                              );
                            }
                            if (ctx.mounted) Navigator.of(ctx).pop();
                          }
                        : null,
                    icon: const Icon(Icons.save, size: 16),
                    label: const Text('حفظ'),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _manualSync() async {
    if (_isLoading) return;
    setState(() => _isLoading = true);
    try {
      final api = context.read<RestaurantApiService>();
      await UserService.forceSyncFromServer(api);
      final count = await LocalDatabase.getLocalUsersCount();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('تمت المزامنة: $count مستخدم'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('فشلت المزامنة — الخادم غير متصل'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _submit() async {
    final pin = _pinCtrl.text.trim();
    if (pin.isEmpty || _isLoading) return;

    setState(() {
      _isLoading = true;
      _errorMsg = null;
    });

    final api = context.read<RestaurantApiService>();
    String result = await LocalAuthService.loginByPin(pin, api: api);

    if (!mounted) return;

    if (result == LoginResult.ok) {
      final user = LocalAuthService.currentUser!;
      final authProvider = context.read<AuthProvider>();
      final posProvider = context.read<PosProvider>();
      authProvider.setCurrentUser(user);
      // Refresh the JWT in the background so admin API calls don't 401 once the
      // previously stored token passes its 24h expiry.
      // The authenticated screen should appear immediately. Token refresh can
      // make a network request and migrate local rows, so never hold the
      // navigation animation (or the whole UI) hostage to it.
      unawaited(LocalAuthService.refreshDeviceTokenIfOnline(pin, api));

      // Connect socket and start periodic status check for force-logout
      final roomId = user.branchId ?? user.restaurantId;
      posProvider.connectSocket(roomId);
      UserStatusService.instance.startMonitoring(user.id);

      _routeByRole(user.role, pin);
      return;
    }

    // No users in system — users must be synced from server on first install
    if (result == LoginResult.noUsers) {
      _pinCtrl.clear();
      setState(() {
        _isLoading = false;
        _errorMsg =
            '⚠️ لا يوجد مستخدمون. تأكد من الاتصال بالسيرفر وأعد تشغيل التطبيق';
      });
      _shakeCtrl.forward(from: 0);
      return;
    }

    // PIN not found on server — show clear error, no registration form
    if (result == LoginResult.notFound) {
      _pinCtrl.clear();
      setState(() {
        _isLoading = false;
        _errorMsg = '❌ المستخدم غير موجود';
      });
      _shakeCtrl.forward(from: 0);
      _focusNode.requestFocus();
      return;
    }

    // User is disabled
    if (result == LoginResult.blockedInactive) {
      _pinCtrl.clear();
      setState(() {
        _isLoading = false;
        _errorMsg = '⚠️ هذا المستخدم معطل حالياً. الرجاء التواصل مع المدير';
      });
      _shakeCtrl.forward(from: 0);
      _focusNode.requestFocus();
      return;
    }

    // Server-first login failed — try server bootstrap as secondary fallback
    if (result == LoginResult.wrongPin && mounted) {
      final bootstrapped = await LocalAuthService.tryServerBootstrap(pin, api);
      if (bootstrapped && mounted) {
        final user = LocalAuthService.currentUser!;
        context.read<AuthProvider>().setCurrentUser(user);
        _routeByRole(user.role, pin);
        return;
      }
    }

    _pinCtrl.clear();
    setState(() {
      _isLoading = false;
      _errorMsg = 'رقم سري خاطئ';
    });
    _shakeCtrl.forward(from: 0);
    _focusNode.requestFocus();
  }

  void _routeByRole(String role, String pin) {
    // Called after an async PIN check. If the user popped the screen in the
    // meantime the State has no live context — pushing on it throws
    // "widget has been unmounted, so the State no longer has a context".
    if (!mounted) return;
    final upper = UserRole.normalize(role);
    if (upper == UserRole.developer) {
      // Auto-authenticate developer so they don't get asked for PIN again
      context.read<DeveloperAuthService>().authenticate(pin);
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const DeveloperDashboardScreen()),
      );
      return;
    }
    final isAdmin = UserRole.isAdmin(upper);
    final dest = isAdmin
        ? (widget.adminDestination ?? _fallback('admin'))
        : (widget.cashierDestination ?? _fallback('cashier'));
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (_, _, _) => dest,
        transitionsBuilder: (_, a, _, child) =>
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
      body: Stack(
        children: [
          // Main gradient background + login form
          Container(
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

          // WiFi connection badge — top-left
          Positioned(
            top: 12,
            left: 12,
            child: SafeArea(
              child: GestureDetector(
                onTap: _showServerSettings,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: _isConnected
                          ? Colors.greenAccent.withValues(alpha: 0.6)
                          : Colors.white24,
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _isConnected ? Icons.wifi : Icons.wifi_off,
                        size: 16,
                        color: _isConnected
                            ? Colors.greenAccent
                            : Colors.white54,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        _isConnected ? 'متصل' : 'غير متصل',
                        style: TextStyle(
                          fontSize: 11,
                          color: _isConnected
                              ? Colors.greenAccent
                              : Colors.white54,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(bool isDark) {
    return Consumer<SettingsProvider>(
      builder: (_, sp, _) {
        Widget? logoWidget;
        if (sp.isLogoNetworkUrl && sp.logoUrl != null) {
          logoWidget = Image.network(
            sp.logoUrl!,
            height: 64,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          );
        } else if (sp.logoBytes != null) {
          logoWidget = Image.memory(
            sp.logoBytes!,
            height: 64,
            fit: BoxFit.contain,
          );
        }

        return Column(
          children: [
            if (logoWidget != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: logoWidget,
              ),
              const SizedBox(height: 12),
            ] else ...[
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(
                  Icons.restaurant,
                  size: 36,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 12),
            ],
            Text(
              sp.nameAr ?? 'RestoPOS',
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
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
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.white.withValues(alpha: 0.95);
    final borderColor = Colors.white.withValues(alpha: isDark ? 0.12 : 0.6);

    return AnimatedBuilder(
      animation: _shakeAnim,
      builder: (_, child) => Transform.translate(
        offset: Offset(_shakeAnim.value, 0),
        child: child,
      ),
      child: Container(
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: borderColor),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.15),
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
                Icon(
                  Icons.lock_outline_rounded,
                  size: 18,
                  color: isDark ? Colors.white54 : Colors.grey.shade500,
                ),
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
            if (_errorMsg != null) ...[
              const SizedBox(height: 12),
              Text(
                _errorMsg!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.red, fontSize: 13),
              ),
            ],

            const SizedBox(height: 20),

            // Submit button.  The Material button animates between its
            // enabled and disabled text styles via TextStyle.lerp; if one
            // side has inherit:true and the other inherit:false the lerp
            // throws "Failed to interpolate TextStyles with different
            SizedBox(
              height: 48,
              child: ElevatedButton(
                onPressed: _isLoading ? null : _submit,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _indigo,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: Colors.grey.shade300,
                  disabledForegroundColor: Colors.white54,
                  textStyle: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
                child: _isLoading
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('دخول'),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 36,
              child: TextButton.icon(
                onPressed: _isLoading ? null : _manualSync,
                icon: Icon(
                  Icons.sync,
                  size: 16,
                  color: Colors.white.withValues(alpha: 0.7),
                ),
                label: Text(
                  'مزامنة المستخدمين',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.7),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPinField(bool isDark) {
    return TextField(
      controller: _pinCtrl,
      focusNode: _focusNode,
      obscureText: true,
      obscuringCharacter: '●',
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      textAlign: TextAlign.center,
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
            ? Colors.white.withValues(alpha: 0.05)
            : Colors.grey.shade100,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _indigo, width: 2),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
      onSubmitted: (_) => _submit(),
      onChanged: (v) {
        setState(() => _errorMsg = null);
      },
    );
  }
}

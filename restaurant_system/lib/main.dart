import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';
import 'services/user_status_service.dart';

import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import 'package:quickserve_shared/providers/orders_provider.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/providers/menu_provider.dart';
import 'package:quickserve_shared/providers/customers_provider.dart';
import 'package:quickserve_shared/providers/settings_provider.dart';
import 'package:quickserve_shared/providers/time_settings_provider.dart';
import 'package:quickserve_shared/providers/drivers_provider.dart';
import 'package:quickserve_shared/providers/global_extras_provider.dart';
import 'screens/setup/local_login_screen.dart';
import 'screens/setup/server_setup_screen.dart';

import 'providers/pos_provider.dart';
import 'providers/shift_provider.dart';
import 'providers/branch_provider.dart';
import 'providers/connection_provider.dart';
import 'providers/session_provider.dart';
import 'providers/users_provider.dart';

import 'services/print_service.dart';
import 'services/restaurant_api_service.dart';
import 'services/socket_service.dart';
import 'services/connectivity_service.dart';
import 'services/local_auth_service.dart';
import 'services/user_service.dart';
import 'services/developer_auth_service.dart';
import 'services/drivers_shift_service.dart';
import 'services/shift_service.dart';
import 'services/local_database.dart';
import 'screens/admin/dashboard_screen.dart';
import 'screens/admin/orders_screen.dart';
import 'screens/admin/products_screen.dart';
import 'screens/admin/categories_screen.dart';
import 'screens/admin/users_screen.dart';
import 'screens/admin/reports_screen.dart';
import 'screens/admin/customers_screen.dart';
import 'screens/admin/areas_screen.dart';
import 'screens/admin/drivers_screen.dart';
import 'screens/admin/global_extras_screen.dart';
import 'screens/admin/expenses_screen.dart';
import 'screens/admin/offers_screen.dart';
import 'screens/admin/slides_screen.dart';
import 'screens/admin/settings_screen.dart';
import 'screens/pos/all_orders_screen.dart';
import 'screens/pos/delivery_screen.dart';
import 'screens/pos/unpaid_orders_screen.dart';
import 'screens/pos/web_orders_panel.dart';
import 'screens/pos/printer_settings_dialog.dart';
import 'widgets/pos/cart_panel.dart';
import 'widgets/pos/menu_panel.dart';
import 'widgets/pos/shift_button.dart';
import 'themes/admin_theme.dart';
import 'themes/pos_theme.dart';

/// Global navigator key for showing dialogs outside widget tree (e.g. force-logout from socket).
final GlobalKey<NavigatorState> forceLogoutNavigatorKey = GlobalKey<NavigatorState>();

/// Handle force-logout event: clear session, show dialog, redirect to login.
Future<void> handleForceLogout(Map<String, dynamic> data) async {
  final message = data['message'] as String? ?? 'تم تعطيل حسابك من قبل المدير';
  debugPrint('handleForceLogout: $message');

  await LocalAuthService.logout();
  await AuthProvider(null).logout();

  final ctx = forceLogoutNavigatorKey.currentContext;
  if (ctx == null) return;
  if (!ctx.mounted) return;

  showDialog(
    context: ctx,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: Colors.red),
          SizedBox(width: 8),
          Text('تم تعطيل الحساب'),
        ],
      ),
      content: Text(message),
      actions: [
        ElevatedButton(
          onPressed: () {
            Navigator.of(context).pushAndRemoveUntil(
              MaterialPageRoute(
                builder: (_) => LocalLoginScreen(
                  adminDestination: AdminLayout(),
                  cashierDestination: PosLayout(),
                ),
              ),
              (route) => false,
            );
          },
          child: const Text('تسجيل الدخول'),
        ),
      ],
    ),
  );
}

// مثيل API مشترك بين الخدمات الخلفية والواجهة — يحمل التوكن الصحيح.
final RestaurantApiService _sharedApiService = RestaurantApiService();

/// Reads time/date settings from the local SQLite preferences table.
Future<Map<String, dynamic>?> _loadLocalTimeSettingsFromSqlite() async {
  try {
    final mode      = await OfflineDatabaseService.getPreference('time_mode');
    final offsetStr = await OfflineDatabaseService.getPreference('time_offset_minutes');
    final tz        = await OfflineDatabaseService.getPreference('timezone');
    final fmt       = await OfflineDatabaseService.getPreference('time_format');
    final dateFmt   = await OfflineDatabaseService.getPreference('date_format');
    final baseTime  = await OfflineDatabaseService.getPreference('manual_base_time');
    final baseSetAt = await OfflineDatabaseService.getPreference('manual_base_set_at');
    if (mode == null) return null;
    return {
      'timeMode': mode,
      'timeOffsetMinutes': int.tryParse(offsetStr ?? '0') ?? 0,
      'timezone': tz ?? 'Africa/Cairo',
      'timeFormat': fmt ?? '24h',
      'dateFormat': dateFmt ?? 'dd/MM/yyyy',
      if (baseTime != null && baseTime.isNotEmpty) 'manualBaseTime': baseTime,
      if (baseSetAt != null && baseSetAt.isNotEmpty) 'manualBaseSetAt': baseSetAt,
    };
  } catch (_) {
    return null;
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  await windowManager.ensureInitialized();
  await windowManager.setMinimumSize(const Size(1024, 768));
  await windowManager.setTitle('QuickServe POS');

  await initializeDateFormatting('ar', null);

  await LocalDatabase.init();

  // Load operator-configured LAN server URL (saved in setup screen).
  // Must happen before any API/sync calls so UrlHelper.getBaseUrl() is correct.
  final savedServerUrl = await OfflineDatabaseService.getPreference('server_url');
  if (savedServerUrl != null && savedServerUrl.isNotEmpty) {
    UrlHelper.setOverride(savedServerUrl);
    debugPrint('main: server URL = $savedServerUrl');
  }

  // Check if first-launch setup screen has been completed.
  final setupComplete = (await OfflineDatabaseService.getPreference('setup_complete')) == '1';

  // Pre-cache shift state so ShiftService.isShiftActiveSync() returns a
  // meaningful value before the POS screen is first rendered, eliminating
  // the async gap between the first frame and checkActiveShift().
  await ShiftService.init();

  // Create default users if DB is empty (first launch / offline mode)
  final createdDefaults = await LocalDatabase.ensureDefaultUsers();

  await LocalAuthService.tryAutoLogin();

  // Check if CASHIER should auto-login (skip PIN screen entirely)
  final cashierAutoLogin = LocalAuthService.isLoggedIn &&
      LocalAuthService.currentUser?.role.toUpperCase() == 'CASHIER';

  // Restore the saved JWT so API calls work immediately. If the JWT payload
  // contains an `exp` claim and it's past, clear the token to force re-login.
  final savedToken = await LocalAuthService.getDeviceToken();
  if (savedToken != null && savedToken.isNotEmpty) {
    bool expired = true;
    try {
      final parts = savedToken.split('.');
      if (parts.length == 3) {
        final payload = jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
        ) as Map<String, dynamic>;
        final exp = payload['exp'] as int?;
        if (exp != null) {
          expired = DateTime.now().millisecondsSinceEpoch > exp * 1000;
        }
      }
    } catch (_) {}
    if (expired) {
      debugPrint('main: stored JWT expired — clearing session');
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('device_branch_token');
      await LocalDatabase.clearCurrentSession();
    } else {
      _sharedApiService.setToken(savedToken);
      debugPrint('main: JWT token restored from storage');
    }
  }

  // Set active branch on the shared API service so X-Branch-ID header
  // is sent during startup sync calls (customers, areas, etc.).
  final autoBranchId = LocalAuthService.currentBranchId;
  if (autoBranchId != null && autoBranchId.isNotEmpty) {
    _sharedApiService.setActiveBranchId(autoBranchId);
    debugPrint('main: set activeBranchId=$autoBranchId for startup sync');
  }

  // Sync users, customers, areas + drivers to local cache for offline resilience
  unawaited(_syncUsersOnStartup());
  unawaited(_syncCustomersOnStartup());
  unawaited(_syncAreasOnStartup());
  unawaited(_syncDriversOnStartup());

  // Register force-logout handler once — survives socket disconnect/reconnect
  SocketService.onForceLogout(handleForceLogout);

  runApp(QuickServeApp(
    showDefaultPinWarning: createdDefaults,
    cashierAutoLogin: cashierAutoLogin,
    setupComplete: setupComplete,
  ));
}

Future<void> _syncUsersOnStartup() async {
  debugPrint('main: _syncUsersOnStartup — starting...');
  try {
    // Primary path: no-auth direct HTTP sync — works on first install before any JWT exists
    final baseUrl = UrlHelper.getBaseUrl();
    final synced = await LocalDatabase.syncUsersFromServerDirect(baseUrl);
    if (synced) {
      final count = await LocalDatabase.getLocalUsersCount();
      debugPrint('main: _syncUsersOnStartup — direct sync done, $count users in local cache');
      return;
    }
    // Fallback: JWT-based sync (for already-logged-in sessions when token is available)
    if (_sharedApiService.token != null) {
      await LocalDatabase.syncUsersFromServer(_sharedApiService);
      final count = await LocalDatabase.getLocalUsersCount();
      debugPrint('main: _syncUsersOnStartup — JWT sync done, $count users in local cache');
    } else {
      debugPrint('main: _syncUsersOnStartup — server unreachable, keeping local cache');
    }
  } catch (e) {
    debugPrint('main: _syncUsersOnStartup — error: $e');
  }
}

Future<void> _syncCustomersOnStartup() async {
  try {
    if (_sharedApiService.token == null) return;
    final rid = await LocalDatabase.resolveRestaurantId();
    if (rid == null || rid.isEmpty) return;
    final serverCustomers = await _sharedApiService.getCustomers();
    if (serverCustomers.isNotEmpty) {
      await OfflineDatabaseService.syncCustomers(
        serverCustomers.map((c) => c.toJson()).toList(), rid);
      debugPrint('main: synced ${serverCustomers.length} customers from server');
    }
  } catch (e) {
    debugPrint('main: customer sync skipped (offline?): $e');
  }
}

Future<void> _syncAreasOnStartup() async {
  try {
    if (_sharedApiService.token == null) return;
    final rid = await LocalDatabase.resolveRestaurantId();
    if (rid == null || rid.isEmpty) return;
    final serverAreas = await _sharedApiService.getAreas();
    if (serverAreas.isNotEmpty) {
      await OfflineDatabaseService.syncAreas(
        serverAreas.map((a) => a.toJson()).toList(), rid);
      debugPrint('main: synced ${serverAreas.length} areas from server');
    }
  } catch (e) {
    debugPrint('main: area sync skipped (offline?): $e');
  }
}

Future<void> _syncDriversOnStartup() async {
  try {
    if (_sharedApiService.token == null) return;
    final rid = await LocalDatabase.resolveRestaurantId();
    if (rid == null || rid.isEmpty) return;
    final serverDrivers = await _sharedApiService.getDrivers();
    if (serverDrivers.isNotEmpty) {
      await OfflineDatabaseService.syncDrivers(
        serverDrivers.map((d) => d.toJson()).toList(), rid);
      debugPrint('main: synced ${serverDrivers.length} drivers from server');
    }
  } catch (e) {
    debugPrint('main: driver sync skipped (offline?): $e');
  }
}

class QuickServeApp extends StatefulWidget {
  final bool showDefaultPinWarning;
  final bool cashierAutoLogin;
  final bool setupComplete;
  const QuickServeApp({
    super.key,
    this.showDefaultPinWarning = false,
    this.cashierAutoLogin = false,
    this.setupComplete = true,
  });

  @override
  State<QuickServeApp> createState() => _QuickServeAppState();
}

class _QuickServeAppState extends State<QuickServeApp> with WindowListener {
  final _apiService = _sharedApiService;
  late bool _setupComplete;

  static bool _isAdminRole(AuthProvider auth) {
    final role = auth.currentUser?.role.toUpperCase() ?? '';
    return role == 'ADMIN' || role == 'MANAGER';
  }

  @override
  void initState() {
    super.initState();
    _setupComplete = widget.setupComplete;
    windowManager.addListener(this);
    windowManager.setPreventClose(true);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  /// Called when user clicks X or presses Alt+F4.
  @override
  void onWindowClose() async {
    // Let the shift persist across app restarts — user ends shift manually.
    // Just close the window cleanly.
    await windowManager.setPreventClose(false);
    await windowManager.close();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<RestaurantApiService>.value(value: _apiService),
        ChangeNotifierProvider(create: (_) => AdminThemeProvider()),
        ChangeNotifierProvider(create: (_) => PosThemeProvider()),
        ChangeNotifierProvider(create: (_) => AuthProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => BranchProvider()),
        ChangeNotifierProxyProvider<AuthProvider, ProductsProvider>(
          create: (_) =>
              ProductsProvider(_apiService, AuthProvider()),
          update: (_, auth, prev) =>
              prev ?? ProductsProvider(_apiService, auth),
        ),
        ChangeNotifierProvider(create: (_) => OrdersProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => CartProvider()),
        ChangeNotifierProvider(create: (_) => MenuProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => CustomersProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => SettingsProvider()),
        ChangeNotifierProvider(create: (_) => TimeSettingsProvider()),
        ChangeNotifierProvider(
          create: (_) => GlobalExtrasProvider(_apiService),
        ),
        ChangeNotifierProvider(
          create: (_) => DriversProvider(_apiService),
        ),
        ChangeNotifierProvider(create: (_) => PosProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => ShiftProvider()),
        ChangeNotifierProvider(create: (_) => SessionProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => UsersProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => ConnectionProvider()),
        ChangeNotifierProvider(
          create: (_) => DeveloperAuthService()..setApi(_apiService)..checkExistingSession(),
        ),
        Provider<PrintService>(create: (_) => PrintService(_apiService)),
      ],
      child: Consumer3<AdminThemeProvider, PosThemeProvider, AuthProvider>(
        builder: (context, adminTheme, posTheme, auth, _) {
          return MaterialApp(
            navigatorKey: forceLogoutNavigatorKey,
            title: 'QuickServe POS',
            debugShowCheckedModeBanner: false,
            themeAnimationDuration: Duration.zero,
            themeMode: _isAdminRole(auth) ? adminTheme.themeMode : posTheme.themeMode,
theme: _isAdminRole(auth) ? AdminTheme.getLightTheme() : PosTheme.getLightTheme(),
darkTheme: _isAdminRole(auth) ? AdminTheme.getDarkTheme() : PosTheme.getDarkTheme(),
            home: _buildHome(auth),
          );
        },
      ),
    );
  }

  Widget _buildHome(AuthProvider auth) {
    // First launch — show server setup screen to configure LAN IP
    if (!_setupComplete) {
      return ServerSetupScreen(
        onConfigured: () => setState(() => _setupComplete = true),
      );
    }

    // CASHIER auto-login: skip PIN screen, go directly to POS
    if (widget.cashierAutoLogin) {
      // Set the user on AuthProvider + init socket after build completes
      // so notifyListeners() doesn't trigger markNeedsBuild() during build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final currentUser = LocalAuthService.currentUser;
        if (currentUser != null && auth.currentUser == null) {
          auth.setCurrentUser(currentUser);
        }
        if (auth.currentUser == null) return;
        final api = context.read<RestaurantApiService>();
        final token = api.token;
        if (token != null && token.isNotEmpty) {
          final roomId = auth.currentUser!.branchId ?? auth.currentUser!.restaurantId;
          SocketService.connect(roomId, token, type: 'pos');
        }
        UserStatusService.instance.startMonitoring(auth.currentUser!.id);
      });
      return const PosLayout();
    }

    return LocalLoginScreen(
      adminDestination:       const AdminLayout(),
      cashierDestination:     const PosLayout(),
      showDefaultPinWarning:  widget.showDefaultPinWarning,
    );
  }
}

// ─── Admin layout ────────────────────────────────────────────────────────────

class AdminLayout extends StatefulWidget {
  const AdminLayout({super.key});

  @override
  State<AdminLayout> createState() => AdminLayoutState();
}

class AdminLayoutState extends State<AdminLayout> {
  int _selectedIndex = 0;

  /// Switch the admin navigation rail to the given tab index.
  void navigateToTab(int index) {
    if (index >= 0 && index < _screens.length) {
      setState(() => _selectedIndex = index);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadDataInBackground());
  }

  void _loadDataInBackground() {
    Future.microtask(() async {
      if (!mounted) return;

      try {
        final auth = context.read<AuthProvider>();
        final branchProvider = context.read<BranchProvider>();
        final apiService = context.read<RestaurantApiService>();
        String branchId = await LocalAuthService.getDeviceBranchId();
        if (branchId.isEmpty) {
          branchId = auth.currentUser?.branchId ?? '';
        }
        if (branchId.isNotEmpty) {
          branchProvider.setFromLogin(
            branchId: branchId,
            restaurantId: auth.currentUser?.restaurantId ?? branchId,
          );
          apiService.setActiveBranchId(branchId);
        }

        // Connect to socket as admin for real-time status updates
        if (branchId.isNotEmpty) {
          final token = apiService.token;
          if (token != null && token.isNotEmpty) {
            SocketService.connect(branchId, token, type: 'admin');
            SocketService.onConnectPermanent(() {
              if (auth.currentUser != null) {
                SocketService.emit('register-admin', {
                  'branchId': branchId,
                  'userId': auth.currentUser!.id,
                  'name': auth.currentUser!.name,
                  'timestamp': DateTime.now().toIso8601String(),
                });
              }
            });
            // Also register immediately if already connected
            if (SocketService.isConnected && auth.currentUser != null) {
              SocketService.emit('register-admin', {
                'branchId': branchId,
                'userId': auth.currentUser!.id,
                'name': auth.currentUser!.name,
                'timestamp': DateTime.now().toIso8601String(),
              });
            }
          }
        }
      } catch (e) {
        debugPrint('Branch load failed (non-critical): $e');
      }

      if (!mounted) return;
      // Sync users from server so local cache is fresh
      try {
        final api = context.read<RestaurantApiService>();
        await UserService.syncOnStartup(api);
      } catch (_) {}

      if (!mounted) return;
      try {
        await context.read<ProductsProvider>().loadData();
      } catch (e) {
        debugPrint('Admin products load failed (non-critical): $e');
      }
      if (!mounted) return;
      try {
        final auth = context.read<AuthProvider>();
        final rid  = auth.currentUser?.restaurantId ?? '';
        if (rid.isNotEmpty) {
          await context.read<OrdersProvider>().loadLocalOrders(rid);
        }
      } catch (e) {
        debugPrint('Admin orders load failed (non-critical): $e');
      }

      // Load logo + restaurant info into SettingsProvider from local SQLite
      if (!mounted) return;
      try {
        final profile = await LocalDatabase.getRestaurantProfile();
        if (!mounted) return;
        if (profile != null) {
          final sp = context.read<SettingsProvider>();
          final logo = profile['logo_base64'] as String?;
          if (logo != null && logo.isNotEmpty) {
            sp.updateSettings(logoUrl: logo);
          } else {
            sp.clearLogo();
          }
          final nameAr = profile['name_ar'] as String?;
          final nameEn = profile['name_en'] as String?;
          final phones = profile['phone_numbers'] as String?;
          if (nameAr != null) {
            sp.updateSettings(nameAr: nameAr, nameEn: nameEn, phoneNumbers: phones);
          }
        }
      } catch (e) {
        debugPrint('Local settings load failed (non-critical): $e');
      }

      // Load time/date settings from local SQLite preferences
      if (!mounted) return;
      try {
        final timeJson = await _loadLocalTimeSettingsFromSqlite();
        if (!mounted) return;
        if (timeJson != null) {
          await context.read<TimeSettingsProvider>().applyFromJson(timeJson);
          await TimeHelper.reload();
        }
      } catch (e) {
        debugPrint('Local time settings load failed (non-critical): $e');
      }
    });
  }

  static const List<_NavItem> _navItems = [
    _NavItem(Icons.dashboard, 'الرئيسية'),
    _NavItem(Icons.receipt_long, 'الطلبات'),
    _NavItem(Icons.restaurant_menu, 'المنتجات'),
    _NavItem(Icons.category, 'الفئات'),
    _NavItem(Icons.people, 'المستخدمين'),
    _NavItem(Icons.bar_chart, 'التقارير'),
    _NavItem(Icons.person, 'العملاء'),
    _NavItem(Icons.map, 'المناطق'),
    _NavItem(Icons.delivery_dining, 'السائقين'),
    _NavItem(Icons.add_box, 'إضافات عامة'),
    _NavItem(Icons.money_off, 'المصروفات'),
    _NavItem(Icons.local_offer, 'العروض'),
    _NavItem(Icons.image, 'إدارة الصور'),
    _NavItem(Icons.settings, 'الإعدادات'),
  ];

  static const List<Widget> _screens = [
    DashboardScreen(),
    OrdersScreen(),
    ProductsScreen(),
    CategoriesScreen(),
    UsersScreen(),
    ReportsScreen(),
    CustomersScreen(),
    AreasScreen(),
    DriversScreen(),
    GlobalExtrasScreen(),
    ExpensesScreen(),
    OffersScreen(),
    SlidesScreen(),
    SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Consumer<SettingsProvider>(
          builder: (ctx, sp, _) {
            Widget? logoWidget;
            if (sp.isLogoNetworkUrl && sp.logoUrl != null) {
              logoWidget = Image.network(sp.logoUrl!, height: 28, fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const SizedBox.shrink());
            } else if (sp.logoBytes != null) {
              logoWidget = Image.memory(sp.logoBytes!, height: 28, fit: BoxFit.contain);
            }
            return logoWidget != null
                ? Row(mainAxisSize: MainAxisSize.min, children: [
                    logoWidget,
                    const SizedBox(width: 10),
                    Text(_navItems[_selectedIndex].label),
                  ])
                : Text(_navItems[_selectedIndex].label);
          },
        ),
        actions: [
          Consumer<AdminThemeProvider>(
            builder: (context, themeProvider, _) {
              return IconButton(
                icon: Icon(
                  themeProvider.isDarkMode ? Icons.light_mode : Icons.dark_mode,
                ),
                tooltip: themeProvider.isDarkMode ? 'الوضع الفاتح' : 'الوضع الليلي',
                onPressed: () => themeProvider.toggleTheme(),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'تسجيل الخروج',
            onPressed: () async {
              final navigator = Navigator.of(context);
              final authProvider = context.read<AuthProvider>();
              final branchId = authProvider.currentUser?.branchId ?? '';
              if (branchId.isNotEmpty) {
                SocketService.emit('cashier:logout', {});
              }
              context.read<PosProvider>().resetShiftState();
              await LocalAuthService.logout();
              await authProvider.logout();
              UserStatusService.instance.stopMonitoring();
              SocketService.disconnect();
              navigator.pushAndRemoveUntil(
                MaterialPageRoute(
                  builder: (_) => const LocalLoginScreen(
                    adminDestination:   AdminLayout(),
                    cashierDestination: PosLayout(),
                  ),
                ),
                (_) => false,
              );
            },
          ),
        ],
      ),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 80,
            child: NavigationRail(
              selectedIndex: _selectedIndex,
              onDestinationSelected: (i) => setState(() => _selectedIndex = i),
              labelType: NavigationRailLabelType.selected,
              backgroundColor: colorScheme.surfaceContainerHighest,
              destinations: _navItems
                  .map(
                    (item) => NavigationRailDestination(
                      icon: Icon(item.icon),
                      label: Text(
                        item.label,
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  )
                  .toList(),
              trailing: const SizedBox.shrink(),
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(child: _screens[_selectedIndex]),
        ],
      ),
    );
  }
}

// ─── Nav item ─────────────────────────────────────────────────────────────────

class _NavItem {
  final IconData icon;
  final String label;
  const _NavItem(this.icon, this.label);
}

// ─── POS layout ──────────────────────────────────────────────────────────────

class PosLayout extends StatefulWidget {
  const PosLayout({super.key});

  @override
  State<PosLayout> createState() => _PosLayoutState();
}

class _PosLayoutState extends State<PosLayout> {
  bool _printerOk = false;
  bool _printerChecked = false;
  Timer? _timeSettingsTimer;
  Timer? _connectivityTimer;
  int _unpaidDeliveryCount = 0;
  int _lastOrdersVersion = -1;
  VoidCallback? _posListener;

  @override
  void initState() {
    super.initState();
    // Keep PosProvider in sync when ShiftProvider changes (shift started/ended
    // from shift_button or elsewhere).
    ShiftService().addListener(_onShiftChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _initPos());
  }

  void _onShiftChanged() {
    if (!mounted) return;
    final pos = context.read<PosProvider>();
    final shift = context.read<ShiftProvider>();
    final cached = ShiftService.isShiftActiveSync();
    if (cached != pos.hasActiveShift) {
      debugPrint('PosLayout: syncing PosProvider → $cached');
      pos.setShiftActive(cached);
    }
    if (cached != shift.isShiftActive) {
      shift.setShiftActive(cached);
    }
  }

  @override
  void dispose() {
    _timeSettingsTimer?.cancel();
    _connectivityTimer?.cancel();
    if (_posListener != null) {
      try { context.read<PosProvider>().removeListener(_posListener!); } catch (_) {}
    }
    try { ShiftService().removeListener(_onShiftChanged); } catch (_) {}
    super.dispose();
  }

  Future<void> _initPos() async {
    if (!mounted) return;
    final pos = context.read<PosProvider>();
    final products = context.read<ProductsProvider>();
    final orders = context.read<OrdersProvider>();
    final auth = context.read<AuthProvider>();
    final rid = auth.currentUser?.restaurantId ?? LocalAuthService.currentRestaurantId ?? '';

    // Single branch: read the persisted branch ID (set by refreshDeviceTokenIfOnline
    // after the first server login).  BranchProvider is the canonical source.
    final branchProvider = context.read<BranchProvider>();
    final apiService = context.read<RestaurantApiService>();
    final shiftProvider = context.read<ShiftProvider>();
    String branchId = await LocalAuthService.getDeviceBranchId();
    if (branchId.isEmpty) {
      branchId = auth.currentUser?.branchId ?? '';
    }
    if (branchId.isNotEmpty) {
      branchProvider.setFromLogin(
        branchId: branchId,
        restaurantId: rid.isNotEmpty ? rid : branchId,
      );
      apiService.setActiveBranchId(branchId);
    }

    debugPrint('_initPos: resolved branchId=$branchId');

    // Sync users from server so local cache is fresh for offline PIN login
    if (branchId.isNotEmpty && mounted) {
      try {
        final api = context.read<RestaurantApiService>();
        await UserService.syncOnStartup(api);
      } catch (_) {}
    }

    await pos.checkActiveShift(branchId);

    if (branchId.isNotEmpty) {
      await shiftProvider.loadShiftStatus(branchId);
    }

    await pos.init(products, orders,
        restaurantId: rid.isNotEmpty ? rid : null,
        branchId: branchId.isNotEmpty ? branchId : null);
    await pos.loadWebOrdersStatus();
    _startConnectivityWatcher();
    if (branchId.isNotEmpty) pos.connectSocket(branchId);
    _checkPrinterStatus();
    _schedulePrinterCheck();
    _loadLogoIntoSettings();
    _loadUnpaidDeliveryCount();
    _setupDeliveryBadgeListener();

    // Reload time settings when admin broadcasts a change (web orders server only)
    SocketService.on('settings:time_updated', (_) => _reloadTimeSettings());

    // Clear local cache when admin resets data from developer dashboard
    SocketService.onSystemReset((data) {
      debugPrint('🔄 System reset detected — clearing local cache');
      final messenger = kDebugMode ? ScaffoldMessenger.maybeOf(context) : null;
      LocalDatabase.clearAllOperationalData().then((_) {
        debugPrint('✅ Local cache cleared after system reset');
        messenger?.showSnackBar(const SnackBar(
          content: Text('تم إعادة ضبط النظام — تم تحديث البيانات'),
          backgroundColor: Colors.green,
        ));
      }).catchError((e) {
        debugPrint('❌ Failed to clear local cache: $e');
      });
    });

  }

  Future<void> _startShift() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('بداية شيفت'),
          content: const Text('هل تريد بدء شيفت جديد؟'),
          actionsAlignment: MainAxisAlignment.spaceBetween,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('بداية'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    final auth = context.read<AuthProvider>();
    final branchId = context.read<BranchProvider>().currentBranchId ?? '';
    if (branchId.isEmpty) return;

    await ShiftService.startShift(
      cashierId: auth.currentUser?.id ?? '',
      cashierName: auth.currentUser?.name ?? '',
      branchId: branchId,
    );
    if (!mounted) return;
    context.read<PosProvider>().setShiftActive(true);
    context.read<ShiftProvider>().setShiftActive(true);
    SocketService.emit('shift:start', {});
  }

  /// Loads time settings from local SQLite and applies them.
  Future<void> _reloadTimeSettings() async {
    if (!mounted) return;
    try {
      final timeJson = await _loadLocalTimeSettingsFromSqlite();
      if (timeJson != null && mounted) {
        await context.read<TimeSettingsProvider>().applyFromJson(timeJson);
        await TimeHelper.reload();
      }
    } catch (_) {}
  }

  Future<void> _loadLogoIntoSettings() async {
    if (!mounted) return;
    try {
      final profile = await LocalDatabase.getRestaurantProfile();
      if (!mounted) return;
      final sp = context.read<SettingsProvider>();
      final logo = profile?['logo_base64'] as String?;
      if (logo != null && logo.isNotEmpty) {
        sp.updateSettings(logoUrl: logo);
      } else {
        sp.clearLogo();
      }
      final nameAr = profile?['name_ar'] as String?;
      final nameEn = profile?['name_en'] as String?;
      final phones = profile?['phone_numbers'] as String?;
      if (nameAr != null) {
        sp.updateSettings(nameAr: nameAr, nameEn: nameEn, phoneNumbers: phones);
      }
    } catch (_) {}
  }

  void _startConnectivityWatcher() {
    _checkConnectivity();
    _connectivityTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _checkConnectivity(),
    );
  }

  Future<void> _checkConnectivity() async {
    final online = await ConnectivityService.isOnline();
    if (!mounted) return;
    final pos = context.read<PosProvider>();
    final wasOffline = !pos.isServerReachable;
    pos.updateServerReachable(online);
    // If the HTTP health check passes but the socket is still disconnected,
    // force a reconnection attempt so the app re-registers as a POS.
    if (online) {
      // Transitioned from offline → online — refresh cached data from server
      if (wasOffline) {
        debugPrint('PosLayout: connection restored — refreshing products from server');
        context.read<ProductsProvider>().loadData();
      }
      try {
        context.read<ConnectionProvider>().checkConnection();
      } catch (_) {}
    }
  }

  Future<void> _loadUnpaidDeliveryCount() async {
    if (!mounted) return;
    final auth = context.read<AuthProvider>();
    final branchId = auth.currentUser?.branchId ?? '';
    if (branchId.isEmpty) return;
    final count = await DriversShiftService.getUnpaidDeliveryCount(branchId);
    if (mounted) setState(() => _unpaidDeliveryCount = count);
  }

  void _setupDeliveryBadgeListener() {
    if (!mounted) return;
    final pos = context.read<PosProvider>();
    _posListener = () {
      if (pos.localOrdersVersion != _lastOrdersVersion && mounted) {
        _lastOrdersVersion = pos.localOrdersVersion;
        _loadUnpaidDeliveryCount();
      }
    };
    pos.addListener(_posListener!);
  }

  Future<void> _showDriversDialog() async {
    if (!mounted) return;
    final auth = context.read<AuthProvider>();
    final branchId = auth.currentUser?.branchId ?? '';
    final drivers = await DriversShiftService.getDriversInShift(branchId);
    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 600),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.blue.shade700,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 4),
                    const Icon(Icons.delivery_dining, color: Colors.white),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'السائقين — الشيفت الحالي',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                        textAlign: TextAlign.right,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              // Content
              if (drivers.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    'لا يوجد طلبات توصيل في هذا الشيفت',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey),
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.all(8),
                    itemCount: drivers.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) => _DriverTile(
                      driver: drivers[i],
                      onTap: () {
                        Navigator.of(ctx).pop();
                        _showDriverOrders(drivers[i]);
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _showDriverOrders(DriverShiftSummary driver) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 600),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.blue.shade700,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
                ),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back, color: Colors.white),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _showDriversDialog();
                      },
                    ),
                    Expanded(
                      child: Text(
                        driver.driverName,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                        textAlign: TextAlign.right,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
              // Summary bar
              Container(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
                color: Colors.grey.shade100,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _SummaryChip(
                      label: 'الإجمالي',
                      value: '${driver.totalOrders} طلب',
                      color: Colors.blue,
                    ),
                    _SummaryChip(
                      label: 'محصّل',
                      value: '${driver.paidRevenue.toInt()} ج.م',
                      color: Colors.green,
                    ),
                    _SummaryChip(
                      label: 'غير محصّل',
                      value: '${driver.unpaidRevenue.toInt()} ج.م',
                      color: Colors.red,
                    ),
                  ],
                ),
              ),
              // Orders list
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(8),
                  itemCount: driver.orders.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final order = driver.orders[i];
                    return ListTile(
                      dense: true,
                      title: Text(
                        '${order.orderNumber}  —  ${order.customerName}',
                        textAlign: TextAlign.right,
                      ),
                      subtitle: Text(
                        _fmtTime(order.createdAt),
                        textAlign: TextAlign.right,
                      ),
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: order.isPaid
                              ? Colors.green.shade100
                              : Colors.red.shade100,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '${order.total.toInt()} ج.م\n'
                          '${order.isPaid ? "محصّل" : "غير محصّل"}',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: order.isPaid
                                ? Colors.green.shade800
                                : Colors.red.shade800,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _fmtTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  Widget _verticalDivider() => Container(
    width: 1,
    height: 20,
    margin: const EdgeInsets.symmetric(horizontal: 6),
    color: Colors.white24,
  );

  Widget _statusDot(bool isMet) => Container(
    width: 6,
    height: 6,
    margin: const EdgeInsets.symmetric(horizontal: 1),
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: isMet ? Colors.green : Colors.red,
    ),
  );

  Future<void> _checkPrinterStatus() async {
    try {
      final ok = await context.read<PrintService>().hasReadyPrinter();
      if (mounted) setState(() { _printerOk = ok; _printerChecked = true; });
    } catch (_) {
      if (mounted) setState(() { _printerOk = false; _printerChecked = true; });
    }
  }

  void _schedulePrinterCheck() {
    Future.delayed(const Duration(seconds: 30), () {
      if (mounted) { _checkPrinterStatus(); _schedulePrinterCheck(); }
    });
  }

  void _openDialog(Widget screen) {
    showDialog(
      context: context,
      builder: (_) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: MediaQuery.of(context).size.width * 0.85,
            height: MediaQuery.of(context).size.height * 0.85,
            child: screen,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Consumer3<PosProvider, ProductsProvider, ConnectionProvider>(
      builder: (context, pos, products, conn, _) {
        final showWeb = pos.showWebOrdersPanel;
        return Scaffold(
          appBar: _buildAppBar(context, pos, conn),
          body: Column(
            children: [
              if (!context.watch<ShiftProvider>().isShiftActive)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  color: Colors.orange.shade100,
                  child: Row(
                    children: [
                      const Icon(Icons.warning_amber, color: Colors.orange, size: 24),
                      const SizedBox(width: 12),
                      Expanded(
                        child: const Text(
                          'لا يوجد شيفت نشط — ابدأ الشيفت لإنشاء طلبات',
                          style: TextStyle(color: Colors.orange, fontWeight: FontWeight.bold),
                          textAlign: TextAlign.right,
                        ),
                      ),
                      ElevatedButton(
                        onPressed: _startShift,
                        style: ElevatedButton.styleFrom(backgroundColor: Colors.orange),
                        child: const Text('بدء شيفت', style: TextStyle(color: Colors.white)),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: Row(
                  children: [
                    if (showWeb)
                      const Expanded(flex: 3, child: WebOrdersPanel()),
                    Expanded(
                      flex: showWeb ? 4 : 7,
                      child: MenuPanel(
                        categories: products.categories,
                        products: products.products,
                        isLoading: products.isLoading,
                      ),
                    ),
                    const Expanded(flex: 3, child: CartPanel()),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  PreferredSizeWidget _buildAppBar(
    BuildContext context,
    PosProvider pos,
    ConnectionProvider conn,
  ) {
    final auth = context.read<AuthProvider>();
    final settings = context.read<SettingsProvider>();
    final theme = context.read<PosThemeProvider>();
    final user = auth.currentUser;
    final cashierName = user?.name ?? 'كاشير';
    final initial = cashierName.isNotEmpty ? cashierName[0].toUpperCase() : 'K';

    return AppBar(
      automaticallyImplyLeading: false,
      titleSpacing: 0,
      title: Row(
        children: [
          // ── Left: cashier info ──────────────────────────────
          const SizedBox(width: 12),
          CircleAvatar(
            radius: 16,
            backgroundColor: Theme.of(context).colorScheme.primary,
            child: Text(
              initial,
              style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 14),
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(cashierName,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(width: 4),
          Builder(
            builder: (context) {
              final active = context.watch<PosProvider>().hasActiveShift;
              return Tooltip(
                message: active ? 'شيفت نشط' : 'لا يوجد شيفت',
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: active ? Colors.green : Colors.red,
                      ),
                    ),
                    const SizedBox(width: 4),
                    const ShiftButton(),
                  ],
                ),
              );
            },
          ),
          const SizedBox(width: 4),

          // Web orders toggle — compact, next to shift button
          Builder(
            builder: (context) {
              final adminEnabled = context.watch<SettingsProvider>().webOrdersEnabled;
              final canTurnOn = pos.isServerReachable && adminEnabled && pos.hasActiveShift;
              final isOn = pos.isServerReachable && pos.isAcceptingWebOrders && pos.hasActiveShift;
              final isBlocked = !isOn && !canTurnOn;

              String tooltip;
              Color labelColor;
              String label;
              if (!pos.isServerReachable) {
                tooltip = 'السيرفر غير متصل';
                label = 'غير متصل';
                labelColor = Colors.red;
              } else if (!adminEnabled) {
                tooltip = 'الطلبات الإلكترونية موقفة في إعدادات الأدمن';
                label = 'موقفة (أدمن)';
                labelColor = Colors.red;
              } else if (!pos.hasActiveShift) {
                tooltip = 'يجب بدء شيفت أولاً';
                label = 'بدون شيفت';
                labelColor = Colors.orange;
              } else if (isOn) {
                tooltip = 'طلبات الويب: مفعلة';
                label = 'مفعلة';
                labelColor = Colors.green;
              } else {
                tooltip = 'طلبات الويب: متوقفة';
                label = 'متوقفة';
                labelColor = Colors.red;
              }

              return Tooltip(
                message: tooltip,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _statusDot(pos.isServerReachable),
                    _statusDot(adminEnabled),
                    _statusDot(pos.hasActiveShift),
                    const SizedBox(width: 4),
                    Transform.scale(
                      scale: 0.75,
                      child: Switch(
                        value: isOn,
                        onChanged: (pos.isToggling || isBlocked)
                            ? null
                            : (v) => pos.toggleWebOrders(v),
                        activeThumbColor: Colors.green,
                        inactiveThumbColor: Colors.red,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Text(label, style: TextStyle(fontSize: 10, color: labelColor)),
                  ],
                ),
              );
            },
          ),
          const SizedBox(width: 4),

          // Connection status — compact, next to web toggle
          Tooltip(
            message: conn.isConnected ? 'متصل بالسيرفر' : 'غير متصل بالسيرفر',
            child: Icon(
              Icons.sensors,
              size: 22,
              color: conn.isConnected ? Colors.green : Colors.red,
            ),
          ),

          // ── Center: logo or restaurant name ────────────────
          Expanded(
            child: Center(
              child: _buildPosLogoOrName(settings),
            ),
          ),

          // ── Right: actions ──────────────────────────────────

          // Action icons
          Stack(
            clipBehavior: Clip.none,
            children: [
              IconButton(
                icon: const Icon(Icons.receipt_long),
                iconSize: 20,
                tooltip: 'كل الطلبات',
                onPressed: () => _openDialog(const AllOrdersScreen()),
              ),
              if (pos.webOrdersBadge > 0)
                Positioned(
                  right: 4,
                  top: 4,
                  child: _Badge(pos.webOrdersBadge),
                ),
            ],
          ),
          Stack(
            clipBehavior: Clip.none,
            children: [
              IconButton(
                icon: const Icon(Icons.payments_outlined),
                iconSize: 20,
                tooltip: 'غير مدفوع',
                onPressed: () => _openDialog(const UnpaidOrdersScreen()),
              ),
              if (pos.unpaidOrdersBadge > 0)
                Positioned(
                  right: 4,
                  top: 4,
                  child: _Badge(pos.unpaidOrdersBadge),
                ),
            ],
          ),
          Stack(
            clipBehavior: Clip.none,
            children: [
              IconButton(
                icon: const Icon(Icons.delivery_dining),
                iconSize: 20,
                tooltip: 'التوصيل',
                onPressed: () => _openDialog(const DeliveryScreen()),
              ),
              if (_unpaidDeliveryCount > 0)
                Positioned(
                  right: 4,
                  top: 4,
                  child: _Badge(_unpaidDeliveryCount),
                ),
            ],
          ),
          Tooltip(
            message: !_printerChecked
                ? 'جاري فحص الطابعة...'
                : (_printerOk ? 'الطابعة جاهزة — اضغط للإعدادات' : 'الطابعة غير متصلة — اضغط للإعدادات'),
            child: IconButton(
              iconSize: 20,
              onPressed: () => showDialog(
                context: context,
                builder: (_) => const PrinterSettingsDialog(),
              ),
              icon: !_printerChecked
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      _printerOk ? Icons.print : Icons.print_disabled,
                      size: 20,
                      color: _printerOk ? Colors.green : Colors.red,
                    ),
            ),
          ),
          _verticalDivider(),

          // Theme toggle
          IconButton(
            icon: Icon(theme.isDarkMode ? Icons.light_mode : Icons.dark_mode),
            iconSize: 20,
            tooltip: 'تبديل الثيم',
            onPressed: () => theme.toggleTheme(),
          ),
          _verticalDivider(),

          // Logout
          IconButton(
            icon: const Icon(Icons.logout),
            iconSize: 20,
            tooltip: 'تسجيل الخروج',
            onPressed: () async {
              final navigator = Navigator.of(context);
              final authProvider = context.read<AuthProvider>();
              final branchId = authProvider.currentUser?.branchId ?? '';
              if (branchId.isNotEmpty) {
                SocketService.emit('cashier:logout', {});
              }
              context.read<PosProvider>().resetShiftState();
              await LocalAuthService.logout();
              await authProvider.logout();
              UserStatusService.instance.stopMonitoring();
              SocketService.disconnect();
              navigator.pushAndRemoveUntil(
                MaterialPageRoute(
                  builder: (_) => const LocalLoginScreen(
                    adminDestination:   AdminLayout(),
                    cashierDestination: PosLayout(),
                  ),
                ),
                (_) => false,
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildPosLogoOrName(SettingsProvider settings) {
    if (settings.isLogoNetworkUrl && settings.logoUrl != null) {
      return Image.network(
        settings.logoUrl!,
        height: 36,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => Text(
          settings.restaurantName,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      );
    }
    if (settings.logoBytes != null) {
      return Image.memory(settings.logoBytes!, height: 36, fit: BoxFit.contain);
    }
    return Text(
      settings.restaurantName,
      style: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.bold,
        color: Theme.of(context).colorScheme.primary,
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final int count;
  const _Badge(this.count);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: const BoxDecoration(
          color: Colors.red, shape: BoxShape.circle),
      child: Text(
        '$count',
        style:
            const TextStyle(color: Colors.white, fontSize: 9),
      ),
    );
  }
}

class _DriverTile extends StatelessWidget {
  final DriverShiftSummary driver;
  final VoidCallback onTap;

  const _DriverTile({required this.driver, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      leading: CircleAvatar(
        backgroundColor: driver.unpaidCount > 0
            ? Colors.red.shade100
            : Colors.green.shade100,
        child: Text(
          driver.driverName.isNotEmpty ? driver.driverName[0] : '?',
          style: TextStyle(
            color: driver.unpaidCount > 0 ? Colors.red : Colors.green,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      title: Text(
        driver.driverName,
        textAlign: TextAlign.right,
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
      subtitle: Text(
        '${driver.totalOrders} طلب  •  '
        '${driver.paidCount} محصّل  •  '
        '${driver.unpaidCount} غير محصّل',
        textAlign: TextAlign.right,
        style: const TextStyle(fontSize: 12),
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            '${driver.totalRevenue.toInt()} ج.م',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          if (driver.unpaidCount > 0)
            Text(
              '${driver.unpaidRevenue.toInt()} غير محصّل',
              style: const TextStyle(fontSize: 11, color: Colors.red),
            ),
        ],
      ),
    );
  }
}

class _SummaryChip extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _SummaryChip({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: color,
            fontSize: 14,
          ),
        ),
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: Colors.grey),
        ),
      ],
    );
  }
}
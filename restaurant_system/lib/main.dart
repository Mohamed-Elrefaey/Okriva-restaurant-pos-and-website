import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:window_manager/window_manager.dart';

import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/providers/orders_provider.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/providers/menu_provider.dart';
import 'package:quickserve_shared/providers/customers_provider.dart';
import 'package:quickserve_shared/providers/settings_provider.dart';
import 'package:quickserve_shared/providers/time_settings_provider.dart';
import 'package:quickserve_shared/providers/global_extras_provider.dart';
import 'config/app_config.dart';
import 'screens/setup/restaurant_selection_screen.dart';
import 'screens/setup/pin_login_screen.dart';

import 'providers/pos_provider.dart';
import 'providers/branch_provider.dart';
import 'providers/connection_provider.dart';
import 'providers/session_provider.dart';
import 'providers/users_provider.dart';
import 'services/print_service.dart';
import 'services/restaurant_api_service.dart';
import 'services/socket_service.dart';
import 'services/connectivity_service.dart';
import 'services/local_auth_service.dart';
import 'services/branch_sync_service.dart';
import 'services/local_database.dart';
import 'services/sync_service.dart';
import 'services/background_sync_service.dart';
import 'services/initial_sync_service.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import 'screens/admin/dashboard_screen.dart';
import 'screens/admin/orders_screen.dart';
import 'screens/admin/products_screen.dart';
import 'screens/admin/categories_screen.dart';
import 'screens/admin/users_screen.dart';
import 'screens/admin/settings_screen.dart';
import 'screens/admin/reports_screen.dart';
import 'screens/admin/customers_screen.dart';
import 'screens/admin/areas_screen.dart';
import 'screens/admin/drivers_screen.dart';
import 'screens/admin/global_extras_screen.dart';
import 'screens/pos/all_orders_screen.dart';
import 'screens/pos/unpaid_orders_screen.dart';
import 'screens/pos/web_orders_panel.dart';
import 'screens/pos/printer_settings_dialog.dart';
import 'widgets/pos/cart_panel.dart';
import 'widgets/pos/menu_panel.dart';
import 'themes/admin_theme.dart';
import 'themes/pos_theme.dart';

// مثيل API مشترك بين الخدمات الخلفية والواجهة — يحمل التوكن الصحيح.
final RestaurantApiService _sharedApiService = RestaurantApiService();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  await windowManager.ensureInitialized();
  await windowManager.setMinimumSize(const Size(1024, 768));
  await windowManager.setTitle('QuickServe POS');

  await initializeDateFormatting('ar', null);

  await LocalDatabase.init();
  await LocalAuthService.tryAutoLogin();

  // ضبط خدمات المزامنة بالـ API المشترك (يحمل التوكن عند تسجيل الدخول)
  BranchSyncService.start();
  SyncService.configure(apiService: _sharedApiService);

  final prefs = await SharedPreferences.getInstance();
  final syncSlug =
      LocalAuthService.currentRestaurantSlug ??
      prefs.getString('last_restaurant_slug') ??
      '';

  BackgroundSyncService.configure(_sharedApiService, restaurantSlug: syncSlug.isNotEmpty ? syncSlug : null);
  BackgroundSyncService.startPeriodicSync();

  if (syncSlug.isNotEmpty) {
    SyncService.startPeriodicSync(restaurantSlug: syncSlug);
  }

  // Resolve first-launch vs returning-user routing before runApp so _buildHome
  // can be synchronous (no FutureBuilder required on the hot path).
  final setupDone      = prefs.getBool(StorageKeys.setupComplete) ?? false;
  final restaurantName = setupDone ? (prefs.getString(StorageKeys.restaurantName) ?? '') : '';
  final branchName     = setupDone ? (prefs.getString(StorageKeys.branchName) ?? '') : '';

  runApp(QuickServeApp(
    setupDone:      setupDone,
    restaurantName: restaurantName,
    branchName:     branchName,
  ));
}

class QuickServeApp extends StatefulWidget {
  final bool   setupDone;
  final String restaurantName;
  final String branchName;

  const QuickServeApp({
    super.key,
    required this.setupDone,
    required this.restaurantName,
    required this.branchName,
  });

  @override
  State<QuickServeApp> createState() => _QuickServeAppState();
}

class _QuickServeAppState extends State<QuickServeApp> {
  final _apiService = _sharedApiService;

  static bool _isAdminRole(AuthProvider auth) {
    final role = auth.currentUser?.role.toUpperCase() ?? '';
    return role == 'ADMIN' || role == 'MANAGER';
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
              ProductsProvider(_apiService, AuthProvider(_apiService)),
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
        ChangeNotifierProvider(create: (_) => PosProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => SessionProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => UsersProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => ConnectionProvider()),
        Provider<PrintService>(create: (_) => PrintService(_apiService)),
      ],
      child: Consumer4<AdminThemeProvider, PosThemeProvider, AuthProvider, BranchProvider>(
        builder: (context, adminTheme, posTheme, auth, branchProvider, _) {
          // Keep ApiService in sync with the currently selected branch (for admin switching)
          _apiService.setActiveBranchId(branchProvider.currentBranchId);
          return MaterialApp(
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
    // ── Already authenticated (token or local session restored on startup) ──
    if (auth.currentUser != null) {
      final role    = auth.currentUser!.role.toUpperCase();
      final isAdmin = role == 'ADMIN' || role == 'MANAGER';
      final branchId = auth.currentUser!.branchId ?? auth.currentUser!.restaurantId ?? '';
      BranchSyncService.configure(isMainBranch: isAdmin, branchId: branchId);
      return isAdmin ? const AdminLayout() : const PosLayout();
    }
    if (LocalAuthService.isLoggedIn) return const PosLayout();

    // ── First launch: run Phase 1 → 2 → 3 setup ──────────────────────────
    if (!widget.setupDone) return const RestaurantSelectionScreen();

    // ── Returning user: go straight to Phase 3 (PIN) ─────────────────────
    return PinLoginScreen(
      restaurantName:    widget.restaurantName,
      branchName:        widget.branchName,
      onLoginSuccess:    _onLoginSuccess,
      adminDestination:  const AdminLayout(),
      cashierDestination: const PosLayout(),
    );
  }

  void _onLoginSuccess() {
    // Seed restaurant + full catalog to local SQLite so offline auth and
    // BackgroundSyncService work on the next app launch without a server.
    final slug  = UrlHelper.getRestaurantSlug();
    final token = _apiService.token ?? '';
    if (slug.isNotEmpty && token.isNotEmpty) {
      unawaited(InitialSyncService.syncAllData(slug, token));
    }
  }
}

// ─── Admin layout ────────────────────────────────────────────────────────────

class AdminLayout extends StatefulWidget {
  const AdminLayout({super.key});

  @override
  State<AdminLayout> createState() => _AdminLayoutState();
}

class _AdminLayoutState extends State<AdminLayout> {
  int _selectedIndex = 0;
  Timer? _timeSettingsTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadDataInBackground());
  }

  @override
  void dispose() {
    _timeSettingsTimer?.cancel();
    super.dispose();
  }

  /// Fetches the latest time settings from the server and applies them locally.
  Future<void> _reloadTimeSettings() async {
    if (!mounted) return;
    try {
      final api = context.read<RestaurantApiService>();
      final timeData = await api.getTimeSettings();
      if (timeData != null && mounted) {
        await context.read<TimeSettingsProvider>().applyFromJson(timeData);
        await TimeHelper.reload();
      }
    } catch (_) {}
  }

  void _loadDataInBackground() {
    // Fire-and-forget — never block the UI, never show an error screen.
    Future.microtask(() async {
      if (!mounted) return;

      // ── Load branches first so BranchTabWrapper can show tabs ──────────────
      try {
        final auth           = context.read<AuthProvider>();
        final branchProvider = context.read<BranchProvider>();
        final api            = context.read<RestaurantApiService>();

        if (branchProvider.branches.isEmpty) {
          final prefs           = await SharedPreferences.getInstance();
          final restaurantSlug  = prefs.getString('last_restaurant_slug') ?? '';
          // branchId may be null in older sessions where the login response only
          // had restaurantId (which stored the branch.id for backward compat).
          final branchId = auth.currentUser?.branchId
              ?? auth.currentUser?.restaurantId
              ?? '';

          if (restaurantSlug.isNotEmpty) {
            // Seed BranchProvider so loadBranches() knows which restaurant to query.
            if (branchProvider.restaurantId == null && branchId.isNotEmpty) {
              branchProvider.setFromLogin(
                branchId: branchId,
                branchSlug: restaurantSlug,
                restaurantId: branchId,
              );
            }
            await branchProvider.loadBranches(api);

            // Select the correct branch immediately so the upcoming loadOrders()
            // call carries the right X-Branch-ID header.
            if (branchProvider.branches.isNotEmpty) {
              final target = branchProvider.branches.firstWhere(
                (b) => b.isMain,
                orElse: () => branchProvider.branches.first,
              );
              if (branchProvider.currentBranchId != target.id) {
                branchProvider.selectBranch(target);
                api.setActiveBranchId(target.id);
              }
            }
          }
        }
      } catch (e) {
        debugPrint('Branch load failed (non-critical): $e');
      }

      if (!mounted) return;
      try {
        final auth = context.read<AuthProvider>();
        final rid  = auth.currentUser?.restaurantId ?? '';
        await context.read<ProductsProvider>().loadData(
          restaurantId: rid.isNotEmpty ? rid : null,
        );
      } catch (e) {
        debugPrint('Admin products load failed (non-critical): $e');
      }
      if (!mounted) return;
      try {
        final auth = context.read<AuthProvider>();
        final rid  = auth.currentUser?.restaurantId ?? '';
        // Local-only: avoid writing server orders (with server UUIDs) to local DB
        // alongside local orders (with local UUIDs), which causes admin panel to
        // show each order twice.  The admin orders screen reloads with the correct
        // branchId via BranchProvider, so this startup call only needs to prime
        // the UI while the screen initialises.
        if (rid.isNotEmpty) {
          await context.read<OrdersProvider>().loadLocalOrders(rid);
        }
      } catch (e) {
        debugPrint('Admin orders load failed (non-critical): $e');
      }

      // Load logo + restaurant info into SettingsProvider
      if (!mounted) return;
      try {
        final api = context.read<RestaurantApiService>();
        final info = await api.getRestaurantSettings();
        if (!mounted) return;
        final sp = context.read<SettingsProvider>();
        if (info.logoUrl != null) {
          sp.updateSettings(logoUrl: info.logoUrl);
        } else {
          sp.clearLogo();
        }
        if (info.nameAr != null) {
          sp.updateSettings(nameAr: info.nameAr, nameEn: info.nameEn, phoneNumbers: info.phoneNumbers);
        }
      } catch (e) {
        debugPrint('Settings load failed (non-critical): $e');
      }

      // Load time/date settings
      if (!mounted) return;
      try {
        final api = context.read<RestaurantApiService>();
        final timeData = await api.getTimeSettings();
        if (!mounted) return;
        if (timeData != null) {
          await context.read<TimeSettingsProvider>().applyFromJson(timeData);
          await TimeHelper.reload();
        }
      } catch (e) {
        debugPrint('Time settings load failed (non-critical): $e');
      }

      // Periodic fallback — refresh time settings every 5 minutes so that
      // changes made by an admin on a separate machine are picked up.
      if (!mounted) return;
      _timeSettingsTimer = Timer.periodic(
        const Duration(minutes: 5),
        (_) => _reloadTimeSettings(),
      );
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
                  errorBuilder: (_, __, ___) => const SizedBox.shrink());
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
              SyncService.stop();
              BackgroundSyncService.stop();
              await LocalAuthService.logout();
              await authProvider.logout();
              final prefs = await SharedPreferences.getInstance();
              final restaurantName = prefs.getString(StorageKeys.restaurantName) ?? '';
              final branchName     = prefs.getString(StorageKeys.branchName)     ?? '';
              navigator.pushAndRemoveUntil(
                MaterialPageRoute(
                  builder: (_) => PinLoginScreen(
                    restaurantName:    restaurantName,
                    branchName:        branchName,
                    adminDestination:  const AdminLayout(),
                    cashierDestination: const PosLayout(),
                  ),
                ),
                (_) => false,
              );
            },
          ),
        ],
      ),
      body: Row(
        children: [
          LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: IntrinsicHeight(
                  child: NavigationRail(
                    selectedIndex: _selectedIndex,
                    onDestinationSelected: (i) => setState(() => _selectedIndex = i),
                    labelType: NavigationRailLabelType.all,
                    backgroundColor: colorScheme.surfaceVariant,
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
              ),
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(child: _screens[_selectedIndex]),
        ],
      ),
    );
  }
}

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initPos());
  }

  @override
  void dispose() {
    _timeSettingsTimer?.cancel();
    _connectivityTimer?.cancel();
    super.dispose();
  }

  Future<void> _initPos() async {
    if (!mounted) return;
    final pos = context.read<PosProvider>();
    final products = context.read<ProductsProvider>();
    final orders = context.read<OrdersProvider>();
    final auth = context.read<AuthProvider>();
    final rid = auth.currentUser?.restaurantId ?? LocalAuthService.currentRestaurantId ?? '';
    await pos.init(products, orders, restaurantId: rid.isNotEmpty ? rid : null);
    await pos.loadWebOrdersStatus();
    _startConnectivityWatcher();
    if (rid.isNotEmpty) pos.connectSocket(rid);
    _checkPrinterStatus();
    _schedulePrinterCheck();
    _loadLogoIntoSettings();

    // Reload time settings when admin saves them on another machine.
    SocketService.on('settings:time_updated', (_) => _reloadTimeSettings());

    // Periodic fallback — refresh time settings every 5 minutes.
    _timeSettingsTimer = Timer.periodic(
      const Duration(minutes: 5),
      (_) => _reloadTimeSettings(),
    );
  }

  /// Fetches the latest time settings from the server and applies them locally.
  Future<void> _reloadTimeSettings() async {
    if (!mounted) return;
    try {
      final api = context.read<RestaurantApiService>();
      final timeData = await api.getTimeSettings();
      if (timeData != null && mounted) {
        await context.read<TimeSettingsProvider>().applyFromJson(timeData);
        await TimeHelper.reload();
      }
    } catch (_) {}
  }

  Future<void> _loadLogoIntoSettings() async {
    if (!mounted) return;
    try {
      final api = context.read<RestaurantApiService>();
      final settings = await api.getRestaurantSettings();
      if (!mounted) return;
      final sp = context.read<SettingsProvider>();
      if (settings.logoUrl != null) {
        sp.updateSettings(logoUrl: settings.logoUrl);
      } else {
        sp.clearLogo();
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
    context.read<PosProvider>().updateServerReachable(online);
  }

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
          body: Row(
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
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: Colors.orange.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text('كاشير',
                    style:
                        TextStyle(fontSize: 10, color: Colors.orange)),
              ),
            ],
          ),

          // ── Center: logo or restaurant name ────────────────
          Expanded(
            child: Center(
              child: _buildPosLogoOrName(settings),
            ),
          ),

          // ── Right: actions ──────────────────────────────────
          // Connection status
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                conn.isConnected ? Icons.wifi : Icons.wifi_off,
                size: 16,
                color: conn.isConnected ? Colors.green : Colors.red,
              ),
              const SizedBox(width: 4),
              Text(
                conn.isConnected ? 'متصل' : 'غير متصل',
                style: TextStyle(
                  fontSize: 11,
                  color: conn.isConnected ? Colors.green : Colors.red,
                ),
              ),
            ],
          ),
          const SizedBox(width: 8),

          // Web orders toggle
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                !pos.isServerReachable
                    ? 'السيرفر غير متصل'
                    : (pos.isAcceptingWebOrders ? 'مفعلة' : 'متوقفة'),
                style: TextStyle(
                  fontSize: 11,
                  color: !pos.isServerReachable
                      ? Colors.grey
                      : (pos.isAcceptingWebOrders ? Colors.green : Colors.red),
                ),
              ),
              Switch(
                value: pos.isServerReachable && pos.isAcceptingWebOrders,
                onChanged: (pos.isToggling || !pos.isServerReachable)
                    ? null
                    : (v) => pos.toggleWebOrders(v),
                activeColor: Colors.green,
                inactiveThumbColor: Colors.red,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ],
          ),
          const SizedBox(width: 4),

          // All orders
          Stack(
            clipBehavior: Clip.none,
            children: [
              IconButton(
                icon: const Icon(Icons.receipt_long),
                tooltip: 'كل الطلبات',
                onPressed: () =>
                    _openDialog(const AllOrdersScreen()),
              ),
              if (pos.webOrdersBadge > 0)
                Positioned(
                  right: 4,
                  top: 4,
                  child: _Badge(pos.webOrdersBadge),
                ),
            ],
          ),

          // Unpaid orders
          Stack(
            clipBehavior: Clip.none,
            children: [
              IconButton(
                icon: const Icon(Icons.payments_outlined),
                tooltip: 'غير مدفوع',
                onPressed: () =>
                    _openDialog(const UnpaidOrdersScreen()),
              ),
              if (pos.unpaidOrdersBadge > 0)
                Positioned(
                  right: 4,
                  top: 4,
                  child: _Badge(pos.unpaidOrdersBadge),
                ),
            ],
          ),

          // Printer health indicator
          if (_printerChecked)
            Padding(
              padding: const EdgeInsets.only(left: 2),
              child: Tooltip(
                message: _printerOk ? 'الطابعة جاهزة' : 'الطابعة غير متصلة',
                child: Icon(
                  _printerOk ? Icons.print : Icons.print_disabled,
                  size: 16,
                  color: _printerOk ? Colors.green : Colors.red,
                ),
              ),
            )
          else
            const SizedBox(
              width: 16, height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          const SizedBox(width: 4),

          // Printer settings
          IconButton(
            icon: const Icon(Icons.print_outlined),
            tooltip: 'إعدادات الطابعة',
            onPressed: () => showDialog(
              context: context,
              builder: (_) => const PrinterSettingsDialog(),
            ),
          ),

          // Theme toggle
          IconButton(
            icon: Icon(
                theme.isDarkMode ? Icons.light_mode : Icons.dark_mode),
            tooltip: 'تبديل الثيم',
            onPressed: () => theme.toggleTheme(),
          ),

          // Logout
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'تسجيل الخروج',
            onPressed: () async {
              final navigator = Navigator.of(context);
              final authProvider = context.read<AuthProvider>();
              SyncService.stop();
              BackgroundSyncService.stop();
              await LocalAuthService.logout();
              await authProvider.logout();
              final prefs = await SharedPreferences.getInstance();
              final restaurantName = prefs.getString(StorageKeys.restaurantName) ?? '';
              final branchName     = prefs.getString(StorageKeys.branchName)     ?? '';
              navigator.pushAndRemoveUntil(
                MaterialPageRoute(
                  builder: (_) => PinLoginScreen(
                    restaurantName:    restaurantName,
                    branchName:        branchName,
                    adminDestination:  const AdminLayout(),
                    cashierDestination: const PosLayout(),
                  ),
                ),
                (_) => false,
              );
            },
          ),
          const SizedBox(width: 8),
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
        errorBuilder: (_, __, ___) => Text(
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
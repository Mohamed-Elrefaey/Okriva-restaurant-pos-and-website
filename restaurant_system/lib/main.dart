import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:window_manager/window_manager.dart';

import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/providers/orders_provider.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/providers/menu_provider.dart';
import 'package:quickserve_shared/providers/customers_provider.dart';
import 'package:quickserve_shared/providers/settings_provider.dart';
import 'package:quickserve_shared/providers/time_settings_provider.dart';
import 'package:quickserve_shared/providers/global_extras_provider.dart';
import 'screens/setup/local_login_screen.dart';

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
import 'services/drivers_shift_service.dart';
import 'services/shift_service.dart';
import 'services/local_database.dart';
// catalog_service intentionally not imported — server catalog pull is disabled
import 'services/sync/sync_scheduler.dart';
import 'services/sync_service.dart';
import 'services/background_sync_service.dart';
import 'services/catalog/catalog_server_sync.dart';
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
import 'screens/admin/settings_screen.dart';
import 'screens/admin/reports_screen.dart';
import 'screens/admin/customers_screen.dart';
import 'screens/admin/areas_screen.dart';
import 'screens/admin/drivers_screen.dart';
import 'screens/admin/global_extras_screen.dart';
import 'screens/admin/expenses_screen.dart';
import 'screens/pos/all_orders_screen.dart';
import 'screens/pos/unpaid_orders_screen.dart';
import 'screens/pos/web_orders_panel.dart';
import 'screens/pos/printer_settings_dialog.dart';
import 'widgets/pos/cart_panel.dart';
import 'widgets/pos/menu_panel.dart';
import 'widgets/pos/shift_button.dart';
import 'themes/admin_theme.dart';
import 'themes/pos_theme.dart';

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

  // Create default users if DB is empty (first launch)
  final createdDefaults = await LocalDatabase.ensureDefaultUsers();

  await LocalAuthService.tryAutoLogin();

  // Restore the saved JWT so sync + API calls work immediately without
  // requiring the user to go through server bootstrap again.
  final savedToken = await LocalAuthService.getDeviceToken();
  if (savedToken != null && savedToken.isNotEmpty) {
    _sharedApiService.setToken(savedToken);
    debugPrint('main: JWT token restored from storage');
  }

  // Web-orders server sync (optional)
  BranchSyncService.start();
  SyncService.configure(apiService: _sharedApiService);

  // Buffer-sync: configure push so triggers work before the scheduler starts.
  SyncScheduler.configure(_sharedApiService);

  runApp(QuickServeApp(showDefaultPinWarning: createdDefaults));
}

class QuickServeApp extends StatefulWidget {
  final bool showDefaultPinWarning;
  const QuickServeApp({super.key, this.showDefaultPinWarning = false});

  @override
  State<QuickServeApp> createState() => _QuickServeAppState();
}

class _QuickServeAppState extends State<QuickServeApp> with WindowListener {
  final _apiService = _sharedApiService;

  static bool _isAdminRole(AuthProvider auth) {
    final role = auth.currentUser?.role.toUpperCase() ?? '';
    return role == 'ADMIN' || role == 'MANAGER';
  }

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    windowManager.setPreventClose(true);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  /// Called when user clicks X or presses Alt+F4.
  /// Ends the active shift before allowing the window to close.
  @override
  void onWindowClose() async {
    try {
      // Find active shift for any branch
      final db = await LocalDatabase.database;
      final activeShifts = await db.query('cashier_shifts',
          where: 'ended_at IS NULL', limit: 1);
      if (activeShifts.isNotEmpty) {
        final shiftId = activeShifts.first['id'] as String;
        debugPrint('App closing — ending active shift $shiftId');
        await ShiftService.endShift(id: shiftId, reason: 'app_close');
        debugPrint('Shift ended on app close');
      }
    } catch (e) {
      debugPrint('Error ending shift on close: $e');
    }
    // Stop sync services
    try { SyncService.stop(); } catch (_) {}
    try { BackgroundSyncService.stop(); } catch (_) {}
    try { SyncScheduler.stop(); } catch (_) {}
    // Actually close the window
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
    // ── Session restored on startup (AuthProvider or LocalAuthService) ─────
    final user = auth.currentUser ?? LocalAuthService.currentUser;
    if (user != null) {
      final role    = user.role.toUpperCase();
      final isAdmin = role == 'ADMIN' || role == 'MANAGER';
      final branchId = user.branchId ?? user.restaurantId ?? '';
      BranchSyncService.configure(isMainBranch: isAdmin, branchId: branchId);
      return isAdmin ? const AdminLayout() : const PosLayout();
    }

    // ── No session → show login screen ───────────────────────────────────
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
  Timer? _branchStatusTimer;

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
    // Poll per-branch online status every 30s to drive the tab status dots.
    _refreshBranchStatuses();
    _branchStatusTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _refreshBranchStatuses(),
    );
  }

  @override
  void dispose() {
    _branchStatusTimer?.cancel();
    super.dispose();
  }

  Future<void> _refreshBranchStatuses() async {
    if (!mounted) return;
    try {
      final api = context.read<RestaurantApiService>();
      final statuses = await api.getBranchSyncStatus();
      if (statuses.isNotEmpty && mounted) {
        context.read<BranchProvider>().updateOnlineStatuses(statuses);
      }
    } catch (_) {}
  }

  void _loadDataInBackground() {
    // Fire-and-forget — never block the UI, never show an error screen.
    Future.microtask(() async {
      if (!mounted) return;

      // ── Load branches from local SQLite ────────────────────────────────────
      try {
        final auth           = context.read<AuthProvider>();
        final branchProvider = context.read<BranchProvider>();

        if (branchProvider.branches.isEmpty) {
          final branchId = auth.currentUser?.branchId
              ?? auth.currentUser?.restaurantId
              ?? '';

          // Seed BranchProvider from local SQLite branch table
          final localBranches = await LocalDatabase.getLocalBranches();
          if (localBranches.isNotEmpty) {
            branchProvider.setFromLocalBranches(localBranches);
          }

          // Override with server-validated branch ID so API calls use
          // the UUID the server recognises (local DB may have a different UUID).
          final serverBranchId = await LocalAuthService.getDeviceBranchId();
          if (serverBranchId.isNotEmpty) {
            branchProvider.setFromLogin(
              branchId: serverBranchId,
              branchSlug: branchProvider.currentBranch?.slug ?? 'main',
              restaurantId: auth.currentUser?.restaurantId ?? serverBranchId,
            );
            debugPrint('AdminLayout: branch set to server UUID $serverBranchId');
          } else if (localBranches.isNotEmpty) {
            final main = localBranches.firstWhere(
              (b) => (b['is_main'] as int? ?? 0) == 1,
              orElse: () => localBranches.first,
            );
            branchProvider.selectBranchById(main['id'] as String? ?? '');
          } else if (branchId.isNotEmpty) {
            branchProvider.setFromLogin(
              branchId: branchId,
              branchSlug: 'local',
              restaurantId: auth.currentUser?.restaurantId ?? branchId,
            );
          }
        }
      } catch (e) {
        debugPrint('Branch load failed (non-critical): $e');
      }

      // Run the unified branch-ID migration now that BranchProvider is seeded.
      // This ensures admin screens (orders, shifts) see consistent data even
      // when the branchId stored in some tables differs from the resolved one.
      try {
        final resolvedId = context.read<BranchProvider>().currentBranchId ?? '';
        if (resolvedId.isNotEmpty) {
          await LocalDatabase.migrateCatalogToBranchId(resolvedId);
          await LocalDatabase.fixBranchIdMismatch(resolvedId);
        }
      } catch (e) {
        debugPrint('Branch-ID migration (admin): $e');
      }

      if (!mounted) return;
      try {
        // Use the branch-scoped path (branchId) rather than the global restaurantId path.
        // After migrateCatalogToBranchId, all catalog rows live under BranchProvider.currentBranchId
        // (the server UUID). auth.currentUser.restaurantId may be a stale local UUID,
        // causing the global path to find 0 products.
        final branchId = context.read<BranchProvider>().currentBranchId ?? '';
        if (branchId.isNotEmpty) {
          await context.read<ProductsProvider>().loadData(branchId: branchId);
        } else {
          final auth = context.read<AuthProvider>();
          final rid  = auth.currentUser?.restaurantId ?? '';
          await context.read<ProductsProvider>().loadData(
            restaurantId: rid.isNotEmpty ? rid : null,
          );
        }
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

      // Start the 30s buffer-sync loop. As admin, this also pulls buffered
      // data from all branches and clears it from the server.
      if (!mounted) return;
      try {
        final auth     = context.read<AuthProvider>();
        final branchId = auth.currentUser?.branchId
            ?? auth.currentUser?.restaurantId ?? '';
        SyncScheduler.configure(
          context.read<RestaurantApiService>(),
          branchId: branchId,
        );
        SyncScheduler.start();
      } catch (e) {
        debugPrint('SyncScheduler start failed (non-critical): $e');
      }

      // Push catalog (categories, products, areas, drivers) to server so the
      // customer web checkout always has up-to-date areas and branches data.
      // Fire-and-forget — never blocks startup or shows an error.
      CatalogServerSync.pushCatalogToServer().catchError((_) {});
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
          // ── Last-sync indicator + manual sync ───────────────
          _SyncStatusButton(
            onSynced: () => setState(() {}),
          ),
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
              SocketService.disconnect();
              SyncScheduler.stop();
              await LocalAuthService.logout();
              await authProvider.logout();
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

// ─── Sync status button ───────────────────────────────────────────────────────

class _SyncStatusButton extends StatefulWidget {
  final VoidCallback onSynced;
  const _SyncStatusButton({required this.onSynced});

  @override
  State<_SyncStatusButton> createState() => _SyncStatusButtonState();
}

class _SyncStatusButtonState extends State<_SyncStatusButton> {
  DateTime? _lastSync;
  bool _isSyncing = false;

  @override
  void initState() {
    super.initState();
    _loadLastSync();
  }

  Future<void> _loadLastSync() async {
    final dt = await LocalDatabase.getLastSync('products');
    if (mounted) setState(() => _lastSync = dt);
  }

  Future<void> _triggerSync() async {
    if (_isSyncing) return;
    setState(() => _isSyncing = true);
    try {
      await BackgroundSyncService.trySync();
      await _loadLastSync();
      widget.onSynced();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تمت المزامنة'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('فشلت المزامنة: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSyncing = false);
    }
  }

  String _fmtSync(DateTime dt) {
    final d = '${dt.day.toString().padLeft(2,'0')}/${dt.month.toString().padLeft(2,'0')}';
    final t = '${dt.hour.toString().padLeft(2,'0')}:${dt.minute.toString().padLeft(2,'0')}';
    return '$d $t';
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: _lastSync != null
          ? 'آخر مزامنة: ${_fmtSync(_lastSync!)}\nاضغط للمزامنة الآن'
          : 'لم تتم المزامنة بعد — اضغط للمزامنة',
      child: InkWell(
        onTap: _triggerSync,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _isSyncing
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      Icons.sync,
                      size: 16,
                      color: _lastSync != null
                          ? Colors.green.shade400
                          : Colors.orange,
                    ),
              const SizedBox(width: 4),
              Text(
                _lastSync != null
                    ? _fmtSync(_lastSync!)
                    : 'غير محدّث',
                style: TextStyle(
                  fontSize: 10,
                  color: _lastSync != null
                      ? Colors.grey.shade400
                      : Colors.orange,
                ),
              ),
            ],
          ),
        ),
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
    WidgetsBinding.instance.addPostFrameCallback((_) => _initPos());
  }

  @override
  void dispose() {
    _timeSettingsTimer?.cancel();
    _connectivityTimer?.cancel();
    if (_posListener != null) {
      try { context.read<PosProvider>().removeListener(_posListener!); } catch (_) {}
    }
    super.dispose();
  }

  Future<void> _initPos() async {
    if (!mounted) return;
    final pos = context.read<PosProvider>();
    final products = context.read<ProductsProvider>();
    final orders = context.read<OrdersProvider>();
    final auth = context.read<AuthProvider>();
    final rid = auth.currentUser?.restaurantId ?? LocalAuthService.currentRestaurantId ?? '';

    // Determine the correct branchId — must match the key admin screens used
    // when saving categories/products (LocalDataService uses BranchProvider.currentBranchId).
    // Seed BranchProvider from local SQLite first; then fall back to JWT branchId.
    String branchId = auth.currentUser?.branchId ?? '';
    try {
      final bp = context.read<BranchProvider>();
      if (bp.branches.isEmpty) {
        final localBranches = await LocalDatabase.getLocalBranches();
        if (localBranches.isNotEmpty) {
          bp.setFromLocalBranches(localBranches);
        } else if (branchId.isNotEmpty) {
          bp.setFromLogin(
            branchId: branchId,
            branchSlug: 'local',
            restaurantId: rid.isNotEmpty ? rid : branchId,
          );
        }
      }
      // Use BranchProvider's resolved ID — it matches what admin screens used
      final bpId = bp.currentBranchId;
      if (bpId != null && bpId.isNotEmpty) branchId = bpId;
    } catch (_) {}

    // Migrate catalog rows if they were saved under a different branchId.
    // This fixes the case where admin used UUID-A (local branch table) but
    // the cashier resolves to UUID-B (server-assigned user.branch_id).
    // Safe no-op when both IDs already match.
    if (branchId.isNotEmpty) {
      await LocalDatabase.migrateCatalogToBranchId(branchId);
      await LocalDatabase.fixBranchIdMismatch(branchId);
    }

    // Pass branchId so ProductsProvider uses the correct SQLite key.
    // Categories/products are stored under branchId by admin screens.
    await pos.init(products, orders,
        restaurantId: rid.isNotEmpty ? rid : null,
        branchId: branchId.isNotEmpty ? branchId : null);
    await pos.loadWebOrdersStatus();
    await pos.checkActiveShift(branchId);
    _startConnectivityWatcher();
    // Socket needs the server-side branch ID (from JWT), not the local SQLite ID.
    // Priority: 1) device_branch_id from server (saved by refreshDeviceTokenIfOnline)
    //           2) local branchId fallback
    String socketBranchId = await LocalAuthService.getDeviceBranchId();
    if (socketBranchId.isEmpty) {
      socketBranchId = auth.currentUser?.branchId ?? branchId;
    }
    if (socketBranchId.isNotEmpty) pos.connectSocket(socketBranchId);
    _checkPrinterStatus();
    _schedulePrinterCheck();
    _loadLogoIntoSettings();
    _loadUnpaidDeliveryCount();
    _setupDeliveryBadgeListener();

    // Reload time settings when admin broadcasts a change (web orders server only)
    SocketService.on('settings:time_updated', (_) => _reloadTimeSettings());

    // NOTE: catalog sync from server is intentionally disabled.
    // Local SQLite is the source of truth — pulling from server would restore
    // deleted categories/products and overwrite local edits.

    // Start the 30s buffer-sync loop (pushes orders/shifts to server buffer).
    SyncScheduler.configure(
      context.read<RestaurantApiService>(),
      branchId: branchId,
    );
    SyncScheduler.start();

    // Start the 5-min background catalog sync (pushes local catalog to server
    // so the Customer Web always has up-to-date menu data).
    final api = context.read<RestaurantApiService>();
    BackgroundSyncService.configure(api);
    BackgroundSyncService.startPeriodicSync();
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
    context.read<PosProvider>().updateServerReachable(online);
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
                    separatorBuilder: (_, __) => const Divider(height: 1),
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
                  separatorBuilder: (_, __) => const Divider(height: 1),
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
              if (!pos.hasActiveShift)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
                  color: Colors.orange.shade100,
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.warning_amber, color: Colors.orange),
                      SizedBox(width: 8),
                      Text(
                        'لا يوجد شيفت نشط — ابدأ الشيفت لإنشاء طلبات',
                        style: TextStyle(color: Colors.orange, fontWeight: FontWeight.bold),
                        textAlign: TextAlign.center,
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
          const ShiftButton(),
          const SizedBox(width: 4),

          // Web orders toggle — compact, next to shift button
          Tooltip(
            message: !pos.hasActiveShift
                ? 'ابدأ الشيفت أولاً لتفعيل استقبال الويب'
                : !pos.isServerReachable
                    ? 'السيرفر غير متصل'
                    : (pos.isAcceptingWebOrders
                        ? 'طلبات الويب: مفعلة'
                        : 'طلبات الويب: متوقفة'),
            child: Transform.scale(
              scale: 0.75,
              child: Switch(
                value: pos.isServerReachable && pos.isAcceptingWebOrders && pos.hasActiveShift,
                onChanged: (pos.isToggling || !pos.isServerReachable || !pos.hasActiveShift)
                    ? null
                    : (v) => pos.toggleWebOrders(v),
                activeColor: Colors.green,
                inactiveThumbColor: Colors.red,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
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
                tooltip: 'السائقين',
                onPressed: () => _showDriversDialog(),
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
              SocketService.disconnect();
              SyncService.stop();
              BackgroundSyncService.stop();
              SyncScheduler.stop();
              await LocalAuthService.logout();
              await authProvider.logout();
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
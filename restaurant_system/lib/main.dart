import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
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

import 'providers/pos_provider.dart';
import 'providers/shift_provider.dart';
import 'providers/branch_provider.dart';
import 'providers/connection_provider.dart';
import 'providers/session_provider.dart';
import 'providers/users_provider.dart';

import 'services/print_service.dart';
import 'services/receipt_fonts.dart';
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
import 'screens/admin/web_visibility_screen.dart';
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
import 'package:quickserve_shared/models/user_role.dart';
import 'package:quickserve_shared/utils/log.dart';

/// Handle force-logout event: clear session, show dialog, redirect to login.
Future<void> handleForceLogout(Map<String, dynamic> data) async {
  final message = data['message'] as String? ?? 'تم تعطيل حسابك من قبل المدير';
  Log.d('Main', 'handleForceLogout: $message');

  await LocalAuthService.logout();
  await AuthProvider(null).logout();

  // Shared with PrintService's own SnackBar notifications — one navigator
  // key total, registered once on MaterialApp below, so the dependency
  // flows main.dart → print_service.dart only (never the other way).
  final ctx = PrintService.navigatorKey.currentContext;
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
                builder: (_) => const LocalLoginScreen(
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

// Kept outside the widgets so the recovery screen can identify the exact
// startup step that failed on a customer machine.
String _startupStep = 'بدء التشغيل';

/// Windows SharedPreferences is a JSON file. A previous interrupted write can
/// leave invalid bytes in it; then *every* SharedPreferences read throws a
/// FormatException before the login screen is built. Preferences contain only
/// convenience state (session, theme, cached token), never POS data. Keep the
/// damaged file as a backup and start an empty preference store instead.
Future<void> _repairCorruptPreferences() async {
  try {
    // Validate the file directly *before* SharedPreferences reads it. The
    // legacy API memoizes a failed first read, so repairing afterward would
    // still leave the current process with the same failed Future.
    final directory = await getApplicationSupportDirectory();
    final preferences = File(
      '${directory.path}${Platform.pathSeparator}shared_preferences.json',
    );
    if (!await preferences.exists()) return;

    final raw = await preferences.readAsString();
    if (raw.trim().isEmpty) return;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Preferences root is not a JSON object');
    }
  } on FormatException catch (error) {
    Log.e('Main', 'main: corrupt SharedPreferences detected: $error');
    try {
      final directory = await getApplicationSupportDirectory();
      final preferences = File(
        '${directory.path}${Platform.pathSeparator}shared_preferences.json',
      );
      if (await preferences.exists()) {
        final backup =
            '${preferences.path}.corrupt-'
            '${DateTime.now().millisecondsSinceEpoch}';
        await preferences.rename(backup);
        Log.d('Main', 'main: moved corrupt preferences to $backup');
      }
    } catch (recoveryError) {
      // Never block the login screen for non-critical preference state.
      Log.d(
        'Main',
        'main: preference recovery could not complete: $recoveryError',
      );
    }
  } catch (error) {
    Log.e('Main', 'main: preference preflight skipped: $error');
  }
}

/// Reads time/date settings from the local SQLite preferences table.
Future<Map<String, dynamic>?> _loadLocalTimeSettingsFromSqlite() async {
  try {
    final mode = await OfflineDatabaseService.getPreference('time_mode');
    final offsetStr = await OfflineDatabaseService.getPreference(
      'time_offset_minutes',
    );
    final tz = await OfflineDatabaseService.getPreference('timezone');
    final fmt = await OfflineDatabaseService.getPreference('time_format');
    final dateFmt = await OfflineDatabaseService.getPreference('date_format');
    final baseTime = await OfflineDatabaseService.getPreference(
      'manual_base_time',
    );
    final baseSetAt = await OfflineDatabaseService.getPreference(
      'manual_base_set_at',
    );
    if (mode == null) return null;
    return {
      'timeMode': mode,
      'timeOffsetMinutes': int.tryParse(offsetStr ?? '0') ?? 0,
      'timezone': tz ?? 'Africa/Cairo',
      'timeFormat': fmt ?? '24h',
      'dateFormat': dateFmt ?? 'dd/MM/yyyy',
      if (baseTime != null && baseTime.isNotEmpty) 'manualBaseTime': baseTime,
      if (baseSetAt != null && baseSetAt.isNotEmpty)
        'manualBaseSetAt': baseSetAt,
    };
  } catch (_) {
    return null;
  }
}

/// Starts a real Flutter frame before any database, locale, or network work.
///
/// Previously the first [runApp] happened only after the local database and
/// several other async startup tasks.  On a customer machine, one stuck task
/// left the native Windows window open with no Flutter frame at all — the
/// plain white screen shown in the report.  Keeping bootstrap visible also
/// gives the operator a useful error instead of an opaque blank window.
void main() {
  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      FlutterError.onError = (details) {
        FlutterError.presentError(details);
        unawaited(
          _appendCrashLog('FlutterError', details.exception, details.stack),
        );
      };
      PlatformDispatcher.instance.onError = (error, stackTrace) {
        unawaited(_appendCrashLog('PlatformDispatcher', error, stackTrace));
        return true;
      };
      runApp(const _StartupApp());
      unawaited(_initializeAndRunApp());
    },
    (error, stackTrace) {
      unawaited(_appendCrashLog('UncaughtZone', error, stackTrace));
    },
  );
}

Future<void> _appendCrashLog(
  String source,
  Object error,
  StackTrace? stackTrace,
) async {
  try {
    final documents = await getApplicationDocumentsDirectory();
    final file = File('${documents.path}/RestoPOS_crash_log.txt');
    if (await file.exists() && await file.length() > 2 * 1024 * 1024) {
      final previous = File(
        '${documents.path}/RestoPOS_crash_log.previous.txt',
      );
      if (await previous.exists()) await previous.delete();
      await file.rename(previous.path);
    }
    await file.writeAsString(
      '[${DateTime.now().toIso8601String()}] [$source] $error\n'
      '${stackTrace ?? ''}\n\n',
      mode: FileMode.append,
      flush: true,
    );
  } catch (_) {
    // Diagnostics must never become another crash source.
  }
}

Future<void> _initializeLocalDatabase() async {
  try {
    await LocalDatabase.init();
  } catch (error, stackTrace) {
    if (OfflineDatabaseService.isDatabaseLockedError(error)) {
      await _appendCrashLog('SQLiteLockAtStartup', error, stackTrace);
      for (var attempt = 1; attempt <= 5; attempt++) {
        await Future<void>.delayed(Duration(milliseconds: 750 * attempt));
        try {
          await LocalDatabase.init();
          return;
        } catch (retryError) {
          if (!OfflineDatabaseService.isDatabaseLockedError(retryError)) {
            rethrow;
          }
          if (attempt == 5) rethrow;
        }
      }
      rethrow;
    }

    if (!OfflineDatabaseService.isDatabaseCorruptionError(error)) rethrow;
    await _appendCrashLog('SQLiteCorruptionAtStartup', error, stackTrace);
    await OfflineDatabaseService.recoverFromStartupFailure();
    await LocalDatabase.init();
  }
}

Future<void> _initializeAndRunApp() async {
  try {
    _startupStep = 'تهيئة قاعدة بيانات Windows';
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    _startupStep = 'تهيئة نافذة البرنامج';
    await windowManager.ensureInitialized();
    await windowManager.setMinimumSize(const Size(1024, 768));
    await windowManager.setTitle('RestoPOS');
    // Open maximized (fills the whole screen) instead of a half-screen window.
    await windowManager.waitUntilReadyToShow(null, () async {
      await windowManager.maximize();
      await windowManager.show();
      await windowManager.focus();
    });

    _startupStep = 'إصلاح إعدادات الجلسة';
    await _repairCorruptPreferences();

    // Locale formatting is cosmetic. A malformed locale payload must never
    // prevent the POS from opening or block the login screen.
    _startupStep = 'تهيئة تنسيق اللغة العربية';
    try {
      await initializeDateFormatting('ar', null);
    } catch (e) {
      Log.d('Main', 'main: Arabic date formatting unavailable, continuing: $e');
    }

    // Initialise the local database. This MUST fully complete before anything
    // else — every login, shift, and printer query depends on it. It is NOT
    // wrapped in a timeout: abandoning DB init partway (e.g. on a slower
    // machine) leaves the database half-open, which silently breaks logins
    // ("wrong PIN" for everyone), the shift button, printer status, and
    // logout all at once. A DB that takes a few extra seconds is always
    // better than one abandoned mid-initialisation.
    _startupStep = 'فتح قاعدة البيانات المحلية';
    await _initializeLocalDatabase();

    // Load operator-configured server URL (saved in setup screen).
    // Must happen before any API/sync calls so UrlHelper.getBaseUrl() is correct.
    _startupStep = 'قراءة إعدادات الاتصال';
    final savedServerUrl = await OfflineDatabaseService.getPreference(
      'server_url',
    );
    if (savedServerUrl != null && savedServerUrl.isNotEmpty) {
      if (UrlHelper.isLocalUrl(savedServerUrl)) {
        // Migrate: drop stale localhost/LAN server so the app uses the hosted
        // backend (Railway) instead of trying to reach a local-network address.
        await OfflineDatabaseService.savePreference('server_url', '');
        Log.d(
          'Main',
          'main: dropped stale local server URL ($savedServerUrl) '
              '→ using ${UrlHelper.getBaseUrl()}',
        );
      } else {
        UrlHelper.setOverride(savedServerUrl);
        Log.d('Main', 'main: server URL = $savedServerUrl');
      }
    }

    // Pre-cache shift state so ShiftService.isShiftActiveSync() returns a
    // meaningful value before the POS screen is first rendered, eliminating
    // the async gap between the first frame and checkActiveShift().
    _startupStep = 'استعادة حالة الشيفت';
    await ShiftService.init();

    // Create default users if DB is empty (first launch / offline mode)
    _startupStep = 'التحقق من المستخدمين';
    final createdDefaults = await LocalDatabase.ensureDefaultUsers();

    // The installer explicitly launches the app with --fresh-login. This is
    // reliable even when the same installer is run again and its executable
    // timestamp has not changed. Only the saved session is cleared; the local
    // database (products, orders, shifts, users, and settings) is preserved.
    try {
      final launchedByInstaller = Platform.executableArguments.contains(
        '--fresh-login',
      );
      final exeMTime = File(
        Platform.resolvedExecutable,
      ).lastModifiedSync().toIso8601String();
      final lastSeenBuild = await OfflineDatabaseService.getPreference(
        'last_seen_build_mtime',
      );
      if (launchedByInstaller || lastSeenBuild != exeMTime) {
        await LocalAuthService.logout();
        await OfflineDatabaseService.savePreference(
          'last_seen_build_mtime',
          exeMTime,
        );
        Log.d(
          'Main',
          'main: installer/update detected — cleared saved session, showing login screen',
        );
      }
    } catch (e) {
      Log.e('Main', 'main: build-change session check failed (non-fatal): $e');
    }

    _startupStep = 'استعادة جلسة الدخول';
    await LocalAuthService.tryAutoLogin();

    // Check if CASHIER should auto-login (skip PIN screen entirely)
    final cashierAutoLogin =
        LocalAuthService.isLoggedIn &&
        UserRole.isCashier(LocalAuthService.currentUser?.role);

    // Restore the saved JWT so API calls work immediately. If the JWT payload
    // contains an `exp` claim and it's past, clear the token to force re-login.
    final savedToken = await LocalAuthService.getDeviceToken();
    if (savedToken != null && savedToken.isNotEmpty) {
      bool expired = true;
      try {
        final parts = savedToken.split('.');
        if (parts.length == 3) {
          final payload =
              jsonDecode(
                    utf8.decode(
                      base64Url.decode(base64Url.normalize(parts[1])),
                    ),
                  )
                  as Map<String, dynamic>;
          final exp = payload['exp'] as int?;
          if (exp != null) {
            expired = DateTime.now().millisecondsSinceEpoch > exp * 1000;
          }
        }
      } catch (e) {
        Log.w('Main', '_initializeAndRunApp failed', e);
      }
      if (expired) {
        Log.d('Main', 'main: stored JWT expired — clearing session');
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('device_branch_token');
        await LocalDatabase.clearCurrentSession();
      } else {
        _sharedApiService.setToken(savedToken);
        Log.d('Main', 'main: JWT token restored from storage');
      }
    }

    // Set active branch on the shared API service so X-Branch-ID header
    // is sent during startup sync calls (customers, areas, etc.).
    final autoBranchId = LocalAuthService.currentBranchId;
    if (autoBranchId != null && autoBranchId.isNotEmpty) {
      _sharedApiService.setActiveBranchId(autoBranchId);
      Log.d('Main', 'main: set activeBranchId=$autoBranchId for startup sync');
    }

    // Sync users, customers, areas + drivers to local cache for offline resilience
    unawaited(_syncUsersOnStartup());
    unawaited(_syncCustomersOnStartup());
    unawaited(_syncAreasOnStartup());
    unawaited(_syncDriversOnStartup());

    // Register force-logout handler once — survives socket disconnect/reconnect
    SocketService.onForceLogout(handleForceLogout);

    _startupStep = 'فتح شاشة تسجيل الدخول';
    runApp(
      QuickServeApp(
        showDefaultPinWarning: createdDefaults,
        cashierAutoLogin: cashierAutoLogin,
      ),
    );
  } catch (error, stackTrace) {
    Log.e('Main', 'RestoPOS startup failed: $error\n$stackTrace');
    runApp(
      _StartupErrorApp(
        error: error,
        step: _startupStep,
        onRetry: () => unawaited(_initializeAndRunApp()),
      ),
    );
  }
}

class _StartupApp extends StatelessWidget {
  const _StartupApp();

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: Color(0xFFF8FAFC),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 20),
              Text(
                'جارٍ تشغيل RestoPOS...',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              SizedBox(height: 8),
              Text('يتم تجهيز البيانات المحلية، برجاء الانتظار'),
            ],
          ),
        ),
      ),
    );
  }
}

class _StartupErrorApp extends StatelessWidget {
  const _StartupErrorApp({
    required this.error,
    required this.step,
    required this.onRetry,
  });

  final Object error;
  final String step;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline, color: Colors.red, size: 56),
                  const SizedBox(height: 16),
                  const Text(
                    'تعذر تشغيل البرنامج',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'حدثت مشكلة أثناء تجهيز البيانات المحلية. اضغط إعادة المحاولة. '
                    'إذا استمرت المشكلة، صوّر هذه الرسالة وأرسلها للدعم.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'المرحلة: $step',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  SelectableText('$error', textAlign: TextAlign.center),
                  const SizedBox(height: 24),
                  ElevatedButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh),
                    label: const Text('إعادة المحاولة'),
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

Future<void> _syncUsersOnStartup() async {
  Log.d('Main', 'main: _syncUsersOnStartup — starting...');
  try {
    // User hashes must never be downloaded before authentication. Keep the
    // local offline cache until a user completes a server-side login.
    if (_sharedApiService.token != null) {
      await LocalDatabase.syncUsersFromServer(_sharedApiService);
      final count = await LocalDatabase.getLocalUsersCount();
      Log.d(
        'Main',
        'main: _syncUsersOnStartup — JWT sync done, $count users in local cache',
      );
    } else {
      Log.d(
        'Main',
        'main: _syncUsersOnStartup — server unreachable, keeping local cache',
      );
    }
  } catch (e) {
    Log.e('Main', 'main: _syncUsersOnStartup — error: $e');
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
        serverCustomers.map((c) => c.toJson()).toList(),
        rid,
      );
      Log.d(
        'Main',
        'main: synced ${serverCustomers.length} customers from server',
      );
    }
  } catch (e) {
    Log.w('Main', 'main: customer sync skipped (offline?): $e');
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
        serverAreas.map((a) => a.toJson()).toList(),
        rid,
      );
      Log.d('Main', 'main: synced ${serverAreas.length} areas from server');
    }
  } catch (e) {
    Log.w('Main', 'main: area sync skipped (offline?): $e');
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
        serverDrivers.map((d) => d.toJson()).toList(),
        rid,
      );
      Log.d('Main', 'main: synced ${serverDrivers.length} drivers from server');
    }
  } catch (e) {
    Log.w('Main', 'main: driver sync skipped (offline?): $e');
  }
}

class QuickServeApp extends StatefulWidget {
  final bool showDefaultPinWarning;
  final bool cashierAutoLogin;
  const QuickServeApp({
    super.key,
    this.showDefaultPinWarning = false,
    this.cashierAutoLogin = false,
  });

  @override
  State<QuickServeApp> createState() => _QuickServeAppState();
}

class _QuickServeAppState extends State<QuickServeApp>
    with WindowListener, WidgetsBindingObserver {
  final _apiService = _sharedApiService;
  Timer? _memoryMonitorTimer;

  static bool _isAdminRole(AuthProvider auth) =>
      UserRole.isAdmin(auth.currentUser?.role);

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    windowManager.setPreventClose(true);
    WidgetsBinding.instance.addObserver(this);
    _memoryMonitorTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      final rssBytes = ProcessInfo.currentRss;
      if (rssBytes >= 750 * 1024 * 1024) {
        unawaited(
          _appendCrashLog(
            'HighMemory',
            'RestoPOS RSS = ${(rssBytes / (1024 * 1024)).toStringAsFixed(1)} MB',
            null,
          ),
        );
      }
    });
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    WidgetsBinding.instance.removeObserver(this);
    _memoryMonitorTimer?.cancel();
    super.dispose();
  }

  /// Called by the OS when the system is low on memory. Drops caches that
  /// are cheap to rebuild (fonts reload lazily from the bundled asset on the
  /// next print; images re-decode from their source on next display) so the
  /// app gives memory back under pressure instead of holding onto it.
  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    ReceiptFonts.clearCache();
    imageCache.clear();
    imageCache.clearLiveImages();
  }

  /// Called when user clicks X or presses Alt+F4.
  @override
  void onWindowClose() async {
    // Let the shift persist across app restarts — user ends shift manually.
    // Just close the window cleanly.
    await _appendCrashLog('Lifecycle', 'Clean window close requested', null);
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
          create: (_) => ProductsProvider(_apiService, AuthProvider()),
          update: (_, auth, prev) {
            final provider = prev ?? ProductsProvider(_apiService, auth);
            provider.updateAuthProvider(auth);
            return provider;
          },
        ),
        ChangeNotifierProvider(create: (_) => OrdersProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => CartProvider()),
        ChangeNotifierProvider(create: (_) => MenuProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => CustomersProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => SettingsProvider()),
        ChangeNotifierProvider(create: (_) => TimeSettingsProvider()),
        ChangeNotifierProxyProvider<AuthProvider, GlobalExtrasProvider>(
          create: (_) => GlobalExtrasProvider(_apiService, AuthProvider()),
          update: (_, auth, prev) {
            final provider = prev ?? GlobalExtrasProvider(_apiService, auth);
            provider.updateAuthProvider(auth);
            return provider;
          },
        ),
        ChangeNotifierProvider(create: (_) => DriversProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => PosProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => ShiftProvider()),
        ChangeNotifierProvider(create: (_) => SessionProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => UsersProvider(_apiService)),
        ChangeNotifierProvider(create: (_) => ConnectionProvider()),
        ChangeNotifierProvider(
          create: (_) => DeveloperAuthService()
            ..setApi(_apiService)
            ..checkExistingSession(),
        ),
        Provider<PrintService>(create: (_) => PrintService(_apiService)),
      ],
      child: Consumer3<AdminThemeProvider, PosThemeProvider, AuthProvider>(
        builder: (context, adminTheme, posTheme, auth, _) {
          return MaterialApp(
            navigatorKey: PrintService.navigatorKey,
            title: 'RestoPOS',
            debugShowCheckedModeBanner: false,
            themeAnimationDuration: Duration.zero,
            themeMode: _isAdminRole(auth)
                ? adminTheme.themeMode
                : posTheme.themeMode,
            theme: _isAdminRole(auth)
                ? AdminTheme.getLightTheme()
                : PosTheme.getLightTheme(),
            darkTheme: _isAdminRole(auth)
                ? AdminTheme.getDarkTheme()
                : PosTheme.getDarkTheme(),
            home: _buildHome(auth),
          );
        },
      ),
    );
  }

  Widget _buildHome(AuthProvider auth) {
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
          final roomId =
              auth.currentUser!.branchId ?? auth.currentUser!.restaurantId;
          SocketService.connect(roomId, token, type: 'pos');
        }
        UserStatusService.instance.startMonitoring(auth.currentUser!.id);
      });
      return const PosLayout();
    }

    return LocalLoginScreen(
      adminDestination: const AdminLayout(),
      cashierDestination: const PosLayout(),
      showDefaultPinWarning: widget.showDefaultPinWarning,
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

  /// Index of the orders tab in [_navItems]/[_screens]. Named so inserting a
  /// screen ahead of it can't silently retarget callers of [navigateToTab].
  static const int ordersTabIndex = 1;

  /// Switch the admin navigation rail to the given tab index.
  void navigateToTab(int index) {
    if (index >= 0 && index < _screens.length) {
      setState(() => _selectedIndex = index);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _loadDataInBackground(),
    );
  }

  void _loadDataInBackground() {
    // Let the destination paint and accept input before startup work begins.
    // Some installations have thousands of local orders to deserialize.
    Future<void>.delayed(const Duration(milliseconds: 180), () async {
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
        Log.e('Main', 'Branch load failed (non-critical): $e');
      }

      if (!mounted) return;
      // Sync users from server so local cache is fresh
      try {
        final api = context.read<RestaurantApiService>();
        await UserService.syncOnStartup(api);
      } catch (e) {
        Log.w('Main', '_loadDataInBackground failed', e);
      }

      // Yield a frame between independent cache jobs, keeping the shell
      // responsive even on slower client machines.
      await Future<void>.delayed(Duration.zero);

      if (!mounted) return;
      try {
        await context.read<ProductsProvider>().loadData();
      } catch (e) {
        Log.e('Main', 'Admin products load failed (non-critical): $e');
      }
      await Future<void>.delayed(Duration.zero);
      if (!mounted) return;
      try {
        final auth = context.read<AuthProvider>();
        final rid = auth.currentUser?.restaurantId ?? '';
        if (rid.isNotEmpty) {
          await context.read<OrdersProvider>().loadLocalOrders(rid);
        }
      } catch (e) {
        Log.e('Main', 'Admin orders load failed (non-critical): $e');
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
            sp.updateSettings(
              nameAr: nameAr,
              nameEn: nameEn,
              phoneNumbers: phones,
            );
          }
        }
      } catch (e) {
        Log.e('Main', 'Local settings load failed (non-critical): $e');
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
        Log.e('Main', 'Local time settings load failed (non-critical): $e');
      }
    });
  }

  static const List<_NavItem> _navItems = [
    _NavItem(Icons.dashboard, 'الرئيسية'),
    _NavItem(Icons.receipt_long, 'الطلبات'),
    _NavItem(Icons.restaurant_menu, 'المنتجات'),
    _NavItem(Icons.category, 'الفئات'),
    _NavItem(Icons.public, 'ظهور الموقع'),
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
    WebVisibilityScreen(),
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
              logoWidget = Image.network(
                sp.logoUrl!,
                height: 28,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              );
            } else if (sp.logoBytes != null) {
              logoWidget = Image.memory(
                sp.logoBytes!,
                height: 28,
                fit: BoxFit.contain,
              );
            }
            return logoWidget != null
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      logoWidget,
                      const SizedBox(width: 10),
                      Text(_navItems[_selectedIndex].label),
                    ],
                  )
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
                tooltip: themeProvider.isDarkMode
                    ? 'الوضع الفاتح'
                    : 'الوضع الليلي',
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
              // State changes are immediate; SQLite/preferences cleanup can
              // continue after the login screen is visible.
              unawaited(LocalAuthService.logout());
              unawaited(authProvider.logout());
              UserStatusService.instance.stopMonitoring();
              SocketService.disconnect();
              navigator.pushAndRemoveUntil(
                MaterialPageRoute(
                  builder: (_) => const LocalLoginScreen(
                    adminDestination: AdminLayout(),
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
      Log.d('Main', 'PosLayout: syncing PosProvider → $cached');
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
    // Do not tear down the shared socket on navigation.  Only announce that
    // there is no open cashier screen, so customer-web orders are not sent to
    // or processed by the back-office screens.
    try {
      context.read<PosProvider>().setCashierScreenActive(false);
    } catch (_) {}
    if (_posListener != null) {
      try {
        context.read<PosProvider>().removeListener(_posListener!);
      } catch (_) {}
    }
    try {
      ShiftService().removeListener(_onShiftChanged);
    } catch (_) {}
    super.dispose();
  }

  Future<void> _initPos() async {
    if (!mounted) return;
    final pos = context.read<PosProvider>();
    final products = context.read<ProductsProvider>();
    final orders = context.read<OrdersProvider>();
    final auth = context.read<AuthProvider>();
    final rid =
        auth.currentUser?.restaurantId ??
        LocalAuthService.currentRestaurantId ??
        '';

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

    Log.d('Main', '_initPos: resolved branchId=$branchId');

    // Shift state is local and must be available before any network work.
    await pos.checkActiveShift(branchId);

    if (branchId.isNotEmpty) {
      await shiftProvider.loadShiftStatus(branchId);
    }

    await pos.init(
      products,
      orders,
      restaurantId: rid.isNotEmpty ? rid : null,
      branchId: branchId.isNotEmpty ? branchId : null,
    );
    // Local printer state must never wait for web-order or socket status.
    _checkPrinterStatus();
    _schedulePrinterCheck();
    await pos.loadWebOrdersStatus();

    // User sync improves the offline login cache but must never delay the
    // local shift button, printer state, or POS menu.
    if (branchId.isNotEmpty && mounted) {
      UserService.syncOnStartup(apiService).catchError((_) {});
    }
    _startConnectivityWatcher();
    pos.setCashierScreenActive(true);
    if (branchId.isNotEmpty) pos.connectSocket(branchId);
    _loadLogoIntoSettings();
    _loadUnpaidDeliveryCount();
    _setupDeliveryBadgeListener();

    // Reload time settings when admin broadcasts a change (web orders server only)
    SocketService.on('settings:time_updated', (_) => _reloadTimeSettings());

    // Clear local cache when admin resets data from developer dashboard
    SocketService.onSystemReset((data) {
      Log.d('Main', '🔄 System reset detected — clearing local cache');
      final messenger = kDebugMode ? ScaffoldMessenger.maybeOf(context) : null;
      LocalDatabase.clearAllOperationalData()
          .then((_) {
            Log.d('Main', '✅ Local cache cleared after system reset');
            messenger?.showSnackBar(
              const SnackBar(
                content: Text('تم إعادة ضبط النظام — تم تحديث البيانات'),
                backgroundColor: Colors.green,
              ),
            );
          })
          .catchError((e) {
            Log.e('Main', '❌ Failed to clear local cache: $e');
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
    } catch (e) {
      Log.w('Main', '_reloadTimeSettings failed', e);
    }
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
    } catch (e) {
      Log.w('Main', '_loadLogoIntoSettings failed', e);
    }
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
        Log.d(
          'Main',
          'PosLayout: connection restored — refreshing products from server',
        );
        context.read<ProductsProvider>().loadData();
      }
      try {
        context.read<ConnectionProvider>().checkConnection();
      } catch (e) {
        Log.w('Main', '_checkConnectivity failed', e);
      }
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: Colors.blue.shade700,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(12),
                  ),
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
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(12),
                  ),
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
                padding: const EdgeInsets.symmetric(
                  vertical: 8,
                  horizontal: 16,
                ),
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
                          horizontal: 8,
                          vertical: 4,
                        ),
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
      if (mounted) {
        setState(() {
          _printerOk = ok;
          _printerChecked = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _printerOk = false;
          _printerChecked = true;
        });
      }
    }
  }

  void _schedulePrinterCheck() {
    Future.delayed(const Duration(seconds: 30), () {
      if (mounted) {
        _checkPrinterStatus();
        _schedulePrinterCheck();
      }
    });
  }

  /// /api/admin/* is gated to these roles server-side, so a plain CASHIER would
  /// only reach a 403 — don't offer them the button at all.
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
                      const Icon(
                        Icons.warning_amber,
                        color: Colors.orange,
                        size: 24,
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'لا يوجد شيفت نشط — ابدأ الشيفت لإنشاء طلبات',
                          style: TextStyle(
                            color: Colors.orange,
                            fontWeight: FontWeight.bold,
                          ),
                          textAlign: TextAlign.right,
                        ),
                      ),
                      ElevatedButton(
                        onPressed: _startShift,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.orange,
                        ),
                        child: const Text(
                          'بدء شيفت',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    children: [
                      if (showWeb) ...[
                        Expanded(
                          flex: 3,
                          child: _buildPosSurfacePanel(const WebOrdersPanel()),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        flex: showWeb ? 4 : 7,
                        child: _buildPosSurfacePanel(
                          MenuPanel(
                            categories: products.categories,
                            products: products.products,
                            isLoading: products.isLoading,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 3,
                        child: _buildPosSurfacePanel(const CartPanel()),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPosSurfacePanel(Widget child) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: scheme.outline.withValues(alpha: 0.18)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 18,
            offset: const Offset(0, 7),
          ),
        ],
      ),
      child: ClipRRect(borderRadius: BorderRadius.circular(18), child: child),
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
                fontSize: 14,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                cashierName,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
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
              final adminEnabled = context
                  .watch<SettingsProvider>()
                  .webOrdersEnabled;
              final canTurnOn =
                  pos.isServerReachable && adminEnabled && pos.hasActiveShift;
              final isOn =
                  pos.isServerReachable &&
                  pos.isAcceptingWebOrders &&
                  pos.hasActiveShift;
              final isBlocked = !isOn && !canTurnOn;

              String tooltip;
              if (!pos.isServerReachable) {
                tooltip = 'السيرفر غير متصل';
              } else if (!adminEnabled) {
                tooltip = 'الطلبات الإلكترونية موقفة في إعدادات الأدمن';
              } else if (!pos.hasActiveShift) {
                tooltip = 'يجب بدء شيفت أولاً';
              } else if (isOn) {
                tooltip = 'طلبات الويب: مفعلة';
              } else {
                tooltip = 'طلبات الويب: متوقفة';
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
                  ],
                ),
              );
            },
          ),
          const SizedBox(width: 4),

          // Web visibility — sits in the "web" cluster next to the orders toggle
          // The globe replaces the separate network-signal indicator:
          // green = server connected, red = server unavailable.
          IconButton(
            icon: Icon(
              Icons.public,
              color: conn.isConnected ? Colors.green : Colors.red,
            ),
            iconSize: 20,
            tooltip: 'ظهور المنتجات على الموقع',
            onPressed: () => _openDialog(const WebVisibilityScreen()),
          ),

          ValueListenableBuilder<bool>(
            valueListenable: posMenuShowImages,
            builder: (context, showImages, _) => IconButton(
              icon: Icon(
                showImages ? Icons.image : Icons.image_outlined,
                color: showImages
                    ? Theme.of(context).colorScheme.primary
                    : null,
              ),
              iconSize: 20,
              tooltip: showImages ? 'إخفاء صور المنتجات' : 'إظهار صور المنتجات',
              onPressed: () => setPosMenuShowImages(!showImages),
            ),
          ),

          // Connection status — compact, next to web toggle
          Tooltip(
            message: conn.isConnected ? 'متصل بالسيرفر' : 'غير متصل بالسيرفر',
            child: const SizedBox.shrink(),
          ),

          // ── Center: logo or restaurant name ────────────────
          Expanded(child: Center(child: _buildPosLogoOrName(settings))),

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
                Positioned(right: 4, top: 4, child: _Badge(pos.webOrdersBadge)),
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
                : (_printerOk
                      ? 'الطابعة جاهزة — اضغط للإعدادات'
                      : 'الطابعة غير متصلة — اضغط للإعدادات'),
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
              unawaited(LocalAuthService.logout());
              unawaited(authProvider.logout());
              UserStatusService.instance.stopMonitoring();
              SocketService.disconnect();
              navigator.pushAndRemoveUntil(
                MaterialPageRoute(
                  builder: (_) => const LocalLoginScreen(
                    adminDestination: AdminLayout(),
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
        color: Colors.red,
        shape: BoxShape.circle,
      ),
      child: Text(
        '$count',
        style: const TextStyle(color: Colors.white, fontSize: 9),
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
        Text(label, style: const TextStyle(fontSize: 11, color: Colors.grey)),
      ],
    );
  }
}

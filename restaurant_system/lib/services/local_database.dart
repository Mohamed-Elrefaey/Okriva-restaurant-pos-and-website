import 'dart:async';
import 'dart:convert';
import 'package:bcrypt/bcrypt.dart';
import 'package:http/http.dart' as http;
import 'package:quickserve_shared/models/order_model.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';
import 'connectivity_service.dart';
import 'package:quickserve_shared/utils/log.dart';

int nextShiftOrderSequence(Iterable<Map<String, Object?>> rows) {
  var maxUsed = 0;
  for (final row in rows) {
    final simple = row['simple_order_number']?.toString().trim() ?? '';
    final fallback = row['order_number']?.toString().trim() ?? '';
    final value = simple.isNotEmpty ? simple : fallback;
    final match = RegExp(r'^[#*]?(\d+)$').firstMatch(value);
    final number = int.tryParse(match?.group(1) ?? '') ?? 0;
    if (number > maxUsed) maxUsed = number;
  }
  return maxUsed + 1;
}

/// Sync-queue layer on top of [OfflineDatabaseService].
///
/// Tracks which local records need to be pushed to the server and records
/// conflict history.  All actual data storage (products, orders, etc.) is
/// still handled by [OfflineDatabaseService]; this class only manages the
/// extra tables required for bi-directional sync.
class LocalDatabase {
  static bool _initialized = false;
  static Future<void> _orderNumberTail = Future<void>.value();

  // ─── Init ──────────────────────────────────────────────────

  static Future<void> init() async {
    if (_initialized) return;
    await OfflineDatabaseService.init();
    await _migrate();
    await _deduplicateUsers();
    _initialized = true;
    Log.d('LocalDatabase', 'LocalDatabase initialized');
  }

  /// Removes duplicate users keeping one row per unique (id).
  /// Prefers rows that have a non-empty pin over empty ones.
  static Future<void> _deduplicateUsers() async {
    final db = await _db;
    try {
      // For each id, keep the row with the longest pin (bcrypt hashes are long)
      await db.rawDelete('''
        DELETE FROM "user"
        WHERE rowid NOT IN (
          SELECT MAX(CASE WHEN IFNULL(pin,'') != '' THEN rowid ELSE -rowid END)
          FROM "user"
          GROUP BY id
        )
      ''');
      final rows = await db.rawQuery('SELECT COUNT(*) AS cnt FROM "user"');
      final remaining = rows.first['cnt'] as int? ?? 0;
      Log.d('LocalDatabase', 'LocalDatabase: users after dedup: $remaining');
    } catch (e) {
      Log.e('LocalDatabase', 'LocalDatabase: dedup failed (non-fatal): $e');
    }
  }

  static Future<Database> get _db async => OfflineDatabaseService.database;

  static Future<Database> get database async => OfflineDatabaseService.database;

  static Future<void> _migrate() async {
    final db = await _db;

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_queue (
        id           INTEGER PRIMARY KEY AUTOINCREMENT,
        entity       TEXT    NOT NULL,
        entity_id    TEXT    NOT NULL,
        local_id     TEXT    NOT NULL,
        server_id    TEXT,
        sync_action  TEXT    NOT NULL,
        data         TEXT    NOT NULL,
        version      INTEGER DEFAULT 1,
        last_modified TEXT,
        is_synced    INTEGER DEFAULT 0,
        retry_count  INTEGER DEFAULT 0,
        last_attempt TEXT,
        created_at   TEXT,
        synced_at    TEXT
      )
    ''');
    // إضافة أعمدة إعادة المحاولة للجداول القديمة
    try {
      await db.execute(
        'ALTER TABLE sync_queue ADD COLUMN retry_count INTEGER DEFAULT 0',
      );
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE sync_queue ADD COLUMN last_attempt TEXT');
    } catch (_) {}

    // Stores ALL orders from every branch, received by the main branch via Socket.io
    await db.execute('''
      CREATE TABLE IF NOT EXISTS branch_orders (
        id                 TEXT PRIMARY KEY,
        order_number       TEXT,
        source_branch_id   TEXT,
        source_branch_name TEXT,
        customer_name      TEXT,
        customer_phone     TEXT,
        delivery_address   TEXT,
        items              TEXT,
        subtotal           REAL DEFAULT 0,
        delivery_fee       REAL DEFAULT 0,
        total              REAL DEFAULT 0,
        order_type         TEXT,
        status             TEXT DEFAULT 'pending',
        payment_status     TEXT DEFAULT 'unpaid',
        is_from_web        INTEGER DEFAULT 0,
        is_deleted         INTEGER DEFAULT 0,
        table_number       TEXT,
        updated_at         TEXT,
        created_at         TEXT,
        accepted_at        TEXT,
        completed_at       TEXT,
        cashier_id         TEXT,
        cashier_name       TEXT
      )
    ''');
    // Add new columns to existing branch_orders tables (safe no-ops if already present)
    try {
      await db.execute(
        'ALTER TABLE branch_orders ADD COLUMN is_deleted INTEGER DEFAULT 0',
      );
    } catch (_) {}
    try {
      await db.execute(
        'ALTER TABLE branch_orders ADD COLUMN table_number TEXT',
      );
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE branch_orders ADD COLUMN updated_at TEXT');
    } catch (_) {}

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_conflicts (
        id          INTEGER PRIMARY KEY AUTOINCREMENT,
        entity      TEXT,
        local_id    TEXT,
        server_id   TEXT,
        local_data  TEXT,
        server_data TEXT,
        resolved_at TEXT,
        created_at  TEXT
      )
    ''');

    // Per-branch counter for offline order numbers (ORD-001, ORD-002, …)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_serial_counter (
        branch_id    TEXT PRIMARY KEY,
        counter      INTEGER DEFAULT 0,
        last_updated TEXT
      )
    ''');

    // Per-branch counter for WEB orders (1000 → 2000, wraps back to 1000)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS web_order_counter (
        branch_id    TEXT PRIMARY KEY,
        counter      INTEGER DEFAULT 999,
        last_updated TEXT
      )
    ''');

    // Per-shift unified counter — resets automatically each new shift.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS shift_order_counter (
        shift_id TEXT PRIMARY KEY,
        counter  INTEGER DEFAULT 0
      )
    ''');

    // Add missing columns to the shared "user" table (safe no-ops if already present)
    try {
      await db.execute('ALTER TABLE "user" ADD COLUMN branch_id TEXT');
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE "user" ADD COLUMN phone TEXT');
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE "user" ADD COLUMN last_modified INTEGER');
    } catch (_) {}
    try {
      await db.execute(
        'ALTER TABLE "user" ADD COLUMN is_synced INTEGER DEFAULT 0',
      );
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE "user" ADD COLUMN server_id TEXT');
    } catch (_) {}

    // Branch table for offline device setup (Phase 1 of 3-phase login flow)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS branch (
        id            TEXT PRIMARY KEY,
        restaurant_id TEXT,
        name          TEXT,
        name_ar       TEXT,
        slug          TEXT,
        is_main       INTEGER DEFAULT 0,
        is_active     INTEGER DEFAULT 1
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS expenses (
        id           TEXT PRIMARY KEY,
        name         TEXT NOT NULL,
        amount       REAL NOT NULL,
        category     TEXT NOT NULL,
        branch_id    TEXT NOT NULL,
        created_at   INTEGER NOT NULL,
        updated_at   INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS cashier_shifts (
        id           TEXT PRIMARY KEY,
        cashier_id   TEXT NOT NULL,
        cashier_name TEXT NOT NULL,
        branch_id    TEXT NOT NULL,
        shift_name   TEXT,
        started_at   INTEGER NOT NULL,
        ended_at     INTEGER,
        end_reason   TEXT
      )
    ''');
    try {
      await db.execute('ALTER TABLE cashier_shifts ADD COLUMN shift_name TEXT');
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE "order"   ADD COLUMN shift_id TEXT');
    } catch (_) {}
    try {
      await db.execute(
        'ALTER TABLE "order"   ADD COLUMN rejected_by_id   TEXT',
      );
    } catch (_) {}
    try {
      await db.execute(
        'ALTER TABLE "order"   ADD COLUMN rejected_by_name TEXT',
      );
    } catch (_) {}
    try {
      await db.execute(
        'ALTER TABLE "order"   ADD COLUMN rejection_reason TEXT',
      );
    } catch (_) {}
    try {
      await db.execute(
        'ALTER TABLE "order"   ADD COLUMN rejected_at      TEXT',
      );
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE expenses   ADD COLUMN shift_id TEXT');
    } catch (_) {}

    // ── Standalone / local-first architecture additions ───────────────────────
    // Extend restaurant table to store full profile locally (no server needed)
    try {
      await db.execute('ALTER TABLE restaurant ADD COLUMN logo_base64 TEXT');
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE restaurant ADD COLUMN phone_numbers TEXT');
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE restaurant ADD COLUMN name_en TEXT');
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE restaurant ADD COLUMN slug TEXT');
    } catch (_) {}

    // Extend branch table for full local branch management
    try {
      await db.execute('ALTER TABLE branch ADD COLUMN address TEXT');
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE branch ADD COLUMN phone TEXT');
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE branch ADD COLUMN ip_address TEXT');
    } catch (_) {}
    try {
      await db.execute(
        'ALTER TABLE branch ADD COLUMN web_orders_enabled INTEGER DEFAULT 1',
      );
    } catch (_) {}

    // ── Phase 2: Catalog timestamps ───────────────────────────────────────
    // updated_at on catalog tables (for incremental sync awareness)
    try {
      await db.execute(
        'ALTER TABLE category      ADD COLUMN updated_at INTEGER',
      );
    } catch (_) {}
    try {
      await db.execute(
        'ALTER TABLE product       ADD COLUMN updated_at INTEGER',
      );
    } catch (_) {}
    try {
      await db.execute(
        'ALTER TABLE product_size  ADD COLUMN updated_at INTEGER',
      );
    } catch (_) {}
    try {
      await db.execute(
        'ALTER TABLE global_extra  ADD COLUMN updated_at INTEGER',
      );
    } catch (_) {}
    try {
      await db.execute('ALTER TABLE global_extra  ADD COLUMN description TEXT');
    } catch (_) {}

    // synced_at on operational tables (for push-sync tracking)
    try {
      await db.execute(
        'ALTER TABLE branch_orders  ADD COLUMN synced_at INTEGER',
      );
    } catch (_) {}
    try {
      await db.execute(
        'ALTER TABLE cashier_shifts ADD COLUMN synced_at INTEGER',
      );
    } catch (_) {}
    try {
      await db.execute(
        'ALTER TABLE expenses       ADD COLUMN synced_at INTEGER',
      );
    } catch (_) {}
    try {
      await db.execute(
        'ALTER TABLE "order"        ADD COLUMN synced_at INTEGER',
      );
    } catch (_) {}

    // ── Hybrid auth cache tables ───────────────────────────────────────────
    // local_users: server-synced user cache (pinHash included for offline verify)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_users (
        id                    TEXT PRIMARY KEY,
        name                  TEXT NOT NULL,
        role                  TEXT NOT NULL,
        branch_id             TEXT NOT NULL,
        pin_hash              TEXT NOT NULL,
        is_active             INTEGER DEFAULT 1,
        cached_at             INTEGER NOT NULL,
        server_validated_at   INTEGER
      )
    ''');

    // current_session: single-row table (id=1 always)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS current_session (
        id              INTEGER PRIMARY KEY DEFAULT 1,
        user_id         TEXT NOT NULL,
        user_name       TEXT NOT NULL,
        user_role       TEXT NOT NULL,
        branch_id       TEXT NOT NULL,
        started_at      INTEGER NOT NULL,
        last_active_at  INTEGER NOT NULL
      )
    ''');

    // Backfill shifts that were saved with an empty branch_id (bug: ShiftButton
    // used BranchProvider which is unseeded for cashier sessions).
    try {
      await db.execute('''
        UPDATE cashier_shifts
        SET branch_id = (
          SELECT id FROM branch ORDER BY is_main DESC, rowid ASC LIMIT 1
        )
        WHERE (branch_id = '' OR branch_id IS NULL)
          AND EXISTS (SELECT 1 FROM branch LIMIT 1)
      ''');
    } catch (e) {
      Log.w('LocalDatabase', 'EXISTS failed', e);
    }

    // Backfill shift_name for rows created before the column was added.
    await migrateShiftNames();
    // Backfill shift_id once. Re-running this write-heavy migration at every
    // launch increases lock contention and provides no benefit after success.
    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_migration_state (
        migration_key TEXT PRIMARY KEY,
        completed_at INTEGER NOT NULL
      )
    ''');
    const shiftMigrationKey = 'order_shift_ids_v1';
    final shiftMigrationDone = await db.query(
      'local_migration_state',
      columns: ['migration_key'],
      where: 'migration_key = ?',
      whereArgs: [shiftMigrationKey],
      limit: 1,
    );
    if (shiftMigrationDone.isEmpty) {
      await _migrateOrderShiftIds();
      await db.insert('local_migration_state', {
        'migration_key': shiftMigrationKey,
        'completed_at': DateTime.now().millisecondsSinceEpoch,
      });
    }
    // Remove duplicate drivers (same phone + restaurant_id)
    await _deduplicateDrivers();
    // Migrate customer restaurant_id from branch UUID → restaurant UUID so the
    // admin Customers screen (which queries by restaurant UUID) finds them.
    await _migrateCustomerRestaurantIds();
    // Merge duplicate customers (same phone + restaurant_id) — keep oldest name
    await _deduplicateCustomers();
  }

  /// Removes duplicate driver rows:
  ///   1. Same phone + restaurant_id (phone-based).
  ///   2. Same name + restaurant_id for drivers without phone.
  /// Keeps the oldest row (lowest rowid) and deletes newer duplicates.
  static Future<void> _deduplicateDrivers() async {
    try {
      final odb = await OfflineDatabaseService.database;

      // Pass 1: phone-based duplicates
      final phoneDups = await odb.rawQuery('''
        SELECT phone, restaurant_id, COUNT(*) AS cnt
        FROM driver
        WHERE phone IS NOT NULL AND phone != ''
        GROUP BY phone, restaurant_id
        HAVING cnt > 1
      ''');
      for (final dup in phoneDups) {
        final phone = dup['phone'] as String;
        final rid = dup['restaurant_id'] as String;
        final all = await odb.query(
          'driver',
          where: 'phone = ? AND restaurant_id = ?',
          whereArgs: [phone, rid],
          orderBy: 'rowid ASC',
        );
        if (all.length <= 1) continue;
        final keepId = all.first['id'] as String;
        for (int i = 1; i < all.length; i++) {
          final deleteId = all[i]['id'] as String;
          await odb.delete('driver', where: 'id = ?', whereArgs: [deleteId]);
        }
        Log.d(
          'LocalDatabase',
          'LocalDatabase: dedup driver phone=$phone kept=$keepId removed=${all.length - 1}',
        );
      }

      // Pass 2: name-based duplicates for drivers without phone
      final nameDups = await odb.rawQuery('''
        SELECT name, restaurant_id, COUNT(*) AS cnt
        FROM driver
        WHERE (phone IS NULL OR phone = '')
          AND name IS NOT NULL AND name != ''
        GROUP BY name, restaurant_id
        HAVING cnt > 1
      ''');
      for (final dup in nameDups) {
        final name = dup['name'] as String;
        final rid = dup['restaurant_id'] as String;
        final all = await odb.query(
          'driver',
          where:
              'name = ? AND restaurant_id = ? AND (phone IS NULL OR phone = '
              ')',
          whereArgs: [name, rid],
          orderBy: 'rowid ASC',
        );
        if (all.length <= 1) continue;
        final keepId = all.first['id'] as String;
        for (int i = 1; i < all.length; i++) {
          final deleteId = all[i]['id'] as String;
          await odb.delete('driver', where: 'id = ?', whereArgs: [deleteId]);
        }
        Log.d(
          'LocalDatabase',
          'LocalDatabase: dedup driver name=$name kept=$keepId removed=${all.length - 1}',
        );
      }
    } catch (e) {
      Log.e('LocalDatabase', 'LocalDatabase._deduplicateDrivers error: $e');
    }
  }

  /// Merges duplicate customer rows (same phone + restaurant_id).
  /// Keeps the OLDEST record (first registration), merges addresses and order
  /// references from newer duplicates, then deletes them.
  static Future<void> _deduplicateCustomers() async {
    try {
      final odb = await OfflineDatabaseService.database;
      final duplicates = await odb.rawQuery('''
        SELECT phone, restaurant_id, COUNT(*) AS cnt
        FROM customer
        WHERE phone IS NOT NULL AND phone != ''
        GROUP BY phone, restaurant_id
        HAVING cnt > 1
      ''');
      if (duplicates.isEmpty) return;

      for (final dup in duplicates) {
        final phone = dup['phone'] as String;
        final rid = dup['restaurant_id'] as String;
        final all = await odb.query(
          'customer',
          where: 'phone = ? AND restaurant_id = ?',
          whereArgs: [phone, rid],
          orderBy: 'last_modified ASC',
        );
        if (all.length <= 1) continue;

        // Keep oldest (first registered)
        final keepId = all.first['id'] as String;
        for (int i = 1; i < all.length; i++) {
          final dupId = all[i]['id'] as String;
          // Move addresses to kept customer
          try {
            await odb.rawUpdate(
              'UPDATE customer_address SET customer_id = ? WHERE customer_id = ?',
              [keepId, dupId],
            );
          } catch (e) {
            Log.w('LocalDatabase', '_deduplicateCustomers failed', e);
          }
          // Move order references
          try {
            await odb.rawUpdate(
              'UPDATE "order" SET customer_id = ? WHERE customer_id = ?',
              [keepId, dupId],
            );
          } catch (e) {
            Log.w('LocalDatabase', '_deduplicateCustomers failed', e);
          }
          // Move branch_orders references (cross-branch orders table)
          try {
            await odb.rawUpdate(
              'UPDATE branch_orders SET customer_id = ? WHERE customer_id = ?',
              [keepId, dupId],
            );
          } catch (e) {
            Log.w('LocalDatabase', '_deduplicateCustomers failed', e);
          }
          // Delete duplicate
          await odb.delete('customer', where: 'id = ?', whereArgs: [dupId]);
        }
        Log.d(
          'LocalDatabase',
          'LocalDatabase: dedup customer phone=$phone kept=$keepId removed=${all.length - 1}',
        );
      }

      // Add unique index to prevent future duplicates
      try {
        await odb.execute('''
          CREATE UNIQUE INDEX IF NOT EXISTS idx_customer_phone_rid
          ON customer(phone, restaurant_id)
        ''');
      } catch (e) {
        Log.d(
          'LocalDatabase',
          'LocalDatabase: unique index on customer(phone, restaurant_id): $e',
        );
      }
    } catch (e) {
      Log.e('LocalDatabase', 'LocalDatabase._deduplicateCustomers error: $e');
    }
  }

  /// Update customer rows where [restaurant_id] = a branch UUID (because the
  /// cart panel used BranchProvider.currentBranchId) to the correct restaurant
  /// UUID so the admin Customers screen can find them via resolveRestaurantId().
  static Future<void> _migrateCustomerRestaurantIds() async {
    try {
      final db = await _db;

      // Get the restaurant UUID (the one resolveRestaurantId() returns)
      final restRows = await db.query('restaurant', limit: 1);
      if (restRows.isEmpty) return;
      final restaurantId = restRows.first['id'] as String?;
      if (restaurantId == null || restaurantId.isEmpty) return;

      // Collect all branch UUIDs that customers might be stored under
      final branchRows = await db.query('branch');
      final branchIds = branchRows
          .map((r) => r['id'] as String?)
          .where((id) => id != null && id.isNotEmpty && id != restaurantId)
          .cast<String>()
          .toList();
      if (branchIds.isEmpty) return;

      // Build placeholders for the IN clause
      final placeholders = branchIds.map((_) => '?').join(',');
      final args = [...branchIds];

      // Count affected customers
      final countResult = await db.rawQuery(
        'SELECT COUNT(*) AS c FROM customer WHERE restaurant_id IN ($placeholders)',
        args,
      );
      final count = (countResult.first['c'] as int?) ?? 0;
      if (count == 0) return;

      await db.rawUpdate(
        'UPDATE customer SET restaurant_id = ? WHERE restaurant_id IN ($placeholders)',
        [restaurantId, ...branchIds],
      );
      Log.d(
        'LocalDatabase',
        'LocalDatabase: migrated $count customer rows to restaurant_id=$restaurantId',
      );
    } catch (e) {
      Log.e(
        'LocalDatabase',
        'LocalDatabase._migrateCustomerRestaurantIds error: $e',
      );
    }
  }

  /// Save a customer with phone as the unique key.
  /// If a customer with this phone + branchId already exists, the ORIGINAL name
  /// is kept (phone = permanent identity). The cashier-typed name is ignored.
  /// Only timestamps are updated for existing customers.
  static Future<String> saveCustomer({
    required String phone,
    required String name,
    required String branchId,
  }) async {
    if (phone.trim().isEmpty) return '';

    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;

    // customer.restaurant_id holds the local restaurant row, not the branch.
    // Keying on the branch id here was self-consistent — it wrote and read the
    // same value — but no other caller uses that key, so customers saved
    // through this path were invisible to every lookup elsewhere.
    final restaurantId = await ensureOrderRestaurantId(branchId);

    final existing = await db.query(
      'customer',
      where: 'phone = ? AND restaurant_id = ?',
      whereArgs: [phone.trim(), restaurantId],
      limit: 1,
    );

    if (existing.isNotEmpty) {
      final existingId = existing.first['id'] as String;
      final existingName = existing.first['name'] as String;

      Log.d(
        'LocalDatabase',
        'LocalDatabase.saveCustomer: phone=$phone '
            'savedName=$existingName '
            'ignoredName=$name',
      );

      await db.update(
        'customer',
        {'updated_at': now},
        where: 'id = ?',
        whereArgs: [existingId],
      );

      return existingId;
    }

    final newId = const Uuid().v4();
    await db.insert('customer', {
      'id': newId,
      'restaurant_id': restaurantId,
      'name': name.trim(),
      'phone': phone.trim(),
      'created_at': now,
      'updated_at': now,
    });

    Log.d(
      'LocalDatabase',
      'LocalDatabase.saveCustomer: new $name ($phone) → $newId',
    );
    return newId;
  }

  // ─── Unified branch-ID migration ──────────────────────────

  /// Migrates ALL tables so every row uses [correctBranchId] as their branch
  /// identifier. Handles two column name variants:
  ///   • restaurant_id  (OfflineDatabaseService shared tables: category,
  ///                     product, global_extra, area, "order", customer, driver)
  ///   • branch_id      (LocalDatabase tables: cashier_shifts, expenses)
  ///
  /// This fixes the common setup scenario where the admin session used UUID-A
  /// (local branch table) but the cashier PIN-login resolves to UUID-B
  /// (server-assigned user.branch_id). After migration everything shares one key.
  ///
  /// Safe to call repeatedly — is a no-op when all rows already match.
  static Future<void> migrateCatalogToBranchId(String correctBranchId) async {
    if (correctBranchId.isEmpty) return;
    final db = await _db;
    int total = 0;

    // ── Tables that use `restaurant_id` column ─────────────────────────────
    // (OfflineDatabaseService shared SQLite database)
    const restaurantIdTables = [
      'category', 'product', 'global_extra', 'area',
      '"order"', // POS-created orders — queried by restaurant_id in getOrdersInShiftRange
      'customer', 'driver',
    ];
    for (final table in restaurantIdTables) {
      try {
        final result = await db.rawQuery(
          'SELECT COUNT(*) AS c FROM $table WHERE restaurant_id != ?',
          [correctBranchId],
        );
        final count = (result.first['c'] as int?) ?? 0;
        if (count > 0) {
          await db.rawUpdate(
            'UPDATE $table SET restaurant_id = ? WHERE restaurant_id != ?',
            [correctBranchId, correctBranchId],
          );
          total += count;
          Log.d(
            'LocalDatabase',
            'LocalDatabase.migrate: $count rows in $table restaurant_id → $correctBranchId',
          );
        }
      } catch (e) {
        Log.e(
          'LocalDatabase',
          'LocalDatabase.migrate: error in $table (restaurant_id): $e',
        );
      }
    }

    // ── Tables that use `branch_id` column ────────────────────────────────
    // (LocalDatabase restaurant_system-specific tables)
    const branchIdTables = [
      'cashier_shifts', // admin orders screen + all_orders screen read these
      'expenses',
    ];
    for (final table in branchIdTables) {
      try {
        final result = await db.rawQuery(
          'SELECT COUNT(*) AS c FROM $table WHERE branch_id != ?',
          [correctBranchId],
        );
        final count = (result.first['c'] as int?) ?? 0;
        if (count > 0) {
          await db.rawUpdate(
            'UPDATE $table SET branch_id = ? WHERE branch_id != ?',
            [correctBranchId, correctBranchId],
          );
          total += count;
          Log.d(
            'LocalDatabase',
            'LocalDatabase.migrate: $count rows in $table branch_id → $correctBranchId',
          );
        }
      } catch (e) {
        Log.e(
          'LocalDatabase',
          'LocalDatabase.migrate: error in $table (branch_id): $e',
        );
      }
    }

    if (total > 0) {
      Log.d(
        'LocalDatabase',
        'LocalDatabase.migrate: total $total rows unified to $correctBranchId',
      );
    } else {
      Log.d(
        'LocalDatabase',
        'LocalDatabase.migrate: all tables already consistent ($correctBranchId)',
      );
    }
  }

  /// Saves branchId + apiKey to BOTH SharedPreferences AND SQLite preferences.
  /// SQLite preferences survive logout/SharedPreferences resets.
  static Future<void> saveBranchConfig({
    required String branchId,
    required String apiKey,
    String? serverUrl,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setString('branch_id', branchId);
    await prefs.setString('api_key', apiKey);
    if (serverUrl != null) {
      await prefs.setString('server_url', serverUrl);
    }

    // ALSO persist in SQLite preferences (survives logout / SharedPreferences wipe)
    try {
      await OfflineDatabaseService.savePreference('device_branch_id', branchId);
      await OfflineDatabaseService.savePreference('api_key', apiKey);
      if (serverUrl != null) {
        await OfflineDatabaseService.savePreference('server_url', serverUrl);
      }
    } catch (e) {
      Log.e(
        'LocalDatabase',
        'LocalDatabase.saveBranchConfig: SQLite error: $e',
      );
    }

    Log.d(
      'LocalDatabase',
      'LocalDatabase: branch config saved (branchId=$branchId)',
    );
  }

  /// Fixes any data rows that have a NULL or empty branch_id/restaurant_id,
  /// or that differ from the correct branchId. Called after login to ensure
  /// all locally stored data is visible regardless of branchId changes.
  static Future<void> fixBranchIdMismatch(String correctBranchId) async {
    if (correctBranchId.isEmpty) return;
    final db = await _db;
    int total = 0;

    // Tables that use restaurant_id column (from OfflineDatabaseService)
    const restaurantIdTables = [
      'category',
      'product',
      'global_extra',
      'area',
      '"order"',
      'customer',
      'driver',
    ];
    for (final table in restaurantIdTables) {
      try {
        final result = await db.rawQuery(
          'SELECT COUNT(*) AS c FROM $table WHERE restaurant_id IS NULL OR restaurant_id = \'\'',
        );
        final count = (result.first['c'] as int?) ?? 0;
        if (count > 0) {
          await db.rawUpdate(
            'UPDATE $table SET restaurant_id = ? WHERE restaurant_id IS NULL OR restaurant_id = \'\'',
            [correctBranchId],
          );
          total += count;
          Log.d(
            'LocalDatabase',
            'LocalDatabase.fixBranchId: fixed $count rows in $table (NULL → $correctBranchId)',
          );
        }
      } catch (e) {
        Log.e(
          'LocalDatabase',
          'LocalDatabase.fixBranchId: error in $table (restaurant_id): $e',
        );
      }
    }

    // Tables that use branch_id column
    const branchIdTables = ['cashier_shifts', 'expenses'];
    for (final table in branchIdTables) {
      try {
        final result = await db.rawQuery(
          'SELECT COUNT(*) AS c FROM $table WHERE branch_id IS NULL OR branch_id = \'\'',
        );
        final count = (result.first['c'] as int?) ?? 0;
        if (count > 0) {
          await db.rawUpdate(
            'UPDATE $table SET branch_id = ? WHERE branch_id IS NULL OR branch_id = \'\'',
            [correctBranchId],
          );
          total += count;
          Log.d(
            'LocalDatabase',
            'LocalDatabase.fixBranchId: fixed $count rows in $table (NULL → $correctBranchId)',
          );
        }
      } catch (e) {
        Log.e(
          'LocalDatabase',
          'LocalDatabase.fixBranchId: error in $table (branch_id): $e',
        );
      }
    }

    if (total > 0) {
      Log.d(
        'LocalDatabase',
        'LocalDatabase.fixBranchId: total $total rows fixed to $correctBranchId',
      );
    } else {
      Log.d(
        'LocalDatabase',
        'LocalDatabase.fixBranchId: no rows needed fixing',
      );
    }
  }

  // ─── Restaurant / Branch upserts ──────────────────────────

  /// Upserts a restaurant row using its slug as the lookup key.
  /// Uses ConflictAlgorithm.replace so repeat calls (e.g. each online login)
  /// update the row rather than failing.
  static Future<void> upsertRestaurant(Map<String, dynamic> data) async {
    await OfflineDatabaseService.syncRestaurant({
      'id': data['id'] ?? '',
      'slug': data['slug'] ?? '',
      'name': data['name'] ?? '',
      'nameAr': data['nameAr'] ?? '',
      'isActive': data['isActive'] ?? true,
      'acceptingWebOrders': data['acceptingWebOrders'] ?? true,
      'currentSerialNumber': data['currentSerialNumber'] ?? 0,
    });
  }

  /// Upserts a branch row.
  static Future<void> upsertBranch(Map<String, dynamic> data) async {
    final db = await _db;
    await db.insert(
      'branch',
      data,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Upserts a single user into the shared "user" table.
  /// Only persists the PIN when the server returns a non-empty value.
  static Future<void> upsertUser(Map<String, dynamic> data) async {
    final db = await _db;
    final pin = (data['pin'] as String? ?? '').trim();
    await db.insert('"user"', {
      'id': data['id'] ?? '',
      'restaurant_id': data['restaurantId'] ?? '',
      'name': data['name'] ?? '',
      'username': data['username'] ?? '',
      if (pin.isNotEmpty) 'pin': pin,
      'role': data['role'] ?? '',
      'is_active': (data['isActive'] == true) ? 1 : 0,
      'branch_id': data['branchId'],
      'phone': data['phone'] ?? '',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ─── Offline Order Numbers ─────────────────────────────────

  /// Atomically increment the per-branch counter and return the next
  /// order number (1 → 1000, then wraps back to 1). Safe across app restarts.
  /// Each branch has its own independent counter stored in local_serial_counter.
  static Future<String> getNextLocalOrderNumber(String branchId) async {
    final db = await _db;
    int counter = 0;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'local_serial_counter',
        where: 'branch_id = ?',
        whereArgs: [branchId],
        limit: 1,
      );
      if (rows.isEmpty) {
        counter = 1;
        await txn.insert('local_serial_counter', {
          'branch_id': branchId,
          'counter': counter,
          'last_updated': DateTime.now().toIso8601String(),
        });
      } else {
        final previous = rows.first['counter'] as int? ?? 0;
        // Wrap: after 1000 the next order starts back at 1.
        counter = previous >= 1000 ? 1 : previous + 1;
        await txn.update(
          'local_serial_counter',
          {
            'counter': counter,
            'last_updated': DateTime.now().toIso8601String(),
          },
          where: 'branch_id = ?',
          whereArgs: [branchId],
        );
      }
    });
    return counter.toString();
  }

  /// Atomically increment the per-branch WEB order counter and return
  /// the next number formatted as "WEB-NNNN" (1000 → 2000, then wraps to 1000).
  static Future<String> getNextWebOrderNumber(String branchId) async {
    final db = await _db;
    int counter = 0;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'web_order_counter',
        where: 'branch_id = ?',
        whereArgs: [branchId],
        limit: 1,
      );
      if (rows.isEmpty) {
        counter = 1000;
        await txn.insert('web_order_counter', {
          'branch_id': branchId,
          'counter': counter,
          'last_updated': DateTime.now().toIso8601String(),
        });
      } else {
        final previous = rows.first['counter'] as int? ?? 999;
        counter = previous >= 2000 ? 1000 : previous + 1;
        await txn.update(
          'web_order_counter',
          {
            'counter': counter,
            'last_updated': DateTime.now().toIso8601String(),
          },
          where: 'branch_id = ?',
          whereArgs: [branchId],
        );
      }
    });
    return 'WEB-$counter';
  }

  /// Atomically increments the per-shift unified counter and returns the next
  /// order display number with prefix: '#' for POS orders, '*' for web orders.
  /// Using shiftId as key means the counter resets automatically each new shift.
  static Future<String> getNextShiftOrderNumber(
    String shiftId, {
    bool isWeb = false,
  }) async {
    final db = await _db;
    int next = 1;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'shift_order_counter',
        where: 'shift_id = ?',
        whereArgs: [shiftId],
        limit: 1,
      );
      final current = rows.isEmpty ? 0 : (rows.first['counter'] as int? ?? 0);
      next = current + 1;
      if (rows.isEmpty) {
        await txn.insert('shift_order_counter', {
          'shift_id': shiftId,
          'counter': next,
        });
      } else {
        await txn.update(
          'shift_order_counter',
          {'counter': next},
          where: 'shift_id = ?',
          whereArgs: [shiftId],
        );
      }
    });
    return '${isWeb ? '*' : '#'}$next';
  }

  /// Assigns the next unified shift number and persists the order as one
  /// serialized operation. The number is derived from every persisted order
  /// in the shift, including cancelled/soft-deleted orders, so stale counters
  /// are repaired without ever reusing a number that appeared on a receipt.
  ///
  /// If saving fails, the number is not consumed: the next call derives the
  /// same value again from the still-unchanged order table.
  static Future<({String id, String number})> saveOrderWithNextShiftNumber({
    required String shiftId,
    required Map<String, dynamic> orderData,
    required bool isWeb,
    required bool enqueueForSync,
  }) async {
    final gate = Completer<void>();
    final previous = _orderNumberTail;
    _orderNumberTail = gate.future;
    await previous;

    try {
      final db = await _db;
      final rows = await db.query(
        'order',
        columns: ['simple_order_number', 'order_number'],
        where: 'shift_id = ?',
        whereArgs: [shiftId],
      );

      final next = nextShiftOrderSequence(rows);
      final displayNumber = '${isWeb ? '*' : '#'}$next';
      final numberedOrder = <String, dynamic>{
        ...orderData,
        'orderNumber': displayNumber,
        'simpleOrderNumber': displayNumber,
        'hasLocalShiftNumber': true,
        'shiftId': shiftId,
      };

      final id = enqueueForSync
          ? await saveOrderAndEnqueue(numberedOrder)
          : await OfflineDatabaseService.saveOrder(numberedOrder);

      // Counter is only a cache/diagnostic now. Persist it after the order
      // succeeds, never before, so failed saves cannot create jumps.
      await db.insert('shift_order_counter', {
        'shift_id': shiftId,
        'counter': next,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      return (id: id, number: displayNumber);
    } finally {
      gate.complete();
    }
  }

  // ─── Sync Queue ────────────────────────────────────────────

  /// Add or replace an item in the sync queue.
  static Future<void> enqueue({
    required String entity,
    required String entityId,
    required String action, // 'INSERT' | 'UPDATE' | 'DELETE'
    required Map<String, dynamic> data,
    String? serverId,
    int version = 1,
  }) async {
    final db = await _db;
    await db.insert('sync_queue', {
      'entity': entity,
      'entity_id': entityId,
      'local_id': entityId,
      'server_id': serverId,
      'sync_action': action,
      'data': jsonEncode(data),
      'version': version,
      'last_modified': DateTime.now().toIso8601String(),
      'is_synced': 0,
      'created_at': DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    Log.d('LocalDatabase', 'Sync enqueued: $action $entity:$entityId');
  }

  /// All pending (unsynced) queue items, optionally filtered by [entity].
  static Future<List<Map<String, dynamic>>> getPendingSync({
    String? entity,
  }) async {
    final db = await _db;
    if (entity != null) {
      return db.query(
        'sync_queue',
        where: 'is_synced = 0 AND entity = ?',
        whereArgs: [entity],
        orderBy: 'created_at ASC',
      );
    }
    return db.query(
      'sync_queue',
      where: 'is_synced = 0',
      orderBy: 'entity ASC, created_at ASC',
    );
  }

  /// Mark a queue row as successfully synced.
  static Future<void> markSynced(int queueId, {String? serverId}) async {
    final db = await _db;
    await db.update(
      'sync_queue',
      {
        'is_synced': 1,
        'synced_at': DateTime.now().toIso8601String(),
        'server_id': ?serverId,
      },
      where: 'id = ?',
      whereArgs: [queueId],
    );
  }

  /// Update the server_id mapping for a local record after first push.
  static Future<void> saveSyncResult(String localId, String serverId) async {
    final db = await _db;
    await db.update(
      'sync_queue',
      {
        'server_id': serverId,
        'is_synced': 1,
        'synced_at': DateTime.now().toIso8601String(),
      },
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  /// Remove all already-synced rows to keep the queue lean.
  static Future<void> clearSynced() async {
    final db = await _db;
    await db.delete('sync_queue', where: 'is_synced = 1');
  }

  /// Update the retry count for a failed sync queue item.
  static Future<void> updateRetry(int queueId, int retryCount) async {
    final db = await _db;
    await db.update(
      'sync_queue',
      {
        'retry_count': retryCount,
        'last_attempt': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [queueId],
    );
  }

  /// Remove any pending sync queue entries for a deleted order.
  static Future<void> cancelOrderFromQueue(String orderId) async {
    final db = await _db;
    await db.delete(
      'sync_queue',
      where: "entity = 'orders' AND local_id = ? AND is_synced = 0",
      whereArgs: [orderId],
    );
  }

  /// العناصر المعلقة التي لم تتجاوز الحد الأقصى لعدد المحاولات.
  /// Applies exponential backoff: items with retry_count > 0 are only returned
  /// once enough time has elapsed since last_attempt (10s * 2^retry_count, max 160s).
  static Future<List<Map<String, dynamic>>> getPendingRetryable({
    int maxRetries = 5,
  }) async {
    final db = await _db;
    final all = await db.query(
      'sync_queue',
      where: 'is_synced = 0 AND retry_count < ?',
      whereArgs: [maxRetries],
      orderBy: 'created_at ASC',
    );
    final now = DateTime.now();
    return all.where((row) {
      final retryCount = (row['retry_count'] as int?) ?? 0;
      if (retryCount == 0) return true;
      final lastAttemptStr = row['last_attempt'] as String?;
      if (lastAttemptStr == null) return true;
      final lastAttempt = DateTime.tryParse(lastAttemptStr);
      if (lastAttempt == null) return true;
      final waitSeconds =
          10 * (1 << retryCount.clamp(0, 4)); // 20,40,80,160 max
      return now.difference(lastAttempt).inSeconds >= waitSeconds;
    }).toList();
  }

  /// Items that have exhausted all retry attempts and need manual recovery.
  static Future<List<Map<String, dynamic>>> getStuckItems({
    int maxRetries = 5,
  }) async {
    final db = await _db;
    return db.query(
      'sync_queue',
      where: 'is_synced = 0 AND retry_count >= ?',
      whereArgs: [maxRetries],
      orderBy: 'created_at ASC',
    );
  }

  /// زيادة عداد المحاولات لعنصر في قائمة الانتظار.
  static Future<void> incrementRetry(int queueId) async {
    final db = await _db;
    await db.rawUpdate(
      'UPDATE sync_queue SET retry_count = retry_count + 1, last_attempt = ? WHERE id = ?',
      [DateTime.now().toIso8601String(), queueId],
    );
  }

  /// تعليم عنصر كمتزامن بناءً على entity + entity_id (بدون الحاجة لمعرّف قائمة الانتظار).
  static Future<void> markSyncedByEntityId(
    String entity,
    String entityId, {
    String? serverId,
  }) async {
    final db = await _db;
    await db.update(
      'sync_queue',
      {
        'is_synced': 1,
        'synced_at': DateTime.now().toIso8601String(),
        'server_id': ?serverId,
      },
      where: 'entity = ? AND entity_id = ? AND is_synced = 0',
      whereArgs: [entity, entityId],
    );
  }

  /// Finds the local entity_id for a given server_id in the sync queue.
  /// Used by merge logic to avoid creating duplicate rows for POS orders that
  /// were pushed to the server and received back a different server UUID.
  static Future<String?> getLocalIdByServerId(
    String entity,
    String serverId,
  ) async {
    final db = await _db;
    final rows = await db.query(
      'sync_queue',
      columns: ['local_id'],
      where: 'entity = ? AND server_id = ?',
      whereArgs: [entity, serverId],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['local_id'] as String?;
  }

  /// Returns the server_id for a given local_id in the sync queue.
  /// Used to get the server-assigned UUID before calling API endpoints that
  /// require it (e.g. markOrderPaid) — POS orders are stored locally with a
  /// UUID that differs from the server-assigned one.
  static Future<String?> getServerIdForLocalId(
    String entity,
    String localId,
  ) async {
    final db = await _db;
    final rows = await db.query(
      'sync_queue',
      columns: ['server_id'],
      where: 'entity = ? AND local_id = ? AND server_id IS NOT NULL',
      whereArgs: [entity, localId],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['server_id'] as String?;
  }

  /// Updates the stored data of an unsynced INSERT entry so it carries the
  /// payment information when it is eventually pushed.  Called when
  /// markOrderPaid fails (e.g. server unreachable) and the order hasn't been
  /// synced yet — the INSERT push will then create the order as already paid.
  static Future<void> updateQueueAsPaid(
    String localId,
    String paymentMethod,
  ) async {
    final db = await _db;
    final rows = await db.query(
      'sync_queue',
      where:
          "entity = 'orders' AND local_id = ? AND sync_action = 'INSERT' AND is_synced = 0",
      whereArgs: [localId],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return;
    final existing = rows.first;
    Map<String, dynamic> data = {};
    try {
      data = jsonDecode(existing['data'] as String) as Map<String, dynamic>;
    } catch (e) {
      Log.w('LocalDatabase', 'updateQueueAsPaid failed', e);
    }
    data['isPaid'] = true;
    data['status'] = 'COMPLETED';
    data['paymentMethod'] = paymentMethod;
    await db.update(
      'sync_queue',
      {
        'data': jsonEncode(data),
        'last_modified': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [existing['id']],
    );
    Log.d(
      'LocalDatabase',
      'LocalDatabase: updated INSERT queue to paid for order $localId',
    );
  }

  /// Count of pending items (useful for UI badge).
  static Future<int> pendingCount() async {
    final db = await _db;
    final result = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM sync_queue WHERE is_synced = 0',
    );
    return (result.first['cnt'] as int?) ?? 0;
  }

  // ─── Sync Metadata ─────────────────────────────────────────

  /// Last time [entity] was successfully pulled from server.
  static Future<DateTime?> getLastSync(String entity) =>
      OfflineDatabaseService.getLastSync(entity);

  /// Update the last-sync timestamp for [entity].
  static Future<void> updateLastSync(String entity) =>
      OfflineDatabaseService.updateLastSync(entity);

  // ─── Conflict Log ──────────────────────────────────────────

  static Future<void> logConflict({
    required String entity,
    required String localId,
    String? serverId,
    required Map<String, dynamic> localData,
    required Map<String, dynamic> serverData,
  }) async {
    final db = await _db;
    await db.insert('sync_conflicts', {
      'entity': entity,
      'local_id': localId,
      'server_id': serverId,
      'local_data': jsonEncode(localData),
      'server_data': jsonEncode(serverData),
      'created_at': DateTime.now().toIso8601String(),
    });
    Log.d(
      'LocalDatabase',
      'Conflict logged: $entity localId=$localId serverId=$serverId',
    );
  }

  // ─── Generic CRUD (with sync tracking) ────────────────────

  /// Save an order to the local DB and enqueue it for sync.
  static Future<String> saveOrderAndEnqueue(
    Map<String, dynamic> orderData,
  ) async {
    final id = await OfflineDatabaseService.saveOrder(orderData);
    await enqueue(
      entity: 'orders',
      entityId: id,
      action: 'INSERT',
      data: orderData,
    );
    return id;
  }

  /// Update an order status locally and enqueue the change.
  static Future<void> updateOrderStatusAndEnqueue(
    String orderId,
    String status, {
    String? serverId,
  }) async {
    await OfflineDatabaseService.updateOrderStatus(orderId, status);
    await enqueue(
      entity: 'orders',
      entityId: orderId,
      action: 'UPDATE',
      data: {'status': status},
      serverId: serverId,
    );
  }

  /// Mark an order as paid locally and enqueue the change.
  static Future<void> payOrderAndEnqueue(
    String orderId,
    String paymentMethod, {
    String? serverId,
  }) async {
    await OfflineDatabaseService.updateOrderPayment(orderId, true);
    await enqueue(
      entity: 'orders',
      entityId: orderId,
      action: 'UPDATE',
      data: {'isPaid': true, 'paymentMethod': paymentMethod},
      serverId: serverId,
    );
  }

  // ─── Branch Orders (main branch receives from all branches) ────────────────

  /// Upsert an order received from another branch via Socket.io.
  static Future<void> insertBranchOrder(Map<String, dynamic> order) async {
    final db = await _db;

    dynamic itemsField = order['items'];
    final String itemsJson = itemsField is String
        ? itemsField
        : jsonEncode(itemsField ?? []);

    final row = <String, dynamic>{
      'id':
          order['id'] ??
          order['orderId'] ??
          'unknown_${DateTime.now().millisecondsSinceEpoch}',
      'order_number': order['orderNumber'],
      'source_branch_id': order['sourceBranchId'] ?? order['branchId'],
      'source_branch_name': order['sourceBranchName'] ?? order['branchName'],
      'customer_name': order['customerName'],
      'customer_phone': order['customerPhone'],
      'delivery_address': order['deliveryAddress'],
      'items': itemsJson,
      'subtotal': (order['subtotal'] as num?)?.toDouble() ?? 0.0,
      'delivery_fee': (order['deliveryFee'] as num?)?.toDouble() ?? 0.0,
      'total': (order['total'] as num?)?.toDouble() ?? 0.0,
      'order_type': order['type'] ?? order['orderType'],
      'status': order['status'] ?? 'pending',
      'payment_status': (order['isPaid'] == true) ? 'paid' : 'unpaid',
      'is_from_web': (order['isFromWeb'] == true || order['source'] == 'WEB')
          ? 1
          : 0,
      'created_at':
          order['createdAt']?.toString() ?? DateTime.now().toIso8601String(),
      'cashier_id': order['createdById'],
      'cashier_name': order['cashierName'],
    };

    final inserted = await db.insert(
      'branch_orders',
      row,
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    if (inserted > 0) {
      Log.d(
        'LocalDatabase',
        '✅ Branch order stored: ${row['order_number']} from ${row['source_branch_id']}',
      );
    } else {
      Log.d(
        'LocalDatabase',
        'ℹ️ Branch order already exists (dedup): ${row['order_number']}',
      );
    }
  }

  /// Query branch orders, optionally filtering by branch or status.
  static Future<List<Map<String, dynamic>>> getBranchOrders({
    String? sourceBranchId,
    String? status,
    int limit = 500,
  }) async {
    final db = await _db;

    // Base filter always excludes soft-deleted rows.
    String where = '(is_deleted IS NULL OR is_deleted = 0)';
    final args = <Object?>[];

    if (sourceBranchId != null) {
      where += ' AND source_branch_id = ?';
      args.add(sourceBranchId);
    }
    if (status != null) {
      where += ' AND status = ?';
      args.add(status);
    }

    return db.query(
      'branch_orders',
      where: where,
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'created_at DESC',
      limit: limit,
    );
  }

  /// Soft-delete a branch order and cancel its sync queue entry.
  static Future<void> deleteBranchOrder(String orderId) async {
    final db = await _db;
    await db.update(
      'branch_orders',
      {'is_deleted': 1, 'updated_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [orderId],
    );
  }

  /// Update the status of a branch order (e.g., accepted, completed, cancelled).
  static Future<void> updateBranchOrderStatus(
    String orderId,
    String status,
  ) async {
    final db = await _db;
    final update = <String, dynamic>{'status': status};
    if (status == 'accepted') {
      update['accepted_at'] = DateTime.now().toIso8601String();
    }
    if (status == 'completed') {
      update['completed_at'] = DateTime.now().toIso8601String();
    }
    await db.update(
      'branch_orders',
      update,
      where: 'id = ?',
      whereArgs: [orderId],
    );
  }

  /// Count of branch orders by status (useful for UI badge).
  static Future<int> branchOrdersCount({String? status}) async {
    final db = await _db;
    final where = status != null ? 'WHERE status = ?' : '';
    final args = status != null ? [status] : null;
    final result = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM branch_orders $where',
      args,
    );
    return (result.first['cnt'] as int?) ?? 0;
  }

  /// Aggregate read for the admin "الكل" view: returns orders from ALL branches
  /// as a normalized list that `Order.fromJson` can consume.
  ///
  /// Sources merged (deduped by order id):
  ///   1. The admin's own branch → `order` table (OfflineDatabaseService).
  ///   2. Other branches pulled via the buffer → `branch_orders` table.
  static Future<List<Map<String, dynamic>>> getAllBranchesOrdersNormalized({
    String? ownBranchId,
  }) async {
    final db = await _db;
    final byId = <String, Map<String, dynamic>>{};

    // ── Source 1: admin's own orders (order table) ──────────────────────────
    if (ownBranchId != null && ownBranchId.isNotEmpty) {
      try {
        final own = await OfflineDatabaseService.getAllOrders(ownBranchId);
        for (final o in own) {
          final id = o['id']?.toString() ?? '';
          if (id.isNotEmpty) byId[id] = Map<String, dynamic>.from(o);
        }
      } catch (e) {
        Log.w('LocalDatabase', 'branchOrdersCount failed', e);
      }
    }

    // ── Source 2: other branches (branch_orders table) ──────────────────────
    final branchRows = await db.query(
      'branch_orders',
      where: '(is_deleted IS NULL OR is_deleted = 0)',
      orderBy: 'created_at DESC',
    );
    for (final row in branchRows) {
      final id = row['id']?.toString() ?? '';
      if (id.isEmpty || byId.containsKey(id)) continue;

      // Parse the items JSON string into a list.
      List<dynamic> items = const [];
      final rawItems = row['items'];
      if (rawItems is String && rawItems.isNotEmpty) {
        try {
          items = jsonDecode(rawItems) as List<dynamic>;
        } catch (e) {
          Log.w('LocalDatabase', 'branchOrdersCount failed', e);
        }
      } else if (rawItems is List) {
        items = rawItems;
      }

      final paymentStatus = (row['payment_status'] as String? ?? '')
          .toLowerCase();

      byId[id] = {
        'id': id,
        'branch_id': row['source_branch_id'],
        'order_number': row['order_number'],
        'type': row['order_type'],
        'status': row['status'],
        'customer_name': row['customer_name'],
        'customer_phone': row['customer_phone'],
        'delivery_address': row['delivery_address'],
        'delivery_fee': row['delivery_fee'] ?? 0,
        'subtotal': row['subtotal'] ?? 0,
        'total': row['total'] ?? 0,
        'is_paid': paymentStatus == 'paid' ? 1 : 0,
        'table_number': row['table_number'],
        'cashier_name': row['cashier_name'],
        'created_at': row['created_at'],
        'updated_at': row['updated_at'],
        'completed_at': row['completed_at'],
        'source': (row['is_from_web'] as int? ?? 0) == 1 ? 'WEB' : 'POS',
        'items': items,
      };
    }

    final merged = byId.values.toList();
    merged.sort((a, b) {
      final da = a['created_at']?.toString() ?? '';
      final dbb = b['created_at']?.toString() ?? '';
      return dbb.compareTo(da); // newest first
    });
    return merged;
  }

  // ─── Restaurant resolver ──────────────────────────────────────────────────

  /// Resolves the active restaurant's UUID from local SQLite.
  /// First tries the slug preference; falls back to the first restaurant row
  /// (works for the standalone single-restaurant architecture).
  static Future<String?> resolveRestaurantId() async {
    final slug = await OfflineDatabaseService.getPreference(
      'last_restaurant_slug',
    );
    if (slug != null) {
      final restaurant = await OfflineDatabaseService.getRestaurant(slug);
      if (restaurant != null) return restaurant['id'] as String?;
    }
    // Fallback: return first restaurant (standalone single-restaurant mode)
    final db = await _db;
    final rows = await db.query('restaurant', limit: 1);
    return rows.isNotEmpty ? rows.first['id'] as String? : null;
  }

  /// Returns a restaurant id that is guaranteed to exist in the local
  /// `restaurant` table.  Orders reference this table with a foreign key, so
  /// a first-run/offline cashier must never use a branch id that has not yet
  /// been accompanied by its synced restaurant record.
  static Future<String> ensureOrderRestaurantId(String fallbackId) async {
    final existing = await resolveRestaurantId();
    if (existing != null && existing.isNotEmpty) return existing;

    final db = await _db;
    final id = fallbackId.isNotEmpty ? fallbackId : 'local-restaurant';
    await db.insert('restaurant', {
      'id': id,
      'slug': 'local-$id',
      'name': 'Local Restaurant',
      'name_ar': 'المطعم المحلي',
      'is_active': 1,
      'accepting_web_orders': 0,
      'current_serial_number': 0,
      'last_synced': DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    return id;
  }

  // ─── Restaurant profile (local-first) ────────────────────────────────────

  /// Returns the local restaurant profile — the row resolved via
  /// [resolveRestaurantId] (the real synced restaurant, when one exists),
  /// falling back to whatever row happens to exist (e.g. a fresh install's
  /// default-seed row before any server sync has happened).
  static Future<Map<String, dynamic>?> getRestaurantProfile() async {
    final db = await _db;
    final id = await resolveRestaurantId();
    if (id != null) {
      final rows = await db.query(
        'restaurant',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isNotEmpty) return Map<String, dynamic>.from(rows.first);
    }
    final rows = await db.query('restaurant', limit: 1);
    return rows.isNotEmpty ? Map<String, dynamic>.from(rows.first) : null;
  }

  /// Saves/updates the local restaurant profile.
  /// Creates the row if it doesn't exist.
  static Future<void> saveRestaurantProfile({
    required String id,
    required String nameAr,
    String? nameEn,
    String? logoBase64,
    String? phoneNumbers,
  }) async {
    final db = await _db;
    await db.insert('restaurant', {
      'id': id,
      'slug': 'local',
      'name': nameEn ?? nameAr,
      'name_ar': nameAr,
      'name_en': nameEn,
      'logo_base64': logoBase64,
      'phone_numbers': phoneNumbers,
      'is_active': 1,
      'accepting_web_orders': 0,
      'current_serial_number': 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await OfflineDatabaseService.savePreference(
      'last_restaurant_slug',
      'local',
    );
  }

  /// Updates only the profile fields that are passed (non-null).
  static Future<void> updateRestaurantProfile({
    String? nameAr,
    String? nameEn,
    String? slug,
    String? logoBase64,
    bool clearLogo = false,
    String? phoneNumbers,
  }) async {
    final db = await _db;
    final fields = <String, dynamic>{};
    if (nameAr != null) {
      fields['name_ar'] = nameAr;
      fields['name'] = nameEn ?? nameAr;
    }
    if (nameEn != null) fields['name_en'] = nameEn;
    if (slug != null) fields['slug'] = slug;
    if (logoBase64 != null) fields['logo_base64'] = logoBase64;
    if (clearLogo) fields['logo_base64'] = null;
    if (phoneNumbers != null) fields['phone_numbers'] = phoneNumbers;
    if (fields.isEmpty) return;

    // Target the real synced restaurant row, not just "whichever row is
    // first" — a fresh install seeds a throwaway `slug = 'default'` row
    // (see ensureDefaultUsers) that lingers alongside the real one synced
    // from the server. Picking the wrong row here, or leaving the stale
    // seed row in place, causes a UNIQUE constraint violation on `slug`
    // the moment both rows are set to (or already hold) the same slug.
    String? id = await resolveRestaurantId();
    final allRows = await db.query('restaurant', columns: ['id']);
    if (allRows.isEmpty) return;
    id ??= allRows.first['id'] as String;

    // If the new slug already belongs to a *different* row (typically the
    // stale seed row), free it up first rather than deleting that row
    // outright — other rows (users, branches) may still carry its id as
    // their restaurant_id, and this DB doesn't enforce/cascade FKs.
    if (slug != null) {
      final staleSlug = 'stale-${DateTime.now().millisecondsSinceEpoch}';
      await db.update(
        'restaurant',
        {'slug': staleSlug},
        where: 'slug = ? AND id != ?',
        whereArgs: [slug, id],
      );
    }

    await db.update('restaurant', fields, where: 'id = ?', whereArgs: [id]);
  }

  // ─── Branch management (local CRUD) ──────────────────────────────────────

  /// Returns all branches, sorted: main first, then by name.
  static Future<List<Map<String, dynamic>>> getLocalBranches({
    String? restaurantId,
  }) async {
    final db = await _db;
    if (restaurantId != null) {
      return db.query(
        'branch',
        where: 'restaurant_id = ?',
        whereArgs: [restaurantId],
        orderBy: 'is_main DESC, name ASC',
      );
    }
    return db.query('branch', orderBy: 'is_main DESC, name ASC');
  }

  /// Creates or updates a branch.
  static Future<void> saveBranchLocal(Map<String, dynamic> data) async {
    final db = await _db;
    await db.insert(
      'branch',
      data,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Deletes a branch by id.
  static Future<void> deleteBranchLocal(String id) async {
    final db = await _db;
    await db.delete('branch', where: 'id = ?', whereArgs: [id]);
  }

  // ─── User management (local CRUD) ────────────────────────────────────────

  /// Creates a new user in local SQLite with a bcrypt-hashed PIN.
  static Future<void> createLocalUser({
    required String id,
    required String name,
    required String role,
    required String pin,
    String? branchId,
    String? phone,
    String restaurantId = '',
  }) async {
    final hashedPin = BCrypt.hashpw(pin, BCrypt.gensalt());
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.insert('"user"', {
      'id': id,
      'restaurant_id': restaurantId,
      'name': name,
      'username': name.toLowerCase().replaceAll(' ', '_'),
      'pin': hashedPin,
      'role': role,
      'is_active': 1,
      'branch_id': branchId,
      'phone': phone ?? '',
      'last_modified': now,
      'is_synced': 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Updates a user's PIN in local SQLite (hashes it with bcrypt).
  static Future<void> updateLocalUserPin(String userId, String newPin) async {
    final hashedPin = BCrypt.hashpw(newPin, BCrypt.gensalt());
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(
      '"user"',
      {'pin': hashedPin, 'last_modified': now, 'is_synced': 0},
      where: 'id = ?',
      whereArgs: [userId],
    );
  }

  /// Updates user fields (name, role, phone, branch_id, is_active).
  static Future<void> updateLocalUserData(
    String id,
    Map<String, dynamic> fields,
  ) async {
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(
      '"user"',
      {...fields, 'last_modified': now, 'is_synced': 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ─── Users (offline-first) ────────────────────────────────────────────────

  /// Returns all users for [restaurantId] from local SQLite, sorted by name.
  static Future<List<Map<String, dynamic>>> getLocalUsers(
    String restaurantId,
  ) async {
    final db = await _db;
    return db.query(
      '"user"',
      where: 'restaurant_id = ?',
      whereArgs: [restaurantId],
      orderBy: 'name ASC',
    );
  }

  /// Upserts a single user into local SQLite (used after create/update via API).
  static Future<void> saveUser(
    Map<String, dynamic> user,
    String restaurantId,
  ) async {
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.insert('"user"', {
      'id': user['id'],
      'restaurant_id': restaurantId,
      'name': user['name'],
      'username': user['username'],
      'pin': user['pin'],
      'role': user['role'],
      'is_active': user['isActive'] == true ? 1 : 0,
      'branch_id': user['branchId'],
      'phone': user['phone'],
      'last_modified': now,
      'is_synced': 1,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Soft-deactivates a user (sets is_active = 0).
  static Future<void> deactivateLocalUser(String id) async {
    final db = await _db;
    await db.update(
      '"user"',
      {'is_active': 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Hard-deletes a user from local SQLite by [id].
  static Future<void> deleteLocalUser(String id) async {
    final db = await _db;
    await db.delete('"user"', where: 'id = ?', whereArgs: [id]);
  }

  /// Hard-deletes ALL users from the local "user" table.
  /// Used before a full server sync to remove stale/deleted users.
  /// Clears all operational/cache data from local DB but preserves:
  /// restaurant, user, printer, local_users, current_session tables.
  static Future<void> clearAllOperationalData() async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.delete('order_item_extra');
      await txn.delete('order_item');
      await txn.delete('cashier_shifts');
      await txn.delete('branch_orders');
      await txn.delete('"order"');
      await txn.delete('customer_address');
      await txn.delete('customer');
      await txn.delete('area');
      await txn.delete('driver');
      await txn.delete('global_extra');
      await txn.delete('product_extra_relation');
      await txn.delete('product_size');
      await txn.delete('product');
      await txn.delete('category');
      await txn.delete('branch');
      await txn.delete('sync_queue');
      await txn.delete('sync_conflicts');
      await txn.delete('local_serial_counter');
      await txn.delete('web_order_counter');
      await txn.delete('shift_order_counter');
      await txn.delete('expenses');
      // reset auto-increment for sync_queue
      await txn.execute("DELETE FROM sqlite_sequence WHERE name='sync_queue'");
    });
    Log.d('LocalDatabase', '🗑️ All operational data cleared from local cache');
  }

  static Future<void> clearAllUsers() async {
    final db = await _db;
    await db.delete('"user"');
  }

  /// Returns count of all users in the local `"user"` table.
  static Future<int> getLocalUsersCount() async {
    final db = await _db;
    final rows = await db.rawQuery('SELECT COUNT(*) as cnt FROM "user"');
    return (rows.first['cnt'] as int?) ?? 0;
  }

  /// Returns all user IDs from the local `"user"` table.
  static Future<Set<String>> getAllLocalUserIds() async {
    final db = await _db;
    final rows = await db.rawQuery('SELECT id FROM "user"');
    return rows.map((r) => r['id'] as String).toSet();
  }

  static bool _syncInProgress = false;

  /// Fetches all users (with pins) from the server and replaces the local
  /// cache so the same PIN works online and offline, and deleted users don't
  /// linger. Server is source of truth for a genuinely successful, non-empty
  /// response — but a failed call or an empty/null result (e.g. the server
  /// was reachable for the connectivity check but dropped mid-request) does
  /// NOT clear local data: losing every cached PIN is catastrophic (locks
  /// out every cashier/admin), while keeping a stale-but-present cache is
  /// merely inconvenient.
  static Future<void> syncUsersFromServer(
    dynamic api, {
    bool force = false,
  }) async {
    if (_syncInProgress) {
      Log.w(
        'LocalDatabase',
        'LocalDatabase: syncUsersFromServer — already in progress, skipping',
      );
      return;
    }
    _syncInProgress = true;
    try {
      final online = await ConnectivityService.isOnline();
      if (!online) {
        Log.d(
          'LocalDatabase',
          'LocalDatabase: syncUsersFromServer — server offline, keeping local cache',
        );
        _syncInProgress = false;
        return;
      }

      Log.d(
        'LocalDatabase',
        'LocalDatabase: syncUsersFromServer — fetching from server...',
      );
      final serverUsers =
          await api.getCashiersForOffline() as List<Map<String, dynamic>>?;
      Log.d(
        'LocalDatabase',
        'LocalDatabase: syncUsersFromServer — server returned ${serverUsers?.length ?? 0} users',
      );

      if (serverUsers == null || serverUsers.isEmpty) {
        Log.d(
          'LocalDatabase',
          'LocalDatabase: syncUsersFromServer — empty/null response, keeping local cache',
        );
        _syncInProgress = false;
        return;
      }

      final db = await _db;
      final now = DateTime.now().millisecondsSinceEpoch;
      final list = serverUsers;
      final restaurantId = await resolveRestaurantId() ?? '';
      await db.transaction((txn) async {
        await txn.delete('"user"');
        await txn.delete('local_users');
        Log.d(
          'LocalDatabase',
          'LocalDatabase: syncUsersFromServer — cleared all local users',
        );

        for (final u in list) {
          final id = u['id'] as String? ?? '';
          if (id.isEmpty) continue;
          final name = u['name'] as String? ?? '';
          final role = u['role'] as String? ?? 'CASHIER';
          final branchId = u['branchId'] as String?;
          final phone = u['phone'] as String?;
          final isActive = u['isActive'] == true ? 1 : 0;
          final pin = u['pin'] as String? ?? '';

          await txn.insert('"user"', {
            'id': id,
            'restaurant_id': restaurantId,
            'name': name,
            'username': '',
            'pin': pin,
            'role': role,
            'is_active': isActive,
            'branch_id': branchId,
            'phone': phone,
            'last_modified': now,
            'is_synced': 1,
          }, conflictAlgorithm: ConflictAlgorithm.replace);

          if (pin.isNotEmpty) {
            await txn.insert('local_users', {
              'id': id,
              'name': name,
              'role': role,
              'branch_id': branchId,
              'pin_hash': pin,
              'is_active': isActive,
              'cached_at': now,
              'server_validated_at': now,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
        }
      });
      Log.d(
        'LocalDatabase',
        'LocalDatabase: syncUsersFromServer — done, local now has ${list.length} users',
      );
    } catch (e) {
      Log.e('LocalDatabase', 'LocalDatabase: syncUsersFromServer error: $e');
    } finally {
      _syncInProgress = false;
    }
  }

  /// Returns all active users across all restaurants, sorted by role (admins first) then name.
  static Future<List<Map<String, dynamic>>> getActiveUsers() async {
    final db = await _db;
    return db.rawQuery('''
      SELECT * FROM "user"
      WHERE is_active = 1
      ORDER BY
        CASE WHEN UPPER(role) IN ('ADMIN','MANAGER') THEN 0 ELSE 1 END ASC,
        name ASC
    ''');
  }

  /// Returns count of active admin/manager users.
  static Future<int> countActiveAdmins() async {
    final db = await _db;
    final rows = await db.rawQuery('''
      SELECT COUNT(*) as cnt FROM "user"
      WHERE is_active = 1 AND UPPER(role) IN ('ADMIN','MANAGER')
    ''');
    return (rows.first['cnt'] as int?) ?? 0;
  }

  /// Creates default admin (PIN 1234) + cashier (PIN 0000) on first launch.
  ///
  /// Only runs when the "user" table is completely empty — i.e. fresh install
  /// with no server.  Inserts into both "user" and local_users tables so that
  /// [loginByPin] finds the users via either code path.  Also seeds a default
  /// restaurant + branch row so [_resolveBranchId] has something to return.
  ///
  /// Returns true when defaults were created (caller shows "change PIN" warning).
  static Future<bool> ensureDefaultUsers() async {
    try {
      final db = await _db;

      // Check how many users already exist
      final countRows = await db.rawQuery('SELECT COUNT(*) as cnt FROM "user"');
      final count = (countRows.first['cnt'] as int?) ?? 0;
      if (count > 0) {
        Log.w(
          'LocalDatabase',
          'LocalDatabase: ensureDefaultUsers — $count users exist, skip',
        );
        return false;
      }

      Log.d(
        'LocalDatabase',
        'LocalDatabase: ensureDefaultUsers — fresh install, creating defaults...',
      );

      // Hash PINs with bcrypt
      final adminHash = BCrypt.hashpw('1234', BCrypt.gensalt());
      final cashierHash = BCrypt.hashpw('0000', BCrypt.gensalt());

      const uuid = Uuid();
      final restaurantId = uuid.v4();
      final branchId = uuid.v4();
      final adminId = uuid.v4();
      final cashierId = uuid.v4();
      final now = DateTime.now().millisecondsSinceEpoch;

      await db.transaction((txn) async {
        // 1. Default restaurant (needed for restaurant_id FK + resolveRestaurantId)
        await txn.insert('restaurant', {
          'id': restaurantId,
          'slug': 'default',
          'name': 'المطعم',
          'name_ar': 'المطعم',
          'is_active': 1,
          'accepting_web_orders': 0,
          'current_serial_number': 0,
          'last_synced': DateTime.now().toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);

        // 2. Default branch (needed for _resolveBranchId admin fallback)
        await txn.insert('branch', {
          'id': branchId,
          'restaurant_id': restaurantId,
          'name': 'الفرع الرئيسي',
          'name_ar': 'الفرع الرئيسي',
          'slug': 'main',
          'is_main': 1,
          'is_active': 1,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);

        // 3a. Admin in "user" table
        await txn.insert('"user"', {
          'id': adminId,
          'restaurant_id': restaurantId,
          'name': 'الأدمن',
          'username': 'admin',
          'pin': adminHash,
          'role': 'ADMIN',
          'is_active': 1,
          'branch_id': branchId,
          'phone': '',
          'last_modified': now,
          'is_synced': 0,
        }, conflictAlgorithm: ConflictAlgorithm.replace);

        // 3b. Cashier in "user" table
        await txn.insert('"user"', {
          'id': cashierId,
          'restaurant_id': restaurantId,
          'name': 'كاشير',
          'username': 'cashier',
          'pin': cashierHash,
          'role': 'CASHIER',
          'is_active': 1,
          'branch_id': branchId,
          'phone': '',
          'last_modified': now,
          'is_synced': 0,
        }, conflictAlgorithm: ConflictAlgorithm.replace);

        // 4a. Admin in local_users cache (for loginByPin fallback path)
        await txn.insert('local_users', {
          'id': adminId,
          'name': 'الأدمن',
          'role': 'ADMIN',
          'branch_id': branchId,
          'pin_hash': adminHash,
          'is_active': 1,
          'cached_at': now,
          'server_validated_at': null,
        }, conflictAlgorithm: ConflictAlgorithm.replace);

        // 4b. Cashier in local_users cache
        await txn.insert('local_users', {
          'id': cashierId,
          'name': 'كاشير',
          'role': 'CASHIER',
          'branch_id': branchId,
          'pin_hash': cashierHash,
          'is_active': 1,
          'cached_at': now,
          'server_validated_at': null,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });

      Log.d(
        'LocalDatabase',
        'LocalDatabase: ensureDefaultUsers ✅ admin(1234) + cashier(0000) created',
      );
      return true; // signals caller to show "please change your PIN" warning
    } catch (e) {
      Log.e('LocalDatabase', 'LocalDatabase: ensureDefaultUsers error: $e');
      return false;
    }
  }

  /// Fetches all active users (with bcrypt hashes) from [baseUrl]/api/pos/users/for-offline
  /// using a direct no-auth HTTP GET — no JWT or API key required.
  ///
  /// Replaces both `"user"` and `local_users` tables entirely so the local cache
  /// is always an exact mirror of the server.  Returns `true` when at least one
  /// user was synced successfully.
  ///
  /// Call this on every app start before showing the login screen so freshly
  /// added or changed PINs are immediately available for offline login.
  static Future<bool> syncUsersFromServerDirect(String baseUrl) async {
    if (_syncInProgress) {
      Log.w(
        'LocalDatabase',
        'LocalDatabase: syncUsersFromServerDirect — already in progress, skipping',
      );
      return false;
    }
    _syncInProgress = true;
    try {
      final online = await ConnectivityService.isOnline();
      if (!online) {
        Log.d(
          'LocalDatabase',
          'LocalDatabase: syncUsersFromServerDirect — server offline, keeping local cache',
        );
        return false;
      }

      final url = Uri.parse('$baseUrl/api/pos/users/for-offline');
      Log.d(
        'LocalDatabase',
        'LocalDatabase: syncUsersFromServerDirect — GET $url',
      );

      final response = await http.get(url).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        Log.d(
          'LocalDatabase',
          'LocalDatabase: syncUsersFromServerDirect — HTTP ${response.statusCode}: ${response.body}',
        );
        return false;
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! List) {
        Log.d(
          'LocalDatabase',
          'LocalDatabase: syncUsersFromServerDirect — unexpected response type: ${decoded.runtimeType}',
        );
        return false;
      }

      final serverUsers = List<Map<String, dynamic>>.from(
        (decoded).map((e) => Map<String, dynamic>.from(e as Map)),
      );
      Log.d(
        'LocalDatabase',
        'LocalDatabase: syncUsersFromServerDirect — got ${serverUsers.length} users',
      );

      if (serverUsers.isEmpty) {
        Log.d(
          'LocalDatabase',
          'LocalDatabase: syncUsersFromServerDirect — server returned empty list, keeping local cache',
        );
        return false;
      }

      final db = await _db;
      final now = DateTime.now().millisecondsSinceEpoch;
      final restaurantId = await resolveRestaurantId() ?? '';

      await db.transaction((txn) async {
        await txn.delete('"user"');
        await txn.delete('local_users');

        for (final u in serverUsers) {
          final id = u['id'] as String? ?? '';
          if (id.isEmpty) continue;
          final name = u['name'] as String? ?? '';
          final role = u['role'] as String? ?? 'CASHIER';
          final branchId = u['branchId'] as String? ?? '';
          final phone = u['phone'] as String? ?? '';
          final isActive = u['isActive'] == true ? 1 : 0;
          final pin = u['pin'] as String? ?? '';

          await txn.insert('"user"', {
            'id': id,
            'restaurant_id': restaurantId,
            'name': name,
            'username': '',
            'pin': pin,
            'role': role,
            'is_active': isActive,
            'branch_id': branchId,
            'phone': phone,
            'last_modified': now,
            'is_synced': 1,
          }, conflictAlgorithm: ConflictAlgorithm.replace);

          if (pin.isNotEmpty) {
            await txn.insert('local_users', {
              'id': id,
              'name': name,
              'role': role,
              'branch_id': branchId,
              'pin_hash': pin,
              'is_active': isActive,
              'cached_at': now,
              'server_validated_at': now,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
        }
      });

      Log.d(
        'LocalDatabase',
        'LocalDatabase: syncUsersFromServerDirect — done, ${serverUsers.length} users written',
      );
      return true;
    } catch (e) {
      Log.e(
        'LocalDatabase',
        'LocalDatabase: syncUsersFromServerDirect error: $e',
      );
      return false;
    } finally {
      _syncInProgress = false;
    }
  }

  // ─── Catalog sync timestamps ─────────────────────────────────────────────

  static const _kCatalogSyncPrefix = 'catalog_last_sync_';

  /// Returns ms-since-epoch of the last successful catalog sync for [branchId].
  static Future<int?> getLastCatalogSync(String branchId) async {
    final v = await OfflineDatabaseService.getPreference(
      '$_kCatalogSyncPrefix$branchId',
    );
    return v != null ? int.tryParse(v) : null;
  }

  /// Records that a full catalog sync just completed for [branchId].
  static Future<void> saveLastCatalogSync(String branchId) async {
    await OfflineDatabaseService.savePreference(
      '$_kCatalogSyncPrefix$branchId',
      DateTime.now().millisecondsSinceEpoch.toString(),
    );
  }

  /// Returns true if no sync has happened or last sync was > [thresholdHours] ago.
  static Future<bool> isCatalogOutdated(
    String branchId, {
    int thresholdHours = 1,
  }) async {
    final last = await getLastCatalogSync(branchId);
    if (last == null) return true;
    final ageMs = DateTime.now().millisecondsSinceEpoch - last;
    return ageMs > thresholdHours * 60 * 60 * 1000;
  }

  // ─── Buffer sync: collect unsynced + mark synced ─────────────────────────

  /// Returns local orders not yet pushed to the server buffer (synced_at IS NULL),
  /// excluding soft-deleted rows. Capped at [limit].
  static Future<List<Map<String, dynamic>>> getUnsyncedOrders({
    int limit = 200,
  }) async {
    final db = await _db;
    final rows = await db.query(
      '"order"',
      where: '(synced_at IS NULL) AND (deleted IS NULL OR deleted = 0)',
      orderBy: 'created_at ASC',
      limit: limit,
    );
    // Enrich with items so the admin receives full orders.
    final result = <Map<String, dynamic>>[];
    for (final r in rows) {
      final map = Map<String, dynamic>.from(r);
      final orderId = map['id'] as String? ?? '';
      if (orderId.isNotEmpty) {
        final items = await db.query(
          'order_item',
          where: 'order_id = ?',
          whereArgs: [orderId],
        );
        map['items'] = items.map((e) => Map<String, dynamic>.from(e)).toList();
      }
      result.add(map);
    }
    return result;
  }

  /// Returns shifts not yet pushed (synced_at IS NULL).
  static Future<List<Map<String, dynamic>>> getUnsyncedShifts({
    int limit = 100,
  }) async {
    final db = await _db;
    final rows = await db.query(
      'cashier_shifts',
      where: 'synced_at IS NULL',
      orderBy: 'started_at ASC',
      limit: limit,
    );
    return rows.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  /// Returns expenses not yet pushed (synced_at IS NULL).
  static Future<List<Map<String, dynamic>>> getUnsyncedExpenses({
    int limit = 200,
  }) async {
    final db = await _db;
    final rows = await db.query(
      'expenses',
      where: 'synced_at IS NULL',
      orderBy: 'created_at ASC',
      limit: limit,
    );
    return rows.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  /// Marks the given order ids as pushed to the buffer.
  static Future<void> markOrdersSynced(List<String> ids) async {
    if (ids.isEmpty) return;
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    final ph = List.filled(ids.length, '?').join(',');
    await db.rawUpdate('UPDATE "order" SET synced_at = ? WHERE id IN ($ph)', [
      now,
      ...ids,
    ]);
  }

  static Future<void> markShiftsSynced(List<String> ids) async {
    if (ids.isEmpty) return;
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    final ph = List.filled(ids.length, '?').join(',');
    await db.rawUpdate(
      'UPDATE cashier_shifts SET synced_at = ? WHERE id IN ($ph)',
      [now, ...ids],
    );
  }

  static Future<void> markExpensesSynced(List<String> ids) async {
    if (ids.isEmpty) return;
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    final ph = List.filled(ids.length, '?').join(',');
    await db.rawUpdate('UPDATE expenses SET synced_at = ? WHERE id IN ($ph)', [
      now,
      ...ids,
    ]);
  }

  /// Total count of rows awaiting buffer push (orders + shifts + expenses).
  static Future<int> getUnsyncedCount() async {
    final db = await _db;
    final o = await db.rawQuery(
      'SELECT COUNT(*) c FROM "order" WHERE synced_at IS NULL AND (deleted IS NULL OR deleted = 0)',
    );
    final s = await db.rawQuery(
      'SELECT COUNT(*) c FROM cashier_shifts WHERE synced_at IS NULL',
    );
    final e = await db.rawQuery(
      'SELECT COUNT(*) c FROM expenses WHERE synced_at IS NULL',
    );
    return ((o.first['c'] as int?) ?? 0) +
        ((s.first['c'] as int?) ?? 0) +
        ((e.first['c'] as int?) ?? 0);
  }

  /// Saves an order pulled from the admin buffer into branch_orders.
  static Future<void> saveBranchOrderFromBuffer(
    Map<String, dynamic> order,
    String sourceBranchId,
  ) async {
    final db = await _db;
    await db.insert('branch_orders', {
      'id': order['id'],
      'order_number': order['order_number'] ?? order['orderNumber'],
      'source_branch_id': sourceBranchId,
      'customer_name': order['customer_name'] ?? order['customerName'],
      'customer_phone': order['customer_phone'] ?? order['customerPhone'],
      'items': order['items'] is String
          ? order['items']
          : jsonEncode(order['items'] ?? []),
      'subtotal': order['subtotal'] ?? 0,
      'delivery_fee': order['delivery_fee'] ?? order['deliveryFee'] ?? 0,
      'total': order['total'] ?? 0,
      'order_type': order['type'] ?? order['order_type'],
      'status': order['status'] ?? 'pending',
      'created_at': order['created_at'] ?? order['createdAt'],
      'updated_at': DateTime.now().toIso8601String(),
      'synced_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ─── local_users (server-synced cache) ──────────────────────────────────

  /// Upserts a user into the `local_users` cache from a server response.
  static Future<void> upsertLocalUser({
    required String id,
    required String name,
    required String role,
    required String branchId,
    required String pinHash,
    int? serverValidatedAt,
  }) async {
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.insert('local_users', {
      'id': id,
      'name': name,
      'role': role,
      'branch_id': branchId,
      'pin_hash': pinHash,
      'is_active': 1,
      'cached_at': now,
      'server_validated_at': serverValidatedAt ?? now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Returns a cached user row from `local_users` by id.
  static Future<Map<String, dynamic>?> getLocalUser(String id) async {
    final db = await _db;
    final rows = await db.query(
      'local_users',
      where: 'id = ? AND is_active = 1',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isNotEmpty ? Map<String, dynamic>.from(rows.first) : null;
  }

  /// Returns all cached active users for [branchId].
  static Future<List<Map<String, dynamic>>> getCachedUsersForBranch(
    String branchId,
  ) async {
    final db = await _db;
    return db.rawQuery(
      '''
      SELECT * FROM local_users
      WHERE branch_id = ? AND is_active = 1
      ORDER BY
        CASE WHEN UPPER(role) IN ('ADMIN','MANAGER') THEN 0 ELSE 1 END ASC,
        name ASC
    ''',
      [branchId],
    );
  }

  /// Marks a cached user as inactive (server says deleted/inactive).
  static Future<void> deactivateCachedUser(String id) async {
    final db = await _db;
    await db.update(
      'local_users',
      {'is_active': 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Hard-deletes a user from the local_users cache.
  static Future<void> deleteCachedUser(String id) async {
    final db = await _db;
    await db.delete('local_users', where: 'id = ?', whereArgs: [id]);
  }

  // ─── current_session (single-row SQLite session) ──────────────────────────

  static Future<void> saveCurrentSession({
    required String userId,
    required String userName,
    required String userRole,
    required String branchId,
  }) async {
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.insert('current_session', {
      'id': 1,
      'user_id': userId,
      'user_name': userName,
      'user_role': userRole,
      'branch_id': branchId,
      'started_at': now,
      'last_active_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<Map<String, dynamic>?> getCurrentSession() async {
    final db = await _db;
    final rows = await db.query('current_session', where: 'id = 1', limit: 1);
    return rows.isNotEmpty ? Map<String, dynamic>.from(rows.first) : null;
  }

  static Future<void> clearCurrentSession() async {
    final db = await _db;
    await db.delete('current_session', where: 'id = 1');
  }

  static Future<void> touchSession() async {
    final db = await _db;
    await db.update('current_session', {
      'last_active_at': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = 1');
  }

  // ─── Areas / Customers / Drivers / Extras (offline-first reads) ──────────

  static Future<List<Map<String, dynamic>>> getLocalAreas(
    String restaurantId,
  ) async {
    final db = await _db;
    return db.query(
      'area',
      where: 'restaurant_id = ?',
      whereArgs: [restaurantId],
      orderBy: 'name_ar ASC',
    );
  }

  static Future<List<Map<String, dynamic>>> getLocalCustomers(
    String restaurantId,
  ) async {
    final db = await _db;
    return db.query(
      'customer',
      where: 'restaurant_id = ?',
      whereArgs: [restaurantId],
      orderBy: 'name ASC',
    );
  }

  static Future<List<Map<String, dynamic>>> getLocalDrivers(
    String restaurantId,
  ) async {
    final db = await _db;
    return db.query(
      'driver',
      where: 'restaurant_id = ?',
      whereArgs: [restaurantId],
      orderBy: 'name ASC',
    );
  }

  static Future<List<Map<String, dynamic>>> getLocalGlobalExtras(
    String restaurantId,
  ) async {
    final db = await _db;
    return db.query(
      'global_extra',
      where: 'restaurant_id = ?',
      whereArgs: [restaurantId],
      orderBy: 'name_ar ASC',
    );
  }

  // ─── Reports (offline-only, no API) ───────────────────────────────────────

  static String _startOf(DateTime d) =>
      '${d.toIso8601String().split('T')[0]}T00:00:00.000';
  static String _endOf(DateTime d) =>
      '${d.toIso8601String().split('T')[0]}T23:59:59.999';

  /// All non-deleted orders for [restaurantId] within the date window.
  /// Deduplicates by order_number (keeps highest last_modified) — mirrors
  /// OrdersProvider.loadLocalOrders so reports match the All Orders screen.
  static Future<List<Map<String, dynamic>>> getOrdersByDateRange(
    String restaurantId,
    DateTime startDate,
    DateTime endDate, {
    bool allBranches = false,
  }) async {
    final db = await _db;
    final raw = await db.query(
      '"order"',
      where: allBranches
          ? 'created_at >= ? AND created_at <= ? AND (deleted IS NULL OR deleted = 0)'
          : 'restaurant_id = ? AND created_at >= ? AND created_at <= ? '
                'AND (deleted IS NULL OR deleted = 0)',
      whereArgs: allBranches
          ? [_startOf(startDate), _endOf(endDate)]
          : [restaurantId, _startOf(startDate), _endOf(endDate)],
      orderBy: 'created_at ASC',
    );
    // Deduplicate: same order_number → keep row with highest last_modified.
    // Rows with no order_number are kept as-is (unique by id).
    final seen = <String, Map<String, dynamic>>{};
    for (final row in raw) {
      final num = (row['order_number'] as String?)?.trim() ?? '';
      final key = num.isNotEmpty ? 'num_$num' : 'id_${row['id']}';
      if (!seen.containsKey(key)) {
        seen[key] = row;
      } else {
        final existingTs = seen[key]!['last_modified'] as int? ?? 0;
        final newTs = row['last_modified'] as int? ?? 0;
        if (newTs > existingTs) seen[key] = row;
      }
    }

    // In aggregate mode, also include cross-branch orders from branch_orders.
    if (allBranches) {
      final branchRows = await db.rawQuery(
        '''
        SELECT id, order_number, total, subtotal, delivery_fee, status,
               payment_status, order_type, created_at
        FROM   branch_orders
        WHERE  (is_deleted IS NULL OR is_deleted = 0)
          AND  created_at >= ?
          AND  created_at <= ?
      ''',
        [_startOf(startDate), _endOf(endDate)],
      );
      for (final row in branchRows) {
        final id = row['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        final num = (row['order_number'] as String?)?.trim() ?? '';
        // Skip if this order_number already came from the order table.
        if (num.isNotEmpty && seen.containsKey('num_$num')) continue;
        final paid =
            (row['payment_status'] as String? ?? '').toLowerCase() == 'paid';
        seen['id_$id'] = {
          'id': id,
          'order_number': row['order_number'],
          'total': row['total'] ?? 0,
          'subtotal': row['subtotal'] ?? 0,
          'delivery_fee': row['delivery_fee'] ?? 0,
          'status': row['status'],
          'is_paid': paid ? 1 : 0,
          'type': row['order_type'],
          'created_at': row['created_at'],
        };
      }
    }

    return seen.values.toList()..sort(
      (a, b) => ((a['created_at'] as String?) ?? '').compareTo(
        (b['created_at'] as String?) ?? '',
      ),
    );
  }

  /// Dashboard: summary cards + hourly/daily breakdown + type/status tables.
  static Future<Map<String, dynamic>> getReportsDashboard(
    String restaurantId,
    DateTime startDate,
    DateTime endDate, {
    bool allBranches = false,
  }) async {
    final orders = await getOrdersByDateRange(
      restaurantId,
      startDate,
      endDate,
      allBranches: allBranches,
    );

    int totalOrders = 0;
    int revenueOrderCount = 0;
    double totalRevenue = 0,
        totalPaid = 0,
        totalUnpaid = 0,
        totalDeliveryFees = 0;
    final hourlyMap = <String, double>{};
    final dailyMap = <String, double>{};
    final typeCount = <String, int>{};
    final statusInfo = <String, Map<String, dynamic>>{};

    for (final o in orders) {
      final total = (o['total'] as num?)?.toDouble() ?? 0;
      final status = (o['status'] as String? ?? 'غير معروف').toUpperCase();
      final isCancelled = status == 'CANCELLED' || status == 'REJECTED';

      final deliveryFee = (o['delivery_fee'] as num?)?.toDouble() ?? 0;
      totalOrders++;

      // CANCELLED/REJECTED orders don't contribute to revenue or paid/unpaid totals.
      if (!isCancelled) {
        revenueOrderCount++;
        totalDeliveryFees += deliveryFee;
        totalRevenue += total;
        // COMPLETED orders are considered paid even if is_paid flag is stale.
        final isPaid = (o['is_paid'] as int?) == 1 || status == 'COMPLETED';
        if (isPaid) {
          totalPaid += total;
        } else {
          totalUnpaid += total;
        }

        final raw = o['created_at'] as String? ?? '';
        final hour = raw.length >= 13 ? raw.substring(11, 13) : '00';
        final date = raw.length >= 10 ? raw.substring(0, 10) : '';
        hourlyMap[hour] = (hourlyMap[hour] ?? 0) + total;
        dailyMap[date] = (dailyMap[date] ?? 0) + total;
      }

      final type = (o['type'] as String? ?? 'غير معروف').toUpperCase();
      typeCount[type] = (typeCount[type] ?? 0) + 1;
      statusInfo.putIfAbsent(status, () => {'count': 0, 'total': 0.0});
      statusInfo[status]!['count'] = (statusInfo[status]!['count'] as int) + 1;
      statusInfo[status]!['total'] =
          (statusInfo[status]!['total'] as double) + total;
    }

    final hourlySales = (hourlyMap.keys.toList()..sort())
        .map((h) => {'hour': h, 'revenue': hourlyMap[h]})
        .toList();

    final dailySales = (dailyMap.keys.toList()..sort())
        .map((d) => {'date': d, 'revenue': dailyMap[d]})
        .toList();

    final ordersByType = typeCount.entries
        .map((e) => {'type': e.key, '_count': e.value})
        .toList();

    final ordersByStatus = statusInfo.entries
        .map(
          (e) => {
            'status': e.key,
            '_count': e.value['count'],
            '_sum': {'total': e.value['total']},
          },
        )
        .toList();

    return {
      'summary': {
        'totalOrders': totalOrders,
        'totalRevenue': totalRevenue,
        'totalPaid': totalPaid,
        'totalUnpaid': totalUnpaid,
        'totalDeliveryFees': totalDeliveryFees,
        'avgOrderValue': revenueOrderCount > 0
            ? totalRevenue / revenueOrderCount
            : 0.0,
      },
      'hourlySales': hourlySales,
      'dailySales': dailySales,
      'ordersByType': ordersByType,
      'ordersByStatus': ordersByStatus,
    };
  }

  /// Product sales: quantity sold + revenue per product name, sorted by qty.
  ///
  /// Merges two sources:
  /// 1. `order_item JOIN "order"` — POS-created and server-synced orders whose
  ///    items are stored in the normalised `order_item` table.
  /// 2. `branch_orders.items` JSON — cross-branch orders that arrived via
  ///    socket and whose items are stored as a JSON string in `branch_orders`.
  static Future<Map<String, dynamic>> getReportsProducts(
    String restaurantId,
    DateTime startDate,
    DateTime endDate, {
    bool allBranches = false,
  }) async {
    final db = await _db;

    // ── Source 1: order_item joined with the normalised order table ──────────
    final itemRows = await db.rawQuery(
      '''
      SELECT oi.product_name,
             SUM(oi.quantity)    AS total_qty,
             SUM(oi.total_price) AS total_price
      FROM   order_item oi
      JOIN   "order" o ON o.id = oi.order_id
      WHERE  ${allBranches ? '1 = 1' : 'o.restaurant_id = ?'}
        AND  o.created_at   >= ?
        AND  o.created_at   <= ?
        AND  (o.deleted IS NULL OR o.deleted = 0)
        AND  UPPER(o.status) NOT IN ('CANCELLED', 'REJECTED')
        AND  (
          o.order_number IS NULL OR TRIM(o.order_number) = ''
          OR NOT EXISTS (
            SELECT 1 FROM "order" o2
            WHERE  o2.restaurant_id = o.restaurant_id
              AND  o2.order_number  = o.order_number
              AND  (o2.deleted IS NULL OR o2.deleted = 0)
              AND  (o2.last_modified > o.last_modified
                    OR (o2.last_modified = o.last_modified AND o2.id > o.id))
          )
        )
      GROUP  BY oi.product_name
      ORDER  BY total_qty DESC
    ''',
      [if (!allBranches) restaurantId, _startOf(startDate), _endOf(endDate)],
    );

    // Accumulate into a map keyed by product name.
    final Map<String, _ProductAgg> agg = {};

    for (final r in itemRows) {
      final name = (r['product_name'] as String?)?.trim() ?? '';
      if (name.isEmpty) continue;
      final qty = (r['total_qty'] as num?)?.toInt() ?? 0;
      final price = (r['total_price'] as num?)?.toDouble() ?? 0.0;
      agg[name] = _ProductAgg(
        qty: (agg[name]?.qty ?? 0) + qty,
        price: (agg[name]?.price ?? 0) + price,
      );
    }

    // ── Source 2: branch_orders.items JSON (cross-branch socket orders) ──────
    // branch_orders.created_at is stored as an ISO-8601 string, so we use the
    // same _startOf / _endOf helpers used for the "order" table query.
    try {
      final branchOrders = await db.rawQuery(
        '''
        SELECT items, status, created_at
        FROM   branch_orders
        WHERE  ${allBranches ? '1 = 1' : '(source_branch_id = ? OR source_branch_id IS NULL)'}
          AND  (is_deleted IS NULL OR is_deleted = 0)
          AND  UPPER(COALESCE(status, '')) NOT IN ('CANCELLED', 'REJECTED')
          AND  created_at >= ?
          AND  created_at <= ?
      ''',
        [if (!allBranches) restaurantId, _startOf(startDate), _endOf(endDate)],
      );

      for (final row in branchOrders) {
        final rawItems = row['items'];
        if (rawItems == null) continue;

        List<dynamic> items = const [];
        if (rawItems is String && rawItems.isNotEmpty) {
          try {
            final decoded = jsonDecode(rawItems);
            if (decoded is List) items = decoded;
          } catch (e) {
            Log.w('LocalDatabase', 'UPPER failed', e);
          }
        } else if (rawItems is List) {
          items = rawItems;
        }

        for (final item in items) {
          if (item is! Map) continue;
          final name =
              ((item['productName'] ?? item['product_name'] ?? item['name'])
                      as String?)
                  ?.trim() ??
              '';
          if (name.isEmpty) continue;
          final qty = ((item['quantity'] ?? item['qty'] ?? 1) as num).toInt();
          final price =
              ((item['totalPrice'] ?? item['total_price'] ?? item['total'] ?? 0)
                      as num)
                  .toDouble();
          agg[name] = _ProductAgg(
            qty: (agg[name]?.qty ?? 0) + qty,
            price: (agg[name]?.price ?? 0) + price,
          );
        }
      }
    } catch (e) {
      Log.e(
        'LocalDatabase',
        'getReportsProducts: branch_orders parse error: $e',
      );
    }

    // ── Merge and sort ────────────────────────────────────────────────────────
    final products =
        agg.entries
            .map(
              (e) => {
                'productName': e.key,
                '_sum': {'quantity': e.value.qty, 'totalPrice': e.value.price},
              },
            )
            .toList()
          ..sort(
            (a, b) => ((b['_sum'] as Map)['quantity'] as int).compareTo(
              (a['_sum'] as Map)['quantity'] as int,
            ),
          );

    return {'products': products};
  }

  /// Customer spending aggregated from orders in range (real named customers only).
  static Future<Map<String, dynamic>> getReportsCustomers(
    String restaurantId,
    DateTime startDate,
    DateTime endDate, {
    bool allBranches = false,
  }) async {
    final db = await _db;
    final rows = await db.rawQuery(
      '''
      SELECT o.customer_name,
             o.customer_phone,
             COUNT(*)      AS total_orders,
             SUM(o.total)  AS total_spent
      FROM   "order" o
      WHERE  ${allBranches ? '1 = 1' : 'o.restaurant_id = ?'}
        AND  o.created_at   >= ?
        AND  o.created_at   <= ?
        AND  (o.deleted IS NULL OR o.deleted = 0)
        AND  UPPER(o.status) NOT IN ('CANCELLED', 'REJECTED')
        AND  o.customer_name  IS NOT NULL
        AND  o.customer_name  != ''
        AND  o.customer_phone IS NOT NULL
        AND  o.customer_phone != ''
        AND  (
          o.order_number IS NULL OR TRIM(o.order_number) = ''
          OR NOT EXISTS (
            SELECT 1 FROM "order" o2
            WHERE  o2.restaurant_id = o.restaurant_id
              AND  o2.order_number  = o.order_number
              AND  (o2.deleted IS NULL OR o2.deleted = 0)
              AND  (o2.last_modified > o.last_modified
                    OR (o2.last_modified = o.last_modified AND o2.id > o.id))
          )
        )
      GROUP  BY o.customer_phone
      ORDER  BY total_spent DESC
    ''',
      [if (!allBranches) restaurantId, _startOf(startDate), _endOf(endDate)],
    );

    final customers = rows
        .map(
          (r) => {
            'name': r['customer_name'] as String? ?? '',
            'phone': r['customer_phone'] as String? ?? '',
            'totalOrders': (r['total_orders'] as num?)?.toInt() ?? 0,
            'totalSpent': (r['total_spent'] as num?)?.toDouble() ?? 0.0,
          },
        )
        .toList();

    return {'customers': customers};
  }

  /// Area revenue from delivery orders in range (joined with area table for names).
  static Future<Map<String, dynamic>> getReportsAreas(
    String restaurantId,
    DateTime startDate,
    DateTime endDate, {
    bool allBranches = false,
  }) async {
    final db = await _db;
    final rows = await db.rawQuery(
      '''
      SELECT COALESCE(a.name_ar, a.name, 'منطقة غير محددة') AS area_name,
             COUNT(o.id)         AS total_orders,
             SUM(o.total)        AS total_revenue,
             SUM(o.delivery_fee) AS total_delivery_fees
      FROM   "order" o
      LEFT   JOIN area a ON a.id = o.area_id
      WHERE  ${allBranches ? '1 = 1' : 'o.restaurant_id = ?'}
        AND  o.created_at   >= ?
        AND  o.created_at   <= ?
        AND  (o.deleted IS NULL OR o.deleted = 0)
        AND  UPPER(o.status) NOT IN ('CANCELLED', 'REJECTED')
        AND  o.area_id IS NOT NULL
        AND  o.area_id != ''
        AND  (
          o.order_number IS NULL OR TRIM(o.order_number) = ''
          OR NOT EXISTS (
            SELECT 1 FROM "order" o2
            WHERE  o2.restaurant_id = o.restaurant_id
              AND  o2.order_number  = o.order_number
              AND  (o2.deleted IS NULL OR o2.deleted = 0)
              AND  (o2.last_modified > o.last_modified
                    OR (o2.last_modified = o.last_modified AND o2.id > o.id))
          )
        )
      GROUP  BY o.area_id
      ORDER  BY total_revenue DESC
    ''',
      [if (!allBranches) restaurantId, _startOf(startDate), _endOf(endDate)],
    );

    final areas = rows
        .map(
          (r) => {
            'name': r['area_name'] as String? ?? '',
            'totalOrders': (r['total_orders'] as num?)?.toInt() ?? 0,
            'totalRevenue': (r['total_revenue'] as num?)?.toDouble() ?? 0.0,
            'totalDeliveryFees':
                (r['total_delivery_fees'] as num?)?.toDouble() ?? 0.0,
          },
        )
        .toList();

    return {'areas': areas};
  }

  // ─── Expenses ─────────────────────────────────────────────────────────────

  static Future<void> addExpense({
    required String id,
    required String branchId,
    required String name,
    required double amount,
    required String category,
    String? shiftId,
  }) async {
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.insert('expenses', {
      'id': id,
      'name': name,
      'amount': amount,
      'category': category,
      'branch_id': branchId,
      'created_at': now,
      'updated_at': now,
      'shift_id': ?shiftId,
    });
  }

  static Future<List<Map<String, dynamic>>> getExpenses({
    required String branchId,
    DateTime? startDate,
    DateTime? endDate,
    String? category,
    bool allBranches = false,
  }) async {
    final db = await _db;
    String where = allBranches ? '1 = 1' : 'branch_id = ?';
    final args = <Object?>[if (!allBranches) branchId];

    if (startDate != null) {
      where += ' AND created_at >= ?';
      args.add(
        DateTime(
          startDate.year,
          startDate.month,
          startDate.day,
        ).millisecondsSinceEpoch,
      );
    }
    if (endDate != null) {
      final endMs = DateTime(
        endDate.year,
        endDate.month,
        endDate.day,
        23,
        59,
        59,
        999,
      ).millisecondsSinceEpoch;
      where += ' AND created_at <= ?';
      args.add(endMs);
    }
    if (category != null) {
      where += ' AND category = ?';
      args.add(category);
    }

    return db.query(
      'expenses',
      where: where,
      whereArgs: args,
      orderBy: 'created_at DESC',
    );
  }

  static Future<void> updateExpense({
    required String id,
    required String name,
    required double amount,
    required String category,
  }) async {
    final db = await _db;
    await db.update(
      'expenses',
      {
        'name': name,
        'amount': amount,
        'category': category,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  static Future<void> deleteExpense(String id) async {
    final db = await _db;
    await db.delete('expenses', where: 'id = ?', whereArgs: [id]);
  }

  static Future<double> getTotalExpenses({
    required String branchId,
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    final rows = await getExpenses(
      branchId: branchId,
      startDate: startDate,
      endDate: endDate,
    );
    return rows.fold<double>(
      0.0,
      (sum, e) => sum + (e['amount'] as num).toDouble(),
    );
  }

  // ─── Cashier Shifts ───────────────────────────────────────

  static Future<void> startShift({
    required String id,
    required String cashierId,
    required String cashierName,
    required String branchId,
    String? shiftName,
  }) async {
    final db = await _db;
    await db.insert('cashier_shifts', {
      'id': id,
      'cashier_id': cashierId,
      'cashier_name': cashierName,
      'branch_id': branchId,
      'shift_name': shiftName,
      'started_at': DateTime.now().millisecondsSinceEpoch,
      'ended_at': null,
      'end_reason': null,
    });
  }

  static Future<Map<String, dynamic>?> getActiveShift(String branchId) async {
    final db = await _db;
    final rows = await db.query(
      'cashier_shifts',
      where: 'branch_id = ? AND ended_at IS NULL',
      whereArgs: [branchId],
      orderBy: 'started_at DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  static Future<Map<String, dynamic>?> getLastEndedShift(
    String branchId,
  ) async {
    final db = await _db;
    final rows = await db.query(
      'cashier_shifts',
      where: 'branch_id = ? AND ended_at IS NOT NULL',
      whereArgs: [branchId],
      orderBy: 'ended_at DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  static Future<Map<String, dynamic>?> getShiftById(String id) async {
    final db = await _db;
    final rows = await db.query(
      'cashier_shifts',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// Returns true if this branch has ever had any shift (active or closed).
  static Future<bool> hasAnyShift(String branchId) async {
    final db = await _db;
    final result = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM cashier_shifts WHERE branch_id = ?',
      [branchId],
    );
    return (result.first['cnt'] as int? ?? 0) > 0;
  }

  static Future<void> endShift({
    required String id,
    required String reason,
  }) async {
    final db = await _db;
    final affected = await db.update(
      'cashier_shifts',
      {'ended_at': DateTime.now().millisecondsSinceEpoch, 'end_reason': reason},
      where: 'id = ?',
      whereArgs: [id],
    );
    if (affected == 0) {
      throw Exception('endShift: shift not found (id=$id)');
    }
  }

  /// Backfills `shift_name` for any existing shifts that were saved before
  /// the column existed. Safe to call repeatedly — skips already-named rows.
  static Future<void> migrateShiftNames() async {
    final db = await _db;
    final unnamed = await db.query(
      'cashier_shifts',
      where: "shift_name IS NULL OR shift_name = ''",
      orderBy: 'started_at ASC',
    );

    for (final shift in unnamed) {
      final startMs = shift['started_at'] as int;
      final branchId = shift['branch_id'] as String? ?? '';
      final startedAt = DateTime.fromMillisecondsSinceEpoch(startMs);
      final dayStart = DateTime(
        startedAt.year,
        startedAt.month,
        startedAt.day,
      ).millisecondsSinceEpoch;

      final result = await db.rawQuery(
        '''
        SELECT COUNT(*) as count
        FROM cashier_shifts
        WHERE branch_id = ?
          AND started_at >= ?
          AND started_at < ?
      ''',
        [branchId, dayStart, startMs],
      );

      final countBefore = (result.first['count'] as int?) ?? 0;
      final shiftNumber = countBefore + 1;
      final d = startedAt.day.toString().padLeft(2, '0');
      final m = startedAt.month.toString().padLeft(2, '0');
      final y = startedAt.year.toString();
      final name = 'شيفت$shiftNumber $d/$m/$y';

      await db.update(
        'cashier_shifts',
        {'shift_name': name},
        where: 'id = ?',
        whereArgs: [shift['id']],
      );
    }
  }

  /// Atomically deletes a shift, all its orders (with items/extras), and its
  /// expenses. Safe to call on ended shifts only — active shifts must be ended
  /// first.
  static Future<void> deleteShiftWithOrders(String shiftId) async {
    final db = await _db;

    final shiftRows = await db.query(
      'cashier_shifts',
      where: 'id = ?',
      whereArgs: [shiftId],
      limit: 1,
    );
    if (shiftRows.isEmpty) return;

    final shift = shiftRows.first;
    final branchId = shift['branch_id'] as String;
    final startMs = shift['started_at'] as int;
    final endMs =
        shift['ended_at'] as int? ?? DateTime.now().millisecondsSinceEpoch;
    final startIso = DateTime.fromMillisecondsSinceEpoch(
      startMs,
    ).toIso8601String();
    // Exclusive end (+1 ms) prevents boundary overlap with the next shift
    final endIso = DateTime.fromMillisecondsSinceEpoch(
      endMs + 1,
    ).toIso8601String();

    // Collect order IDs before the transaction so we can enqueue DELETE
    // sync actions afterwards.
    final affectedIds = <String>[];
    final orderRows = await db.rawQuery(
      '''
      SELECT id FROM "order"
      WHERE restaurant_id = ?
        AND (
          shift_id = ?
          OR (
            (shift_id IS NULL OR shift_id = '')
            AND created_at >= ?
            AND created_at < ?
          )
        )
    ''',
      [branchId, shiftId, startIso, endIso],
    );
    for (final row in orderRows) {
      affectedIds.add(row['id'] as String);
    }
    Log.d(
      'DELETE_SHIFT',
      'shift=$shiftId branchId=$branchId startIso=$startIso endIso=$endIso',
    );
    Log.d(
      'DELETE_SHIFT',
      'affectedIds=$affectedIds orderRows=${orderRows.length}',
    );

    await db.transaction((txn) async {
      if (affectedIds.isNotEmpty) {
        final ids = affectedIds;
        final ph = List.filled(ids.length, '?').join(',');

        // Soft-delete orders so existing saveOrder LWW logic (storedTs > newTs)
        // and the 'deleted' field preservation prevent resurrection by sync.
        // last_modified is bumped so the LWW check in saveOrder prefers the
        // local deletion over stale server data brought in by background sync.
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        await txn.rawUpdate(
          'UPDATE "order" SET deleted = 1, last_modified = ?, is_synced = 0 WHERE id IN ($ph)',
          [nowMs, ...ids],
        );

        // Hard-delete child data (items/extras) — not synced independently.
        await txn.rawDelete(
          'DELETE FROM order_item_extra '
          'WHERE order_item_id IN (SELECT id FROM order_item WHERE order_id IN ($ph))',
          ids,
        );
        await txn.rawDelete(
          'DELETE FROM order_item WHERE order_id IN ($ph)',
          ids,
        );

        // Best-effort soft-delete from branch_orders (cross-branch socket orders).
        // The is_deleted filter in getReportsProducts excludes these from reports.
        await txn.rawUpdate(
          'UPDATE branch_orders SET is_deleted = 1 WHERE id IN ($ph)',
          ids,
        );

        // Remove any pending sync queue entries (INSERT/UPDATE) for these
        // orders — we will enqueue a fresh DELETE action below.
        await txn.rawDelete(
          'DELETE FROM sync_queue WHERE entity = ? AND entity_id IN ($ph)',
          ['orders', ...ids],
        );
      }

      // Delete expenses — by shift_id OR unlinked rows in the time window.
      await txn.rawDelete(
        '''
        DELETE FROM expenses
        WHERE branch_id = ?
          AND (
            shift_id = ?
            OR (
              (shift_id IS NULL OR shift_id = '')
              AND created_at >= ?
              AND created_at <= ?
            )
          )
      ''',
        [branchId, shiftId, startMs, endMs],
      );

      // Delete the shift row itself.
      await txn.delete('cashier_shifts', where: 'id = ?', whereArgs: [shiftId]);
    });

    // Catch any remaining non-deleted orders whose shift_id isn't in any
    // existing shift (orphaned from a previously deleted or migrated shift).
    // This handles edge cases where orders survived the query above (e.g.
    // time-range boundary mismatch, restaurant_id mismatch, or orders that
    // were linked to an already-deleted shift record).
    //
    // Only affects active (deleted = 0) orders owned by this branch.
    await _cleanupOrphanedOrders(db, branchId);

    // Enqueue a DELETE sync action for each affected order so the server
    // gets told to remove it too (offline-first: works when network is
    // restored via the normal 10 s push cycle).
    for (final id in affectedIds) {
      await enqueue(
        entity: 'orders',
        entityId: id,
        action: 'DELETE',
        data: {'id': id, 'deleted': true},
      );
    }

    Log.d(
      'LocalDatabase',
      'LocalDatabase: deleted shift $shiftId with all its data',
    );
  }

  /// Delete an explicit set of orders, with no shift row involved.
  ///
  /// The orders screen groups orders that carry no shift under a synthetic
  /// "بدون شيفت" heading. There is no `cashier_shifts` row behind it, so
  /// [deleteShiftWithOrders] cannot be used — it starts by looking the shift
  /// up and returns immediately when it finds nothing, which is why that
  /// section could not be cleared at all.
  ///
  /// Deletion is the same shape as the shift path: a soft delete plus a bumped
  /// `last_modified`, so the last-write-wins check in `saveOrder` prefers this
  /// over stale server rows and background sync cannot resurrect them.
  static Future<void> deleteOrdersByIds(List<String> orderIds) async {
    final ids = orderIds.where((id) => id.isNotEmpty).toSet().toList();
    if (ids.isEmpty) return;

    final db = await _db;
    final ph = List.filled(ids.length, '?').join(',');
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    await db.transaction((txn) async {
      await txn.rawUpdate(
        'UPDATE "order" SET deleted = 1, last_modified = ?, is_synced = 0 '
        'WHERE id IN ($ph)',
        [nowMs, ...ids],
      );

      // Child rows are never synced on their own, so they go for good.
      await txn.rawDelete(
        'DELETE FROM order_item_extra '
        'WHERE order_item_id IN (SELECT id FROM order_item WHERE order_id IN ($ph))',
        ids,
      );
      await txn.rawDelete(
        'DELETE FROM order_item WHERE order_id IN ($ph)',
        ids,
      );

      await txn.rawUpdate(
        'UPDATE branch_orders SET is_deleted = 1 WHERE id IN ($ph)',
        ids,
      );

      // Drop any queued INSERT/UPDATE for these orders; a DELETE is queued
      // below and would otherwise race them.
      await txn.rawDelete(
        'DELETE FROM sync_queue WHERE entity = ? AND entity_id IN ($ph)',
        ['orders', ...ids],
      );
    });

    for (final id in ids) {
      await enqueue(
        entity: 'orders',
        entityId: id,
        action: 'DELETE',
        data: {'id': id, 'deleted': true},
      );
    }

    Log.d('LocalDatabase', 'deleteOrdersByIds: deleted ${ids.length} order(s)');
  }

  /// A customer's past orders, newest first, keyed on phone.
  ///
  /// Phone is what an order actually carries: a sale rung up at the till has no
  /// server customer id, so looking orders up by id returned nothing for the
  /// very customers created here.
  static Future<List<Order>> getOrdersByCustomerPhone(String phone) async {
    if (phone.isEmpty) return const [];
    final db = await _db;
    final rows = await db.query(
      '"order"',
      where: 'customer_phone = ? AND COALESCE(deleted, 0) = 0',
      whereArgs: [phone],
      orderBy: 'created_at DESC',
      limit: 50,
    );
    if (rows.isEmpty) return const [];

    final ids = rows.map((r) => r['id'] as String).toList();
    final itemsById = await getItemsByOrderIds(ids);
    final orders = <Order>[];
    for (final raw in rows) {
      try {
        final map = Map<String, dynamic>.from(raw);
        map['items'] = itemsById[map['id']] ?? [];
        orders.add(Order.fromJson(map));
      } catch (e) {
        Log.w('LocalDatabase', 'getOrdersByCustomerPhone: skipped a row', e);
      }
    }
    return orders;
  }

  /// Marks a shift as archived (closed) without deleting it or its orders.
  /// Preserves all shift data, orders, and expenses for history.
  static Future<void> archiveShift(String shiftId, {String? reason}) async {
    final db = await _db;
    final affected = await db.update(
      'cashier_shifts',
      {
        'ended_at': DateTime.now().millisecondsSinceEpoch,
        'end_reason': reason ?? 'manual_archive',
      },
      where: 'id = ?',
      whereArgs: [shiftId],
    );
    if (affected == 0) {
      Log.d('LocalDatabase', 'archiveShift: shift not found (id=$shiftId)');
    } else {
      Log.d(
        'LocalDatabase',
        'archiveShift: shift $shiftId archived (orders preserved)',
      );
    }
  }

  /// Soft-delete any [restaurantId] orders whose [shift_id] doesn't match any
  /// existing row in [cashier_shifts].  These are orphaned — their parent shift
  /// was deleted without properly cascading (pre-fix bug, time-range edge case,
  /// or cross-branch migration residue).
  static Future<void> _cleanupOrphanedOrders(
    Database db,
    String restaurantId,
  ) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final orphaned = await db.rawQuery(
      '''
      SELECT id FROM "order"
      WHERE restaurant_id = ?
        AND (deleted IS NULL OR deleted = 0)
        AND shift_id IS NOT NULL
        AND shift_id != ''
        AND shift_id NOT IN (SELECT id FROM cashier_shifts)
    ''',
      [restaurantId],
    );

    if (orphaned.isEmpty) return;

    final ids = orphaned.map((r) => r['id'] as String).toList();
    final ph = List.filled(ids.length, '?').join(',');

    await db.transaction((txn) async {
      await txn.rawUpdate(
        'UPDATE "order" SET deleted = 1, last_modified = ?, is_synced = 0 WHERE id IN ($ph)',
        [nowMs, ...ids],
      );
      await txn.rawDelete(
        'DELETE FROM order_item_extra '
        'WHERE order_item_id IN (SELECT id FROM order_item WHERE order_id IN ($ph))',
        ids,
      );
      await txn.rawDelete(
        'DELETE FROM order_item WHERE order_id IN ($ph)',
        ids,
      );
      await txn.rawUpdate(
        'UPDATE branch_orders SET is_deleted = 1 WHERE id IN ($ph)',
        ids,
      );
      await txn.rawDelete(
        'DELETE FROM sync_queue WHERE entity = ? AND entity_id IN ($ph)',
        ['orders', ...ids],
      );
    });

    // Enqueue DELETE sync so the server is told to remove these too.
    for (final id in ids) {
      await enqueue(
        entity: 'orders',
        entityId: id,
        action: 'DELETE',
        data: {'id': id, 'deleted': true},
      );
    }

    Log.d(
      'LocalDatabase',
      'LocalDatabase: cleaned up ${ids.length} orphaned order(s) '
          '(shift_id not in cashier_shifts)',
    );
  }

  /// Returns the count of non-deleted orders whose [shift_id] doesn't match
  /// any existing shift.  Used for diagnostics (Dashboard vs All Orders sync).
  static Future<int> countOrphanedOrders(String restaurantId) async {
    final db = await _db;
    final result = await db.rawQuery(
      '''
      SELECT COUNT(*) as cnt FROM "order"
      WHERE restaurant_id = ?
        AND (deleted IS NULL OR deleted = 0)
        AND shift_id IS NOT NULL
        AND shift_id != ''
        AND shift_id NOT IN (SELECT id FROM cashier_shifts)
    ''',
      [restaurantId],
    );
    return (result.first['cnt'] as int?) ?? 0;
  }

  /// Returns orphaned order rows for inspection.
  static Future<List<Map<String, dynamic>>> getOrphanedOrders(
    String restaurantId,
  ) async {
    final db = await _db;
    return db.rawQuery(
      '''
      SELECT id, order_number, shift_id, status, created_at, total
      FROM "order"
      WHERE restaurant_id = ?
        AND (deleted IS NULL OR deleted = 0)
        AND shift_id IS NOT NULL
        AND shift_id != ''
        AND shift_id NOT IN (SELECT id FROM cashier_shifts)
      ORDER BY created_at ASC
    ''',
      [restaurantId],
    );
  }

  /// Manually clean up orphaned orders (safe to call at any time).
  /// Returns the number of orders cleaned.
  static Future<int> cleanupOrphanedOrdersNow(String restaurantId) async {
    final db = await _db;
    final before = await countOrphanedOrders(restaurantId);
    if (before == 0) return 0;
    await _cleanupOrphanedOrders(db, restaurantId);
    return before;
  }

  /// Permanently HARD-deletes orphaned orders (rows whose shift_id doesn't
  /// match any existing shift) from ALL local tables.  Also returns the
  /// deleted IDs so the caller can delete from the server afterwards.
  ///
  /// Tables cleaned:
  ///   order_item_extra, order_item, "order",
  ///   branch_orders, sync_queue
  ///
  ///   Returns a map: { 'count': int, 'ids': List&lt;String&gt; }
  static Future<Map<String, dynamic>> hardDeleteOrphanedOrders(
    String restaurantId,
  ) async {
    final db = await _db;

    final orphanRows = await db.rawQuery(
      '''
      SELECT id FROM "order"
      WHERE restaurant_id = ?
        AND (deleted IS NULL OR deleted = 0)
        AND shift_id IS NOT NULL
        AND shift_id != ''
        AND shift_id NOT IN (SELECT id FROM cashier_shifts)
    ''',
      [restaurantId],
    );

    if (orphanRows.isEmpty) return {'count': 0, 'ids': <String>[]};

    final ids = orphanRows.map((r) => r['id'] as String).toList();
    final ph = List.filled(ids.length, '?').join(',');

    await db.transaction((txn) async {
      // Cascade: extras → items → order
      await txn.rawDelete(
        'DELETE FROM order_item_extra '
        'WHERE order_item_id IN (SELECT id FROM order_item WHERE order_id IN ($ph))',
        ids,
      );
      await txn.rawDelete(
        'DELETE FROM order_item WHERE order_id IN ($ph)',
        ids,
      );
      await txn.rawDelete('DELETE FROM "order" WHERE id IN ($ph)', ids);

      // Cross-branch copies
      await txn.rawDelete('DELETE FROM branch_orders WHERE id IN ($ph)', ids);

      // Pending sync entries
      await txn.rawDelete(
        'DELETE FROM sync_queue WHERE entity = ? AND entity_id IN ($ph)',
        ['orders', ...ids],
      );
    });

    Log.d(
      'LocalDatabase',
      'LocalDatabase: hard-deleted ${ids.length} orphaned order(s) '
          '(shift_id not in cashier_shifts)',
    );
    return {'count': ids.length, 'ids': ids};
  }

  /// Combines local hard-delete + best-effort server DELETE for orphaned
  /// orders.  Uses [api] to call DELETE /api/orders/:id for each synced order.
  /// Returns the local deletion count.
  static Future<int> deleteOrphanedOrdersFromAllSources({
    required String restaurantId,
    required Object api, // RestaurantApiService
  }) async {
    final result = await hardDeleteOrphanedOrders(restaurantId);
    final count = result['count'] as int;
    final ids = result['ids'] as List<String>;
    if (count == 0) return 0;

    // Try server delete for every ID (best-effort — catch errors silently).
    // Use dynamic invoke to avoid hard import of RestaurantApiService here.
    final apiObj = api as dynamic;
    for (final id in ids) {
      try {
        await apiObj.deleteOrder(id);
        Log.d('LocalDatabase', 'LocalDatabase: server DELETE ok for order $id');
      } catch (_) {
        // Not synced, network down, or auth error — ignore silently.
      }
    }
    return count;
  }

  /// Returns orders belonging to a shift.
  ///
  /// Primary path: queries by [shiftId] (exact match, immune to time-range
  /// overlap). Fallback for pre-migration rows that have no shift_id: queries
  /// by [created_at] with an exclusive upper bound so orders at the exact
  /// shift-boundary millisecond never appear in two shifts.
  static Future<List<Map<String, dynamic>>> getOrdersInShiftRange({
    required String branchId,
    required int startedAtMs,
    int? endedAtMs,
    String? shiftId,
  }) async {
    final db = await _db;
    // Orders reference the canonical restaurant id, while shifts belong to a
    // branch. Keep the branch-id fallback for rows saved by older releases.
    final restaurantId = await resolveRestaurantId() ?? branchId;
    final end = endedAtMs ?? DateTime.now().millisecondsSinceEpoch;
    final startIso = DateTime.fromMillisecondsSinceEpoch(
      startedAtMs,
    ).toIso8601String();
    // Use exclusive end (+1 ms) so orders at the exact shift-end boundary
    // are NOT included — prevents the overlap when shift 2 starts = shift 1 end.
    final endIso = DateTime.fromMillisecondsSinceEpoch(
      end + 1,
    ).toIso8601String();

    if (shiftId != null && shiftId.isNotEmpty) {
      final rows = await db.rawQuery(
        '''
        SELECT * FROM "order"
        WHERE restaurant_id IN (?, ?)
          AND (deleted IS NULL OR deleted = 0)
          AND (
            shift_id = ?
            OR (
              (shift_id IS NULL OR shift_id = '')
              AND created_at >= ?
              AND created_at < ?
            )
          )
        ORDER BY created_at ASC
      ''',
        [restaurantId, branchId, shiftId, startIso, endIso],
      );
      return rows.map((r) => Map<String, dynamic>.from(r)).toList();
    }

    // No shiftId supplied — fall back to created_at range only.
    final rows = await db.query(
      '"order"',
      where:
          'restaurant_id IN (?, ?) AND created_at >= ? AND created_at < ? '
          'AND (deleted IS NULL OR deleted = 0)',
      whereArgs: [restaurantId, branchId, startIso, endIso],
      orderBy: 'created_at ASC',
    );
    return rows.map((r) => Map<String, dynamic>.from(r)).toList();
  }

  /// Backfills [shift_id] on existing orders that pre-date the column.
  /// Uses [created_at] + exclusive-end boundaries so no order is assigned
  /// to two shifts. Safe to call repeatedly — skips already-assigned rows.
  static Future<void> _migrateOrderShiftIds() async {
    final db = await _db;

    final allShifts = await db.rawQuery('''
      SELECT id, branch_id, started_at, ended_at
      FROM cashier_shifts
      ORDER BY branch_id, started_at ASC
    ''');
    if (allShifts.isEmpty) return;

    // Group by branch so consecutive-shift boundaries are calculated per branch.
    final byBranch = <String, List<Map<String, dynamic>>>{};
    for (final s in allShifts) {
      final bid = (s['branch_id'] as String?) ?? '';
      byBranch.putIfAbsent(bid, () => []).add(s);
    }

    for (final entry in byBranch.entries) {
      final branchId = entry.key;
      final shifts = entry.value; // sorted by started_at ASC within branch

      for (int i = 0; i < shifts.length; i++) {
        final shift = shifts[i];
        final sid = shift['id'] as String;
        final startMs = shift['started_at'] as int;

        // Exclusive end: the next shift's start ms, or this shift's ended_at + 1.
        final int endExclusiveMs;
        if (i < shifts.length - 1) {
          endExclusiveMs = shifts[i + 1]['started_at'] as int;
        } else {
          endExclusiveMs =
              ((shift['ended_at'] as int?) ??
                  DateTime.now().millisecondsSinceEpoch) +
              1;
        }

        final startIso = DateTime.fromMillisecondsSinceEpoch(
          startMs,
        ).toIso8601String();
        final endIso = DateTime.fromMillisecondsSinceEpoch(
          endExclusiveMs,
        ).toIso8601String();

        await db.rawUpdate(
          '''
          UPDATE "order"
          SET shift_id = ?
          WHERE restaurant_id = ?
            AND (shift_id IS NULL OR shift_id = '')
            AND created_at >= ?
            AND created_at < ?
            AND (deleted IS NULL OR deleted = 0)
        ''',
          [sid, branchId, startIso, endIso],
        );
      }
    }

    Log.d('LocalDatabase', 'LocalDatabase: order shift_ids backfilled');
  }

  /// Returns expenses for a shift.
  ///
  /// Primary: queries by [shiftId] when provided. Fallback for legacy rows
  /// without shift_id: queries by the [created_at] time window.
  static Future<List<Map<String, dynamic>>> getExpensesInShiftRange({
    required String branchId,
    required int startedAtMs,
    int? endedAtMs,
    String? shiftId,
  }) async {
    final db = await _db;
    final end = endedAtMs ?? DateTime.now().millisecondsSinceEpoch;

    if (shiftId != null && shiftId.isNotEmpty) {
      final rows = await db.rawQuery(
        '''
        SELECT * FROM expenses
        WHERE branch_id = ?
          AND (
            shift_id = ?
            OR (
              (shift_id IS NULL OR shift_id = '')
              AND created_at >= ?
              AND created_at <= ?
            )
          )
        ORDER BY created_at ASC
      ''',
        [branchId, shiftId, startedAtMs, end],
      );
      return rows.map((r) => Map<String, dynamic>.from(r)).toList();
    }

    final rows = await db.query(
      'expenses',
      where: 'branch_id = ? AND created_at >= ? AND created_at <= ?',
      whereArgs: [branchId, startedAtMs, end],
      orderBy: 'created_at ASC',
    );
    return rows.map((r) => Map<String, dynamic>.from(r)).toList();
  }

  /// Returns all order_item rows for the given order IDs, grouped by order_id.
  /// Extras from order_item_extra are fetched in a single batch and embedded
  /// into each item map so Order.fromJson / OrderItem.fromJson populate extras.
  static Future<Map<String, List<Map<String, dynamic>>>> getItemsByOrderIds(
    List<String> orderIds,
  ) async {
    if (orderIds.isEmpty) return {};
    final db = await _db;
    final placeholders = List.filled(orderIds.length, '?').join(',');
    final itemRows = await db.rawQuery(
      'SELECT * FROM order_item WHERE order_id IN ($placeholders)',
      orderIds,
    );
    if (itemRows.isEmpty) return {};

    // Batch-fetch all extras for these items in one query.
    final itemIds = itemRows
        .map((r) => r['id'] as String? ?? '')
        .where((id) => id.isNotEmpty)
        .toList();
    final extraPlaceholders = List.filled(itemIds.length, '?').join(',');
    final extraRows = await db.rawQuery(
      'SELECT * FROM order_item_extra WHERE order_item_id IN ($extraPlaceholders)',
      itemIds,
    );

    // Group extras by order_item_id.
    final extrasByItemId = <String, List<Map<String, dynamic>>>{};
    for (final e in extraRows) {
      final itemId = e['order_item_id'] as String? ?? '';
      if (itemId.isNotEmpty) {
        extrasByItemId
            .putIfAbsent(itemId, () => [])
            .add(Map<String, dynamic>.from(e));
      }
    }

    // Build result grouped by order_id with extras embedded.
    final result = <String, List<Map<String, dynamic>>>{};
    for (final row in itemRows) {
      final orderId = row['order_id'] as String? ?? '';
      final itemId = row['id'] as String? ?? '';
      if (orderId.isNotEmpty) {
        final item = Map<String, dynamic>.from(row);
        item['extras'] = extrasByItemId[itemId] ?? [];
        result.putIfAbsent(orderId, () => []).add(item);
      }
    }
    return result;
  }

  /// Returns order_item rows for a list of order IDs — used for top-products.
  static Future<List<Map<String, dynamic>>> getItemsForOrders(
    List<String> orderIds,
  ) async {
    if (orderIds.isEmpty) return [];
    final db = await _db;
    final placeholders = List.filled(orderIds.length, '?').join(',');
    return db.rawQuery(
      'SELECT oi.product_name, SUM(oi.quantity) AS qty, '
      "COALESCE(MAX(c.name_ar), '') AS category_name "
      'FROM order_item oi '
      'JOIN "order" o ON o.id = oi.order_id '
      'LEFT JOIN product p ON p.id = oi.product_id '
      'LEFT JOIN category c ON c.id = p.category_id '
      'WHERE oi.order_id IN ($placeholders) '
      "AND UPPER(COALESCE(o.status, '')) NOT IN ('CANCELLED', 'REJECTED') "
      'GROUP BY oi.product_name '
      'ORDER BY category_name ASC, qty DESC',
      orderIds,
    );
  }

  // ─── Unified delete helpers: local DB + best-effort server API ──────────
  //
  // Each method:
  //   1. Deletes from the local SQLite database (immediate, the record is gone)
  //   2. Calls the server API (best-effort — catches network/auth errors)
  //   3. If the API call fails, enqueues a DELETE action so the sync service
  //      will retry when connectivity is restored.
  //
  // Usage from any screen:
  //   await LocalDatabase.deleteProductWithServer(
  //     productId, api: context.read<RestaurantApiService>(),
  //   );

  /// Delete a product locally + server API + queue retry.
  /// Save a product edit locally, then push it — or queue it if there is no
  /// connection.
  ///
  /// The local write happens first and unconditionally, so the till reflects a
  /// new price immediately instead of waiting on a round trip that may never
  /// complete. Mirrors deleteProductWithServer, which already worked this way.
  static Future<bool> updateProductWithServer(
    String id,
    Map<String, dynamic> data, {
    required Object api,
  }) async {
    final saved = await OfflineDatabaseService.updateProductLocally(id, data);
    if (!saved) return false;

    try {
      final ok = await (api as dynamic).updateProduct(id, data) as bool?;
      if (ok == true) {
        await OfflineDatabaseService.clearProductPendingFlag(id);
        Log.i('LocalDatabase', 'updateProductWithServer: $id pushed');
        return true;
      }
      // A refusal is not a transport failure, but queueing costs nothing and
      // the retry will surface a persistent rejection in the log.
      Log.w(
        'LocalDatabase',
        'updateProductWithServer: server declined $id — queued for retry',
      );
    } catch (e) {
      Log.w(
        'LocalDatabase',
        'updateProductWithServer: $id saved locally, queued for retry',
        e,
      );
    }

    await enqueue(
      entity: 'products',
      entityId: id,
      action: 'UPDATE',
      // The whole payload is stored: the queue runs later, by which time the
      // in-memory copy of the edit is long gone.
      data: {...data, 'id': id},
    );
    return true;
  }

  static Future<bool> deleteProductWithServer(
    String id, {
    required Object api,
  }) async {
    final removed = await OfflineDatabaseService.deleteProduct(id);
    if (!removed) return false;
    try {
      await (api as dynamic).deleteProduct(id);
    } catch (_) {
      await enqueue(
        entity: 'products',
        entityId: id,
        action: 'DELETE',
        data: {'id': id},
      );
    }
    return true;
  }

  /// Delete a category locally + server API + queue retry.
  static Future<bool> deleteCategoryWithServer(
    String id, {
    required Object api,
  }) async {
    final removed = await OfflineDatabaseService.deleteCategory(id);
    if (!removed) return false;
    try {
      await (api as dynamic).deleteCategory(id);
    } catch (_) {
      await enqueue(
        entity: 'categories',
        entityId: id,
        action: 'DELETE',
        data: {'id': id},
      );
    }
    return true;
  }

  /// Delete a customer (and addresses) locally + server API + queue retry.
  static Future<bool> deleteCustomerWithServer(
    String id, {
    required Object api,
  }) async {
    final removed = await OfflineDatabaseService.deleteCustomer(id);
    if (!removed) return false;
    try {
      await (api as dynamic).deleteCustomer(id);
    } catch (_) {
      await enqueue(
        entity: 'customers',
        entityId: id,
        action: 'DELETE',
        data: {'id': id},
      );
    }
    return true;
  }

  /// Delete a driver locally + server API + queue retry.
  static Future<bool> deleteDriverWithServer(
    String id, {
    required Object api,
  }) async {
    final removed = await OfflineDatabaseService.deleteDriver(id);
    if (!removed) return false;
    try {
      await (api as dynamic).deleteDriver(id);
    } catch (_) {
      await enqueue(
        entity: 'drivers',
        entityId: id,
        action: 'DELETE',
        data: {'id': id},
      );
    }
    return true;
  }

  /// Delete an area locally + server API + queue retry.
  static Future<bool> deleteAreaWithServer(
    String id, {
    required Object api,
  }) async {
    final removed = await OfflineDatabaseService.deleteArea(id);
    if (!removed) return false;
    try {
      await (api as dynamic).deleteArea(id);
    } catch (_) {
      await enqueue(
        entity: 'areas',
        entityId: id,
        action: 'DELETE',
        data: {'id': id},
      );
    }
    return true;
  }

  /// Delete a global extra locally + server API + queue retry.
  static Future<bool> deleteGlobalExtraWithServer(
    String id, {
    required Object api,
  }) async {
    final removed = await OfflineDatabaseService.deleteGlobalExtra(id);
    if (!removed) return false;
    try {
      await (api as dynamic).deleteGlobalExtra(id);
    } catch (_) {
      await enqueue(
        entity: 'global_extras',
        entityId: id,
        action: 'DELETE',
        data: {'id': id},
      );
    }
    return true;
  }

  /// Delete an order locally (hard-delete from all tables) + server API.
  ///
  /// Unlike the soft-delete path (which preserves the row for sync), this
  /// method permanently removes the order and its children.  Use only when
  /// the caller wants a true cascade delete (e.g. shift deletion, admin
  /// cleanup) and does not need the server-insert to be reversible.
  static Future<bool> hardDeleteOrderWithServer(
    String id, {
    required Object api,
  }) async {
    final db = await _db;
    final count = await db.transaction<int>((txn) async {
      await txn.rawDelete(
        'DELETE FROM order_item_extra '
        'WHERE order_item_id IN (SELECT id FROM order_item WHERE order_id = ?)',
        [id],
      );
      await txn.rawDelete('DELETE FROM order_item WHERE order_id = ?', [id]);
      await txn.rawDelete('DELETE FROM "order" WHERE id = ?', [id]);
      await txn.rawDelete('DELETE FROM branch_orders WHERE id = ?', [id]);
      await txn.rawDelete(
        "DELETE FROM sync_queue WHERE entity = 'orders' AND entity_id = ?",
        [id],
      );
      return 1;
    });
    if (count == 0) return false;
    try {
      await (api as dynamic).deleteOrder(id);
    } catch (_) {
      await enqueue(
        entity: 'orders',
        entityId: id,
        action: 'DELETE',
        data: {'id': id},
      );
    }
    return true;
  }
}

class _ProductAgg {
  final int qty;
  final double price;
  const _ProductAgg({required this.qty, required this.price});
}

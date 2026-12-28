import 'dart:io';
import 'package:bcrypt/bcrypt.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart';
import '../utils/log.dart';

class OfflineDatabaseService {
  static Database? _database;
  static bool _isInitialized = false;

  // Memoises the in-flight initialisation so two callers racing to open the
  // database (e.g. two different startup paths both hitting the `database`
  // getter before the first open finishes) await the SAME attempt instead of
  // each calling openDatabase() on the same file concurrently. Opening a
  // SQLite file twice at once while it's mid-migration is exactly what
  // corrupted the local database in the past.
  static Future<void>? _initFuture;

  static Future<void> init() async {
    if (_isInitialized) return;

    // All concurrent callers share one open/migration attempt.  If it fails,
    // clear the cached future so a later retry is possible instead of keeping
    // the service permanently stuck with the same failed Future.
    final attempt = _initFuture ??= _doInit();
    try {
      await attempt;
    } catch (_) {
      if (identical(_initFuture, attempt)) _initFuture = null;
      rethrow;
    }
  }

  static Future<void> _doInit() async {
    _database = await _initDatabase();
    _isInitialized = true;
  }

  static Future<Database> get database async {
    if (_database == null) await init();
    return _database!;
  }

  static Future<Database> _initDatabase() async {
    final documentsPath = await getApplicationDocumentsDirectory();
    final path = join(documentsPath.path, 'quickserve_offline.db');
    try {
      return await _openWithLockRetry(path);
    } catch (e, st) {
      // A lock means another connection/process is still finishing a write.
      // It is temporary and must never be treated as database corruption.
      if (isDatabaseLockedError(e)) rethrow;
      if (!isDatabaseCorruptionError(e)) rethrow;

      // The file exists but can't be opened/migrated — most likely damaged
      // by a prior crash or a concurrent-open race. Move it aside (never
      // delete — the customer may want it recovered later) and start fresh.
      // Server-synced data (products, categories, users, customers, areas,
      // drivers) repopulates automatically once online; only purely local,
      // never-synced data would be affected, which for this app is minimal.
      Log.e(
          'OfflineDatabase',
          'OfflineDatabaseService: openDatabase failed ($e) — '
              'backing up "$path" and creating a fresh database.\n$st');
      await _quarantineCorruptDatabase(path);
      return await _openWithLockRetry(path);
    }
  }

  static bool isDatabaseLockedError(Object error) {
    final message = error.toString().toLowerCase();
    return message.contains('database is locked') ||
        message.contains('database table is locked') ||
        message.contains('sqlite_busy') ||
        message.contains('(code 5)');
  }

  static bool isDatabaseCorruptionError(Object error) {
    final message = error.toString().toLowerCase();
    return message.contains('database disk image is malformed') ||
        message.contains('file is not a database') ||
        message.contains('database corruption') ||
        message.contains('sqlite_corrupt') ||
        message.contains('(code 11)') ||
        message.contains('(code 26)');
  }

  static Future<Database> _openWithLockRetry(String path) async {
    Object? lastError;
    StackTrace? lastStack;
    for (var attempt = 1; attempt <= 6; attempt++) {
      try {
        return await openDatabase(
          path,
          version: 19,
          onConfigure: (db) async {
            await db.execute('PRAGMA busy_timeout = 15000');
            await db.execute('PRAGMA journal_mode = WAL');
            await db.execute('PRAGMA foreign_keys = ON');
          },
          onCreate: _onCreate,
          onUpgrade: _onUpgrade,
        );
      } catch (error, stackTrace) {
        lastError = error;
        lastStack = stackTrace;
        if (!isDatabaseLockedError(error) || attempt == 6) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 400 * attempt));
      }
    }
    Error.throwWithStackTrace(lastError!, lastStack!);
  }

  /// Renames the database file and its WAL/SHM sidecar files out of the way
  /// (never deletes) so a fresh, working database can be created at [path].
  static Future<void> _quarantineCorruptDatabase(String path) async {
    final suffix = '.corrupt-${DateTime.now().millisecondsSinceEpoch}';
    for (final candidate in [path, '$path-wal', '$path-shm', '$path-journal']) {
      try {
        final f = File(candidate);
        if (await f.exists()) {
          await f.rename('$candidate$suffix');
          Log.d('OfflineDatabase',
              'OfflineDatabaseService: moved "$candidate" -> "$candidate$suffix"');
        }
      } catch (e) {
        Log.d('OfflineDatabase',
            'OfflineDatabaseService: could not quarantine "$candidate": $e');
      }
    }
  }

  /// Recovers from a failure that occurs *after* SQLite opened the file, such
  /// as a broken migration in an older installed database. The original file
  /// is moved aside with its WAL sidecars; it is never deleted. Callers can
  /// then initialise again and receive a fresh, usable database.
  static Future<void> recoverFromStartupFailure() async {
    final openDatabase = _database;
    _database = null;
    _isInitialized = false;
    _initFuture = null;

    try {
      await openDatabase?.close();
    } catch (e) {
      Log.e('OfflineDatabase',
          'OfflineDatabaseService: close before recovery failed: $e');
    }

    final documentsPath = await getApplicationDocumentsDirectory();
    final path = join(documentsPath.path, 'quickserve_offline.db');
    await _quarantineCorruptDatabase(path);
    Log.d('OfflineDatabase',
        'OfflineDatabaseService: startup recovery completed');
  }

  static Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE restaurant (
        id TEXT PRIMARY KEY,
        slug TEXT UNIQUE,
        name TEXT,
        name_ar TEXT,
        is_active INTEGER,
        accepting_web_orders INTEGER,
        current_serial_number INTEGER,
        last_synced TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE category (
        id TEXT PRIMARY KEY,
        restaurant_id TEXT,
        name TEXT,
        name_ar TEXT,
        description TEXT,
        image_url TEXT,
        order_index INTEGER,
        is_active INTEGER,
        show_on_web INTEGER DEFAULT 1,
        updated_at INTEGER,
        FOREIGN KEY (restaurant_id) REFERENCES restaurant(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE product (
        id TEXT PRIMARY KEY,
        restaurant_id TEXT,
        category_id TEXT,
        name TEXT,
        name_ar TEXT,
        description TEXT,
        image_url TEXT,
        type TEXT,
        price REAL DEFAULT 0,
        is_active INTEGER,
        is_available INTEGER,
        show_on_web INTEGER DEFAULT 1,
        updated_at INTEGER,
        has_pending_changes INTEGER DEFAULT 0,
        FOREIGN KEY (restaurant_id) REFERENCES restaurant(id),
        FOREIGN KEY (category_id) REFERENCES category(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE product_size (
        id TEXT PRIMARY KEY,
        product_id TEXT,
        name TEXT,
        name_ar TEXT,
        price REAL,
        sku TEXT,
        prep_time INTEGER,
        is_available INTEGER,
        show_on_web INTEGER DEFAULT 1,
        updated_at INTEGER,
        FOREIGN KEY (product_id) REFERENCES product(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE global_extra (
        id TEXT PRIMARY KEY,
        restaurant_id TEXT,
        name TEXT,
        name_ar TEXT,
        description TEXT,
        price REAL,
        is_active INTEGER,
        show_on_web INTEGER DEFAULT 1,
        updated_at INTEGER,
        FOREIGN KEY (restaurant_id) REFERENCES restaurant(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE product_extra_relation (
        product_id TEXT,
        extra_id TEXT,
        PRIMARY KEY (product_id, extra_id),
        FOREIGN KEY (product_id) REFERENCES product(id),
        FOREIGN KEY (extra_id) REFERENCES global_extra(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE area (
        id TEXT PRIMARY KEY,
        restaurant_id TEXT,
        name TEXT,
        name_ar TEXT,
        delivery_fee REAL,
        min_order REAL,
        estimated_time INTEGER,
        is_active INTEGER,
        is_deleted INTEGER DEFAULT 0,
        FOREIGN KEY (restaurant_id) REFERENCES restaurant(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE customer (
        id TEXT PRIMARY KEY,
        restaurant_id TEXT,
        name TEXT,
        phone TEXT,
        total_orders INTEGER,
        total_spent REAL,
        first_order_at TEXT,
        last_order_at TEXT,
        last_modified INTEGER,
        FOREIGN KEY (restaurant_id) REFERENCES restaurant(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE customer_address (
        id TEXT PRIMARY KEY,
        customer_id TEXT,
        area_id TEXT,
        address TEXT,
        building TEXT,
        floor TEXT,
        apartment TEXT,
        label TEXT,
        landmark TEXT,
        is_default INTEGER,
        FOREIGN KEY (customer_id) REFERENCES customer(id),
        FOREIGN KEY (area_id) REFERENCES area(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE driver (
        id TEXT PRIMARY KEY,
        restaurant_id TEXT,
        name TEXT,
        phone TEXT,
        is_active INTEGER,
        total_deliveries INTEGER,
        total_collected REAL,
        FOREIGN KEY (restaurant_id) REFERENCES restaurant(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE "user" (
        id TEXT PRIMARY KEY,
        restaurant_id TEXT,
        name TEXT,
        username TEXT,
        pin TEXT,
        role TEXT,
        is_active INTEGER,
        FOREIGN KEY (restaurant_id) REFERENCES restaurant(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE "order" (
        id TEXT PRIMARY KEY,
        local_id TEXT,
        restaurant_id TEXT,
        order_number TEXT,
        serial_number INTEGER,
        simple_order_number TEXT,
        type TEXT,
        status TEXT,
        source TEXT,
        customer_id TEXT,
        customer_name TEXT,
        customer_phone TEXT,
        area_id TEXT,
        delivery_address TEXT,
        delivery_fee REAL,
        subtotal REAL,
        total REAL,
        notes TEXT,
        table_number TEXT,
        driver_id TEXT,
        is_paid INTEGER,
        is_printed INTEGER,
        is_synced INTEGER DEFAULT 0,
        last_modified INTEGER DEFAULT (strftime('%s', 'now')),
        deleted INTEGER DEFAULT 0,
        created_at TEXT,
        shift_id TEXT,
        rejected_by_id TEXT,
        rejected_by_name TEXT,
        rejection_reason TEXT,
        rejected_at TEXT,
        synced_at TEXT,
        FOREIGN KEY (restaurant_id) REFERENCES restaurant(id),
        FOREIGN KEY (customer_id) REFERENCES customer(id),
        FOREIGN KEY (area_id) REFERENCES area(id),
        FOREIGN KEY (driver_id) REFERENCES driver(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE order_item (
        id TEXT PRIMARY KEY,
        order_id TEXT,
        product_id TEXT,
        product_name TEXT,
        size_id TEXT,
        size_name TEXT,
        size_price REAL,
        quantity INTEGER,
        unit_price REAL,
        total_price REAL,
        notes TEXT,
        weight_grams REAL,
        FOREIGN KEY (order_id) REFERENCES "order"(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE order_item_extra (
        id TEXT PRIMARY KEY,
        order_item_id TEXT,
        extra_id TEXT,
        extra_name TEXT,
        quantity INTEGER,
        unit_price REAL,
        total_price REAL,
        FOREIGN KEY (order_item_id) REFERENCES order_item(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE sync_metadata (
        key TEXT PRIMARY KEY,
        last_sync_at TEXT,
        last_updated_at TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE preferences (
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');
  }

  static Future<void> _onUpgrade(
      Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 7) {
      // ALTER TABLE ADD COLUMN forbids expression defaults — use 0 then back-fill.
      try {
        await db.execute(
            'ALTER TABLE "order" ADD COLUMN last_modified INTEGER DEFAULT 0');
        await db.execute(
            'UPDATE "order" SET last_modified = CAST(strftime(\'%s\', \'now\') AS INTEGER) WHERE last_modified IS NULL OR last_modified = 0');
      } catch (_) {}
      try {
        await db.execute(
            'ALTER TABLE "order" ADD COLUMN deleted INTEGER DEFAULT 0');
      } catch (_) {}
    }
    if (oldVersion < 8) {
      try {
        await db.execute(
            'ALTER TABLE "order" ADD COLUMN last_modified INTEGER DEFAULT 0');
        await db.execute(
            'UPDATE "order" SET last_modified = CAST(strftime(\'%s\', \'now\') AS INTEGER) WHERE last_modified IS NULL OR last_modified = 0');
      } catch (_) {}
      try {
        await db
            .execute('ALTER TABLE customer ADD COLUMN last_modified INTEGER');
      } catch (_) {}
    }
    if (oldVersion < 9) {
      // Safety net for DBs at v8 that were created before the column existed.
      // PRAGMA-guard prevents duplicate-column errors; no expression defaults used.
      final orderCols = await db.rawQuery('PRAGMA table_info("order")');
      if (!orderCols.any((c) => c['name'] == 'last_modified')) {
        await db.execute(
            'ALTER TABLE "order" ADD COLUMN last_modified INTEGER DEFAULT 0');
        await db.execute(
            'UPDATE "order" SET last_modified = CAST(strftime(\'%s\', \'now\') AS INTEGER) WHERE last_modified IS NULL OR last_modified = 0');
        Log.d('OfflineDatabase',
            'DB migration v9: added last_modified to "order"');
      }
      if (!orderCols.any((c) => c['name'] == 'deleted')) {
        await db.execute(
            'ALTER TABLE "order" ADD COLUMN deleted INTEGER DEFAULT 0');
        Log.d('OfflineDatabase', 'DB migration v9: added deleted to "order"');
      }
      final customerCols = await db.rawQuery('PRAGMA table_info(customer)');
      if (!customerCols.any((c) => c['name'] == 'last_modified')) {
        await db
            .execute('ALTER TABLE customer ADD COLUMN last_modified INTEGER');
        Log.d('OfflineDatabase',
            'DB migration v9: added last_modified to customer');
      }
    }
    if (oldVersion < 10) {
      // Fix orders saved with restaurant_id = NULL because Order.toJson() was
      // missing branchId. Assign them to the single restaurant in the local DB.
      // Safe for single-branch POS installs; no-op if restaurant table is empty.
      try {
        await db.execute('''
          UPDATE "order"
          SET restaurant_id = (SELECT id FROM restaurant LIMIT 1)
          WHERE (restaurant_id IS NULL OR restaurant_id = '')
            AND (SELECT COUNT(*) FROM restaurant) = 1
        ''');
        Log.d('OfflineDatabase',
            'DB migration v10: patched orders with NULL restaurant_id');
      } catch (e) {
        Log.e('OfflineDatabase',
            'DB migration v10: patch failed (non-fatal): $e');
      }
    }
    if (oldVersion < 11) {
      try {
        await db
            .execute('ALTER TABLE customer_address ADD COLUMN landmark TEXT');
        Log.d('OfflineDatabase',
            'DB migration v11: added landmark to customer_address');
      } catch (_) {}
    }
    if (oldVersion < 12) {
      // Phase 2 catalog: updated_at on catalog tables + description on global_extra
      try {
        await db
            .execute('ALTER TABLE category     ADD COLUMN updated_at INTEGER');
      } catch (_) {}
      try {
        await db
            .execute('ALTER TABLE product      ADD COLUMN updated_at INTEGER');
      } catch (_) {}
      try {
        await db
            .execute('ALTER TABLE product_size ADD COLUMN updated_at INTEGER');
      } catch (_) {}
      try {
        await db
            .execute('ALTER TABLE global_extra ADD COLUMN updated_at INTEGER');
      } catch (_) {}
      try {
        await db
            .execute('ALTER TABLE global_extra ADD COLUMN description TEXT');
      } catch (_) {}
      Log.d('OfflineDatabase',
          'DB migration v12: catalog timestamps + global_extra.description');
    }
    if (oldVersion < 13) {
      try {
        await db.execute(
            'ALTER TABLE area ADD COLUMN is_deleted INTEGER DEFAULT 0');
        Log.d('OfflineDatabase', 'DB migration v13: added is_deleted to area');
      } catch (_) {}
    }
    if (oldVersion < 14) {
      try {
        await db.execute('ALTER TABLE product ADD COLUMN price REAL DEFAULT 0');
        Log.d('OfflineDatabase', 'DB migration v14: added price to product');
      } catch (_) {}
    }
    if (oldVersion < 15) {
      // Safety net: DBs created fresh at v14 were missing product.price because
      // _onCreate lacked the column (only the v14 ALTER added it). PRAGMA-guard
      // so both fixed and broken v14 DBs pass through safely.
      final productCols = await db.rawQuery('PRAGMA table_info(product)');
      if (!productCols.any((c) => c['name'] == 'price')) {
        await db.execute('ALTER TABLE product ADD COLUMN price REAL DEFAULT 0');
        Log.d('OfflineDatabase',
            'DB migration v15: added missing price to product');
      }
    }
    if (oldVersion < 16) {
      // Weight-based products: persist the sold weight so receipts can
      // reprint it.
      final itemCols = await db.rawQuery('PRAGMA table_info(order_item)');
      if (!itemCols.any((c) => c['name'] == 'weight_grams')) {
        await db.execute('ALTER TABLE order_item ADD COLUMN weight_grams REAL');
        Log.d('OfflineDatabase',
            'DB migration v16: added weight_grams to order_item');
      }
    }
    if (oldVersion < 17) {
      // Web-only visibility flag, independent of is_active (POS) and
      // is_available (stock). Defaults to 1 so nothing disappears on upgrade.
      for (final table in [
        'category',
        'product',
        'product_size',
        'global_extra'
      ]) {
        final cols = await db.rawQuery('PRAGMA table_info($table)');
        if (!cols.any((c) => c['name'] == 'show_on_web')) {
          await db.execute(
              'ALTER TABLE $table ADD COLUMN show_on_web INTEGER DEFAULT 1');
          Log.d('OfflineDatabase',
              'DB migration v17: added show_on_web to $table');
        }
      }
    }
    if (oldVersion < 18) {
      final categoryCols = await db.rawQuery('PRAGMA table_info(category)');
      if (!categoryCols.any((c) => c['name'] == 'image_url')) {
        await db.execute('ALTER TABLE category ADD COLUMN image_url TEXT');
        Log.d(
            'OfflineDatabase', 'DB migration v18: added image_url to category');
      }
    }
    if (oldVersion < 19) {
      final productCols = await db.rawQuery('PRAGMA table_info(product)');
      if (!productCols.any((c) => c['name'] == 'has_pending_changes')) {
        await db.execute(
            'ALTER TABLE product ADD COLUMN has_pending_changes INTEGER DEFAULT 0');
        Log.d('OfflineDatabase',
            'DB migration v19: added has_pending_changes to product');
      }
    }
  }

  /// Apply an edit to a product held on this device.
  ///
  /// Written before the server is contacted, so the till shows a new price the
  /// moment it is saved whether or not there is a connection. The row is marked
  /// as carrying an unsent change; [syncProducts] then leaves it alone until
  /// the change has been pushed, otherwise the next catalog sync would pull the
  /// old price back down and quietly undo the edit.
  static Future<bool> updateProductLocally(
    String productId,
    Map<String, dynamic> data,
  ) async {
    if (productId.isEmpty) return false;
    final db = await database;

    // Only the fields actually supplied are touched, so a caller changing a
    // price cannot blank a description it never sent.
    final row = <String, dynamic>{
      'has_pending_changes': 1,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    };
    void put(String column, Object? value) {
      if (value != null) row[column] = value;
    }

    put('name', data['name']);
    put('name_ar', data['nameAr'] ?? data['name_ar']);
    put('description', data['description']);
    put('image_url', data['imageUrl'] ?? data['image_url']);
    put('category_id', data['categoryId'] ?? data['category_id']);
    put('price', (data['price'] as num?)?.toDouble());
    if (data['isActive'] != null) {
      row['is_active'] = data['isActive'] == true ? 1 : 0;
    }
    if (data['isAvailable'] != null) {
      row['is_available'] = data['isAvailable'] == true ? 1 : 0;
    }
    if (data['showOnWeb'] != null) {
      row['show_on_web'] = data['showOnWeb'] == true ? 1 : 0;
    }

    final count = await db
        .update('product', row, where: 'id = ?', whereArgs: [productId]);

    // Sizes carry their own prices, and a size price is the one most often
    // edited. Updated in place so ids survive.
    final sizes = data['sizes'];
    if (sizes is List) {
      for (final raw in sizes) {
        if (raw is! Map) continue;
        final sizeId = raw['id'] as String?;
        if (sizeId == null || sizeId.isEmpty) continue;
        final sizeRow = <String, dynamic>{};
        if (raw['price'] != null) {
          sizeRow['price'] = (raw['price'] as num).toDouble();
        }
        if (raw['name'] != null) sizeRow['name'] = raw['name'];
        if (raw['nameAr'] != null) sizeRow['name_ar'] = raw['nameAr'];
        if (raw['isAvailable'] != null) {
          sizeRow['is_available'] = raw['isAvailable'] == true ? 1 : 0;
        }
        if (sizeRow.isEmpty) continue;
        await db.update('product_size', sizeRow,
            where: 'id = ?', whereArgs: [sizeId]);
      }
    }

    Log.i('OfflineDatabase',
        'updateProductLocally: $productId updated locally, pending push');
    return count > 0;
  }

  /// Clear the pending flag once the edit has reached the server.
  static Future<void> clearProductPendingFlag(String productId) async {
    if (productId.isEmpty) return;
    final db = await database;
    await db.update('product', {'has_pending_changes': 0},
        where: 'id = ?', whereArgs: [productId]);
  }

  /// Ids of products holding an edit that has not been pushed yet.
  static Future<Set<String>> productsWithPendingChanges() async {
    try {
      final db = await database;
      final rows = await db.query('product',
          columns: ['id'], where: 'has_pending_changes = 1');
      return rows.map((r) => r['id'] as String).toSet();
    } catch (e) {
      Log.w('OfflineDatabase', 'productsWithPendingChanges failed', e);
      return <String>{};
    }
  }

  // ============ SYNC METHODS ============

  static Future<void> syncRestaurant(Map<String, dynamic> restaurant) async {
    final db = await database;
    await db.insert(
        'restaurant',
        {
          'id': restaurant['id'],
          'slug': restaurant['slug'],
          'name': restaurant['name'],
          'name_ar': restaurant['nameAr'],
          'is_active': restaurant['isActive'] ? 1 : 0,
          'accepting_web_orders': restaurant['acceptingWebOrders'] ? 1 : 0,
          'current_serial_number': restaurant['currentSerialNumber'] ?? 0,
          'last_synced': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> syncCategories(
      List<Map<String, dynamic>> categories, String restaurantId) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      // Remove categories that are no longer on the server.
      //
      // An empty list used to clear the branch outright. That treats "the
      // server sent nothing" as "the restaurant has nothing", and those are
      // not the same thing — a truncated response, a restart mid-request or a
      // timeout all arrive as an empty list, and the till was left with no
      // menu until the next successful sync. A caller with nothing to say gets
      // nothing done rather than everything undone; genuinely deleted rows are
      // still removed by the NOT IN below on any real response.
      final serverIds = categories.map((c) => c['id'] as String).toSet();
      if (serverIds.isEmpty) {
        Log.w(
            'OfflineDatabase',
            'syncCategories called with an empty list — leaving the cached '
                'catalog alone');
        return;
      }
      final placeholders = List.filled(serverIds.length, '?').join(',');
      await txn.rawDelete(
        'DELETE FROM category WHERE restaurant_id = ? AND id NOT IN ($placeholders)',
        [restaurantId, ...serverIds],
      );
      for (final cat in categories) {
        await txn.insert(
            'category',
            {
              'id': cat['id'],
              'restaurant_id': restaurantId,
              'name': cat['name'],
              'name_ar': cat['nameAr'] ?? cat['name_ar'] ?? cat['name'],
              'description': cat['description'],
              'image_url': cat['imageUrl'] ?? cat['image_url'],
              'order_index': cat['orderIndex'] ??
                  cat['sortOrder'] ??
                  cat['order_index'] ??
                  0,
              'is_active': _boolToInt(cat['isActive'] ?? true),
              'show_on_web':
                  _boolToInt(cat['showOnWeb'] ?? cat['show_on_web'] ?? true),
              'updated_at': now,
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  static Future<void> syncProducts(
      List<Map<String, dynamic>> products, String restaurantId) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    // Read before the transaction so the skip list is settled up front.
    final pendingIds = await productsWithPendingChanges();
    await db.transaction((txn) async {
      final serverIds = products.map((p) => p['id'] as String).toSet();

      // Same reasoning as syncCategories: an empty list is a response we could
      // not read, not an empty menu, and wiping the branch on one made the
      // till unusable offline until it next reached the server.
      if (serverIds.isEmpty) {
        Log.w(
            'OfflineDatabase',
            'syncProducts called with an empty list — leaving the cached '
                'catalog alone');
        return;
      }

      // Remove products not on server (cascades sizes+extras via DELETE below)
      {
        final placeholders = List.filled(serverIds.length, '?').join(',');
        await txn.rawDelete(
          'DELETE FROM product_size WHERE product_id IN '
          '(SELECT id FROM product WHERE restaurant_id = ? AND id NOT IN ($placeholders))',
          [restaurantId, ...serverIds],
        );
        await txn.rawDelete(
          'DELETE FROM product_extra_relation WHERE product_id IN '
          '(SELECT id FROM product WHERE restaurant_id = ? AND id NOT IN ($placeholders))',
          [restaurantId, ...serverIds],
        );
        await txn.rawDelete(
          'DELETE FROM product WHERE restaurant_id = ? AND id NOT IN ($placeholders)',
          [restaurantId, ...serverIds],
        );
      }

      for (final product in products) {
        // A product holding an unsent edit keeps what the cashier typed. The
        // server's copy is by definition the value before that edit, so
        // writing it here would undo the change and put the old price back on
        // screen — the edit would appear to save and then silently revert.
        if (pendingIds.contains(product['id'])) {
          Log.i('OfflineDatabase',
              'syncProducts: keeping local edit for ${product['id']}');
          continue;
        }
        await txn.insert(
            'product',
            {
              'id': product['id'],
              'restaurant_id': restaurantId,
              'category_id': product['categoryId'] ?? product['category_id'],
              'name': product['name'],
              'name_ar':
                  product['nameAr'] ?? product['name_ar'] ?? product['name'],
              'description': product['description'],
              'image_url': product['imageUrl'] ?? product['image_url'],
              'type': product['type'] ?? 'FIXED',
              'price': (product['price'] as num?)?.toDouble() ?? 0.0,
              'is_active': _boolToInt(
                  product['isActive'] ?? product['is_active'] ?? true),
              'is_available': _boolToInt(
                  product['isAvailable'] ?? product['is_available'] ?? true),
              'show_on_web': _boolToInt(
                  product['showOnWeb'] ?? product['show_on_web'] ?? true),
              'updated_at': now,
            },
            conflictAlgorithm: ConflictAlgorithm.replace);

        // Sizes — replace all for this product
        await txn.delete('product_size',
            where: 'product_id = ?', whereArgs: [product['id']]);
        final sizes = product['sizes'] as List? ?? [];
        for (final size in sizes) {
          await txn.insert(
              'product_size',
              {
                'id': size['id'],
                'product_id': product['id'],
                'name': size['name'],
                'name_ar': size['nameAr'] ?? size['name_ar'] ?? size['name'],
                'price': size['price'],
                'sku': size['sku'],
                'prep_time': size['prepTime'] ?? size['prep_time'] ?? 15,
                'is_available': _boolToInt(
                    size['isAvailable'] ?? size['is_available'] ?? true),
                'show_on_web': _boolToInt(
                    size['showOnWeb'] ?? size['show_on_web'] ?? true),
                'updated_at': now,
              },
              conflictAlgorithm: ConflictAlgorithm.replace);
        }

        // Extras relations
        await txn.delete('product_extra_relation',
            where: 'product_id = ?', whereArgs: [product['id']]);
        final extras = product['extras'] as List? ?? [];
        for (final extra in extras) {
          await txn.insert(
              'product_extra_relation',
              {
                'product_id': product['id'],
                'extra_id': extra['id'],
              },
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
    });
  }

  static Future<void> syncGlobalExtras(
      List<Map<String, dynamic>> extras, String restaurantId) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      final serverIds = extras.map((e) => e['id'] as String).toSet();
      if (serverIds.isNotEmpty) {
        final placeholders = List.filled(serverIds.length, '?').join(',');
        await txn.rawDelete(
          'DELETE FROM global_extra WHERE restaurant_id = ? AND id NOT IN ($placeholders)',
          [restaurantId, ...serverIds],
        );
      } else {
        await txn.delete('global_extra',
            where: 'restaurant_id = ?', whereArgs: [restaurantId]);
      }
      for (final extra in extras) {
        await txn.insert(
            'global_extra',
            {
              'id': extra['id'],
              'restaurant_id': restaurantId,
              'name': extra['name'],
              'name_ar': extra['nameAr'] ?? extra['name_ar'] ?? extra['name'],
              'description': extra['description'],
              'price': extra['price'] ?? 0.0,
              'is_active':
                  _boolToInt(extra['isActive'] ?? extra['is_active'] ?? true),
              'show_on_web': _boolToInt(
                  extra['showOnWeb'] ?? extra['show_on_web'] ?? true),
              'updated_at': now,
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  static int _boolToInt(dynamic v) {
    if (v is bool) return v ? 1 : 0;
    if (v is int) return v;
    return 1;
  }

  static Future<void> syncAreas(
      List<Map<String, dynamic>> areas, String restaurantId) async {
    final db = await database;
    await db.transaction((txn) async {
      for (final area in areas) {
        final id = area['id'] as String? ?? '';
        if (id.isEmpty) continue;
        // Check if area exists locally and is soft-deleted — skip restore.
        final existing = await txn.query('area',
            columns: ['is_deleted'],
            where: 'id = ? AND restaurant_id = ?',
            whereArgs: [id, restaurantId]);
        if (existing.isNotEmpty) {
          final isDeleted = (existing.first['is_deleted'] as int?) ?? 0;
          if (isDeleted == 1) continue; // keep deleted
          // Update existing non-deleted area with server data.
          await txn.update(
              'area',
              {
                'name': area['name'],
                'name_ar': area['nameAr'],
                'delivery_fee': area['deliveryFee'],
                'min_order': area['minOrder'] ?? 0,
                'estimated_time': area['estimatedTime'] ?? 30,
                'is_active': (area['isActive'] as bool? ?? true) ? 1 : 0,
              },
              where: 'id = ?',
              whereArgs: [id]);
        } else {
          // Insert new area from server.
          await txn.insert('area', {
            'id': id,
            'restaurant_id': restaurantId,
            'name': area['name'],
            'name_ar': area['nameAr'],
            'delivery_fee': area['deliveryFee'],
            'min_order': area['minOrder'] ?? 0,
            'estimated_time': area['estimatedTime'] ?? 30,
            'is_active': (area['isActive'] as bool? ?? true) ? 1 : 0,
          });
        }
      }
    });
  }

  static Future<void> syncCustomers(
      List<Map<String, dynamic>> customers, String restaurantId) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('customer_address',
          where:
              'customer_id IN (SELECT id FROM customer WHERE restaurant_id = ?)',
          whereArgs: [restaurantId]);
      await txn.delete('customer',
          where: 'restaurant_id = ?', whereArgs: [restaurantId]);
      for (final customer in customers) {
        await txn.insert('customer', {
          'id': customer['id'],
          'restaurant_id': restaurantId,
          'name': customer['name'],
          'phone': customer['phone'],
          'total_orders': customer['totalOrders'] ?? 0,
          'total_spent': (customer['totalSpent'] ?? 0).toDouble(),
          'first_order_at': customer['firstOrderAt'],
          'last_order_at': customer['lastOrderAt'],
        });
        final addresses = customer['addresses'] as List? ?? [];
        for (final addr in addresses) {
          final addrId = addr['id'] as String?;
          if (addrId == null || addrId.isEmpty) continue;
          await txn.insert(
              'customer_address',
              {
                'id': addrId,
                'customer_id': customer['id'],
                'area_id': addr['areaId'],
                'address': addr['address'] ?? '',
                'building': addr['building'],
                'floor': addr['floor'],
                'apartment': addr['apartment'],
                'label': addr['label'],
                'landmark': addr['landmark'],
                'is_default':
                    (addr['isDefault'] == true || addr['isDefault'] == 1)
                        ? 1
                        : 0,
              },
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
    });
  }

  static Future<void> syncDrivers(
      List<Map<String, dynamic>> drivers, String restaurantId) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('driver',
          where: 'restaurant_id = ?', whereArgs: [restaurantId]);
      for (final driver in drivers) {
        await txn.insert('driver', {
          'id': driver['id'],
          'restaurant_id': restaurantId,
          'name': driver['name'],
          'phone': driver['phone'],
          'is_active': (driver['isActive'] == true) ? 1 : 0,
          'total_deliveries': driver['totalDeliveries'] ?? 0,
          'total_collected': (driver['totalCollected'] ?? 0).toDouble(),
        });
      }
    });
  }

  /// Upsert a single driver — used by periodic sync merge so drivers
  /// stay fresh without a full delete-and-reinsert of the whole table.
  static Future<void> saveDriver(
      Map<String, dynamic> driver, String restaurantId) async {
    final id = driver['id'] as String?;
    if (id == null || id.isEmpty) return;
    final db = await database;
    await db.insert(
        'driver',
        {
          'id': id,
          'restaurant_id': restaurantId,
          'name': driver['name'] ?? '',
          'phone': driver['phone'] ?? '',
          'is_active':
              (driver['isActive'] == true || driver['is_active'] == 1) ? 1 : 0,
          'total_deliveries':
              driver['totalDeliveries'] ?? driver['total_deliveries'] ?? 0,
          'total_collected': ((driver['totalCollected'] ??
                  driver['total_collected'] ??
                  0) as num)
              .toDouble(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> syncUsers(
      List<Map<String, dynamic>> users, String restaurantId) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('user',
          where: 'restaurant_id = ?', whereArgs: [restaurantId]);
      for (final user in users) {
        await txn.insert(
            'user',
            {
              'id': user['id'],
              'restaurant_id': restaurantId,
              'name': user['name'],
              'username': user['username'],
              'pin': user['pin'],
              'role': user['role'],
              'is_active': user['isActive'] == true ? 1 : 0,
              'branch_id': user['branchId'],
              'phone': user['phone'],
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  // ============ READ METHODS ============

  static Future<List<Map<String, dynamic>>> getCategories(
      String restaurantId) async {
    final db = await database;
    return await db.query('category',
        where: 'restaurant_id = ? AND is_active = 1',
        whereArgs: [restaurantId],
        orderBy: 'order_index ASC');
  }

  static Future<List<Map<String, dynamic>>> getProducts(String restaurantId,
      {String? categoryId}) async {
    final db = await database;
    String where = 'restaurant_id = ? AND is_active = 1';
    List<Object> args = [restaurantId];
    if (categoryId != null) {
      where += ' AND category_id = ?';
      args.add(categoryId);
    }
    return await db.query('product', where: where, whereArgs: args);
  }

  static Future<List<Map<String, dynamic>>> getProductSizes(
      String productId) async {
    final db = await database;
    return await db.query('product_size',
        where: 'product_id = ? AND is_available = 1', whereArgs: [productId]);
  }

  static Future<List<Map<String, dynamic>>> getProductExtras(
      String productId) async {
    final db = await database;
    return await db.rawQuery('''
      SELECT e.* FROM global_extra e
      JOIN product_extra_relation r ON e.id = r.extra_id
      WHERE r.product_id = ? AND e.is_active = 1
    ''', [productId]);
  }

  static Future<List<Map<String, dynamic>>> getGlobalExtras(
      String restaurantId) async {
    final db = await database;
    return await db.query('global_extra',
        where: 'restaurant_id = ? AND is_active = 1',
        whereArgs: [restaurantId]);
  }

  /// Returns ALL global extras for [restaurantId] (active and inactive).
  static Future<List<Map<String, dynamic>>> getAllGlobalExtras(
      String restaurantId) async {
    final db = await database;
    return await db.query('global_extra',
        where: 'restaurant_id = ?',
        whereArgs: [restaurantId],
        orderBy: 'name_ar ASC');
  }

  static Future<List<Map<String, dynamic>>> getAreas(
      String restaurantId) async {
    final db = await database;
    return await db.query('area',
        where: 'restaurant_id = ? AND is_active = 1',
        whereArgs: [restaurantId]);
  }

  /// Upsert a single customer into local DB (including any addresses in the map).
  /// Phone is the unique business key: if a customer with the same phone+restaurantId
  /// already exists, the ORIGINAL name is kept (phone = permanent identity).
  static Future<void> saveCustomer(
      Map<String, dynamic> customer, String restaurantId) async {
    final db = await database;
    final phone = (customer['phone'] as String? ?? '').trim();
    final incomingId = customer['id'] as String? ?? '';

    // Check if this phone already exists for this restaurant
    if (phone.isNotEmpty) {
      final existing = await db.query('customer',
          where: 'phone = ? AND restaurant_id = ?',
          whereArgs: [phone, restaurantId],
          limit: 1);
      if (existing.isNotEmpty) {
        final existingId = existing.first['id'] as String;
        // Update stats + timestamps but KEEP the original name
        await db.update(
            'customer',
            {
              'total_orders': (customer['totalOrders'] as num?)?.toInt() ??
                  (existing.first['total_orders'] as int? ?? 0),
              'total_spent': (customer['totalSpent'] as num?)?.toDouble() ??
                  (existing.first['total_spent'] as num?)?.toDouble() ??
                  0.0,
              'last_order_at':
                  customer['lastOrderAt'] ?? existing.first['last_order_at'],
              'last_modified': DateTime.now().millisecondsSinceEpoch,
            },
            where: 'id = ?',
            whereArgs: [existingId]);
        // Still save addresses if provided
        _saveCustomerAddresses(db, customer, existingId);
        return;
      }
    }

    // New customer — insert with the provided or generated ID
    final id = incomingId.isNotEmpty
        ? incomingId
        : DateTime.now().millisecondsSinceEpoch.toString();
    await db.insert(
        'customer',
        {
          'id': id,
          'restaurant_id': restaurantId,
          'name': customer['name'],
          'phone': phone,
          'total_orders': (customer['totalOrders'] as num?)?.toInt() ?? 0,
          'total_spent': (customer['totalSpent'] as num?)?.toDouble() ?? 0.0,
          'first_order_at': customer['firstOrderAt'],
          'last_order_at': customer['lastOrderAt'],
          'last_modified': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
    _saveCustomerAddresses(db, customer, id);
  }

  /// Helper: save addresses embedded in a customer map.
  static Future<void> _saveCustomerAddresses(
      Database db, Map<String, dynamic> customer, String customerId) async {
    // Save any addresses included in the customer map (camelCase keys from API/toJson)
    final rawAddrs = customer['addresses'] ?? customer['allAddresses'];
    final addresses = rawAddrs is List ? rawAddrs : <dynamic>[];
    for (final addr in addresses) {
      final a = addr is Map<String, dynamic> ? addr : <String, dynamic>{};
      final addrId = a['id'] as String?;
      if (addrId == null || addrId.isEmpty) continue;
      await db.insert(
          'customer_address',
          {
            'id': addrId,
            'customer_id': customerId,
            'area_id': a['areaId'],
            'address': a['address'] ?? '',
            'building': a['building'],
            'floor': a['floor'],
            'apartment': a['apartment'],
            'label': a['label'],
            'landmark': a['landmark'],
            'is_default':
                (a['isDefault'] == true || a['isDefault'] == 1) ? 1 : 0,
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  /// Upsert a single customer address (accepts camelCase or snake_case keys).
  static Future<void> saveCustomerAddress(Map<String, dynamic> addr) async {
    final db = await database;
    final id = addr['id'] as String?;
    if (id == null || id.isEmpty) return;
    await db.insert(
        'customer_address',
        {
          'id': id,
          'customer_id': addr['customerId'] ?? addr['customer_id'],
          'area_id': addr['areaId'] ?? addr['area_id'],
          'address': addr['address'] ?? addr['address_line'] ?? '',
          'building': addr['building'],
          'floor': addr['floor'],
          'apartment': addr['apartment'],
          'label': addr['label'],
          'landmark': addr['landmark'],
          'is_default': (addr['isDefault'] == true ||
                  addr['isDefault'] == 1 ||
                  addr['is_default'] == 1)
              ? 1
              : 0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<Map<String, dynamic>?> getCustomer(
      String restaurantId, String phone) async {
    final db = await database;
    final result = await db.query('customer',
        where: 'restaurant_id = ? AND phone = ?',
        whereArgs: [restaurantId, phone]);
    if (result.isEmpty) return null;
    return result.first;
  }

  /// Look up a customer by phone only (ignores restaurant scope). Phone is the
  /// unique business key, so this reliably detects returning customers even when
  /// the caller's restaurantId differs from how the record was stored/synced.
  static Future<Map<String, dynamic>?> getCustomerByPhone(String phone) async {
    final db = await database;
    final p = phone.trim();
    if (p.isEmpty) return null;
    final result = await db.query('customer',
        where: 'phone = ?', whereArgs: [p], limit: 1);
    if (result.isEmpty) return null;
    return result.first;
  }

  static Future<List<Map<String, dynamic>>> searchCustomers(String restaurantId,
      {String? query}) async {
    final db = await database;
    if (query != null && query.isNotEmpty) {
      return await db.query('customer',
          where: 'restaurant_id = ? AND (name LIKE ? OR phone LIKE ?)',
          whereArgs: [restaurantId, '%$query%', '%$query%'],
          orderBy: 'last_order_at DESC');
    }
    return await db.query('customer',
        where: 'restaurant_id = ?',
        whereArgs: [restaurantId],
        orderBy: 'last_order_at DESC');
  }

  static Future<Map<String, dynamic>?> getCustomerById(String id) async {
    final db = await database;
    final result = await db.query('customer', where: 'id = ?', whereArgs: [id]);
    if (result.isEmpty) return null;
    return result.first;
  }

  /// Remove one saved address.
  static Future<void> deleteCustomerAddressLocal(String addressId) async {
    if (addressId.isEmpty) return;
    final db = await database;
    await db
        .delete('customer_address', where: 'id = ?', whereArgs: [addressId]);
  }

  /// Change the text (and optionally the area) of one saved address.
  static Future<void> updateCustomerAddressText(
    String addressId,
    String address, {
    String? areaId,
  }) async {
    if (addressId.isEmpty) return;
    final db = await database;
    await db.update(
      'customer_address',
      {
        'address': address,
        if (areaId != null) 'area_id': areaId,
      },
      where: 'id = ?',
      whereArgs: [addressId],
    );
  }

  static Future<List<Map<String, dynamic>>> getCustomerAddresses(
      String customerId) async {
    final db = await database;
    return await db.query('customer_address',
        where: 'customer_id = ?', whereArgs: [customerId]);
  }

  static Future<List<Map<String, dynamic>>> getDrivers(
      String restaurantId) async {
    final db = await database;
    return await db
        .query('driver', where: 'restaurant_id = ?', whereArgs: [restaurantId]);
  }

  /// All delivery orders assigned to [driverId] (recent first).
  static Future<List<Map<String, dynamic>>> getDriverOrders(
      String driverId) async {
    final db = await database;
    return await db.rawQuery('''
      SELECT id, order_number, simple_order_number, customer_name, total, is_paid,
             status, created_at
      FROM "order"
      WHERE driver_id = ? AND deleted = 0
        AND status NOT IN ('CANCELLED', 'REJECTED')
      ORDER BY created_at DESC
      LIMIT 100
    ''', [driverId]);
  }

  /// Computes delivery count and collected amount for each driver from orders.
  static Future<Map<String, Map<String, dynamic>>> getDriverStats(
      String restaurantId) async {
    final db = await database;
    final deliveryRows = await db.rawQuery('''
      SELECT driver_id, COUNT(*) as count FROM "order"
      WHERE driver_id IS NOT NULL AND deleted = 0
        AND status NOT IN ('CANCELLED', 'REJECTED')
      GROUP BY driver_id
    ''');
    final collectionRows = await db.rawQuery('''
      SELECT driver_id, COALESCE(SUM(total), 0) as collected FROM "order"
      WHERE driver_id IS NOT NULL AND is_paid = 1 AND deleted = 0
      GROUP BY driver_id
    ''');

    final Map<String, Map<String, dynamic>> stats = {};
    for (final row in deliveryRows) {
      final id = row['driver_id'] as String;
      stats[id] = {
        'totalDeliveries': (row['count'] as int?) ?? 0,
        'totalCollected': 0.0,
      };
    }
    for (final row in collectionRows) {
      final id = row['driver_id'] as String;
      final collected = ((row['collected'] as num?) ?? 0).toDouble();
      if (stats.containsKey(id)) {
        stats[id]!['totalCollected'] = collected;
      } else {
        stats[id] = {'totalDeliveries': 0, 'totalCollected': collected};
      }
    }
    return stats;
  }

  static Future<Map<String, dynamic>?> getUserByPin(
      String pin, String restaurantId) async {
    final db = await database;
    final users = await db.query('"user"',
        where: 'restaurant_id = ? AND is_active = 1',
        whereArgs: [restaurantId]);
    for (final user in users) {
      final storedPin = user['pin'] as String? ?? '';
      bool match;
      if (storedPin.startsWith('\$2')) {
        match = BCrypt.checkpw(pin, storedPin);
      } else {
        // Backward-compat: plain-text PIN during migration period
        match = storedPin == pin;
      }
      if (match) return user;
    }
    return null;
  }

  /// Single-restaurant mode: find any active user matching [pin].
  /// If [requiredRole] is provided, only returns a match for that role.
  static Future<Map<String, dynamic>?> findUserByPin(String pin,
      {String? requiredRole}) async {
    final db = await database;
    final users = await db.query('"user"', where: 'is_active = 1');
    for (final user in users) {
      final storedPin = user['pin'] as String? ?? '';
      if (storedPin.isEmpty) continue;
      bool match;
      if (storedPin.startsWith('\$2')) {
        match = BCrypt.checkpw(pin, storedPin);
      } else {
        match = storedPin == pin;
      }
      if (!match) continue;
      if (requiredRole != null) {
        final role = (user['role'] as String? ?? '').toUpperCase();
        if (role != requiredRole.toUpperCase()) continue;
      }
      return user;
    }
    return null;
  }

  static Future<Map<String, dynamic>?> getRestaurant(String slug) async {
    final db = await database;
    final result =
        await db.query('restaurant', where: 'slug = ?', whereArgs: [slug]);
    if (result.isEmpty) return null;
    return result.first;
  }

  // ============ ORDER METHODS ============

  static Future<String> saveOrder(Map<String, dynamic> order) async {
    final db = await database;
    final id = order['id'] ?? DateTime.now().millisecondsSinceEpoch.toString();
    final newTs = (order['lastModified'] as int?) ??
        DateTime.now().millisecondsSinceEpoch;

    // LWW check: if the local record is already newer, do not overwrite it.
    // Also captures existing deleted flag to prevent sync from resurrecting
    // soft-deleted orders (reports filter WHERE deleted IS NULL OR deleted = 0).
    // Wrapped in try/catch: a pre-migration DB missing the column must not crash order save.
    int existingDeleted = 0;
    String existingDisplayNumber = '';
    try {
      final existing = await db.query('order',
          columns: ['last_modified', 'deleted', 'simple_order_number'],
          where: 'id = ?',
          whereArgs: [id],
          limit: 1);
      if (existing.isNotEmpty) {
        final storedTs = existing.first['last_modified'] as int? ?? 0;
        existingDeleted = (existing.first['deleted'] as int?) ?? 0;
        existingDisplayNumber =
            existing.first['simple_order_number']?.toString().trim() ?? '';
        if (storedTs > newTs) {
          Log.w('OfflineDatabase',
              '⏭ saveOrder: skip LWW (local=$storedTs > incoming=$newTs) id=$id');
          return id;
        }
      }
    } catch (e) {
      // Column may not exist yet on databases that haven't migrated — allow write
      Log.w('OfflineDatabase', '⚠️ saveOrder: LWW check skipped ($e)');
    }

    // The number assigned at acceptance/confirmation is final. Preserve it
    // when newer server data for the same web order is merged locally.
    final incomingDisplayNumber =
        order['simpleOrderNumber']?.toString().trim() ?? '';
    final isAssigningLocalNumber = order['hasLocalShiftNumber'] == true;
    final canonicalDisplayNumber =
        isAssigningLocalNumber && incomingDisplayNumber.isNotEmpty
            ? incomingDisplayNumber
            : existingDisplayNumber.isNotEmpty
                ? existingDisplayNumber
                : incomingDisplayNumber;
    final storedOrderNumber = canonicalDisplayNumber.isNotEmpty
        ? canonicalDisplayNumber
        : order['orderNumber'];

    // Atomic write: order header + items + extras in a single transaction.
    // Any failure rolls the entire save back, preventing orphaned order records.
    await db.transaction((txn) async {
      await txn.insert(
          'order',
          {
            'id': id,
            'local_id': id,
            // SQLite's order.restaurant_id references the local restaurant
            // table, not the branch.  Keep branchId for server sync, but
            // always prefer the canonical restaurantId for this FK.
            'restaurant_id': order['restaurantId'] ?? order['branchId'],
            'order_number': storedOrderNumber,
            'serial_number': order['serialNumber'],
            'simple_order_number': canonicalDisplayNumber,
            'type': order['type'],
            'status': order['status'] ?? 'PENDING',
            'source': order['source'] ?? 'POS',
            'customer_id': order['customerId'],
            'customer_name': order['customerName'],
            'customer_phone': order['customerPhone'],
            'area_id': order['areaId'],
            'delivery_address': order['deliveryAddress'],
            'delivery_fee': (order['deliveryFee'] ?? 0).toDouble(),
            'subtotal': (order['subtotal'] ?? 0).toDouble(),
            'total': (order['total'] ?? 0).toDouble(),
            'notes': order['notes'],
            'table_number': order['tableNumber'],
            'driver_id': order['driverId'],
            'is_paid':
                (order['isPaid'] == true || order['isPaid'] == 1) ? 1 : 0,
            'is_printed':
                (order['isPrinted'] == true || order['isPrinted'] == 1) ? 1 : 0,
            'is_synced':
                (order['isSynced'] == true || order['isSynced'] == 1) ? 1 : 0,
            'last_modified': newTs,
            'deleted': existingDeleted,
            'created_at':
                order['createdAt'] ?? DateTime.now().toIso8601String(),
            'shift_id': order['shiftId'],
            'rejected_by_id': order['rejectedById'],
            'rejected_by_name': order['rejectedByName'],
            'rejection_reason': order['rejectionReason'],
            'rejected_at': order['rejectedAt'],
          },
          conflictAlgorithm: ConflictAlgorithm.replace);

      final items = order['items'] as List? ?? [];
      if (items.isNotEmpty) {
        // Remove stale items/extras before reinserting to avoid duplicate rows
        // when syncing from server (server item IDs differ from local temp IDs).
        final oldItems = await txn.query('order_item',
            columns: ['id'], where: 'order_id = ?', whereArgs: [id]);
        for (final oldItem in oldItems) {
          await txn.delete('order_item_extra',
              where: 'order_item_id = ?', whereArgs: [oldItem['id']]);
        }
        await txn.delete('order_item', where: 'order_id = ?', whereArgs: [id]);

        for (int i = 0; i < items.length; i++) {
          final item = items[i] as Map;
          final itemId = item['id']?.toString() ?? '${id}_item_$i';
          await txn.insert('order_item', {
            'id': itemId,
            'order_id': id,
            'product_id': item['productId'],
            'product_name': item['productName'],
            'size_id': item['sizeId'],
            'size_name': item['sizeName'],
            'size_price': (item['sizePrice'] ?? 0).toDouble(),
            'quantity': item['quantity'],
            'unit_price': (item['unitPrice'] ?? 0).toDouble(),
            'total_price': (item['totalPrice'] ?? 0).toDouble(),
            'notes': item['notes'],
            'weight_grams': (item['weightGrams'] as num?)?.toDouble(),
          });

          final extras = item['extras'] as List? ?? [];
          for (int j = 0; j < extras.length; j++) {
            final extra = extras[j] as Map;
            await txn.insert('order_item_extra', {
              'id': '${itemId}_extra_${extra['extraId'] ?? j}',
              'order_item_id': itemId,
              'extra_id': extra['extraId'],
              'extra_name': extra['extraName'],
              'quantity': extra['quantity'] ?? 1,
              'unit_price': (extra['unitPrice'] ?? 0).toDouble(),
              'total_price': (extra['totalPrice'] ?? 0).toDouble(),
            });
          }
        }
      }
    });
    return id;
  }

  static Future<List<Map<String, dynamic>>> getPendingOrders() async {
    final db = await database;
    return await db.query('order',
        where: 'is_synced = 0 AND source = ?', whereArgs: ['POS']);
  }

  static Future<List<Map<String, dynamic>>> getWebOrders(
      String restaurantId) async {
    final db = await database;
    return await db.query('order',
        where:
            'restaurant_id = ? AND source = ? AND is_paid = 0 AND status != ?',
        whereArgs: [restaurantId, 'WEB', 'COMPLETED'],
        orderBy: 'created_at DESC');
  }

  static Future<List<Map<String, dynamic>>> getAllOrders(String restaurantId,
      {String? status, String? type}) async {
    final db = await database;
    String where = 'restaurant_id = ? AND (deleted IS NULL OR deleted = 0)';
    List<Object> args = [restaurantId];
    if (status != null && status != 'all') {
      where += ' AND status = ?';
      args.add(status);
    }
    if (type != null && type != 'all') {
      where += ' AND type = ?';
      args.add(type);
    }
    return await db.query('"order"',
        where: where, whereArgs: args, orderBy: 'created_at DESC');
  }

  /// Look up a customer's name and id from their order history when the
  /// dedicated customer table has no record for this phone number.
  static Future<Map<String, dynamic>?> getCustomerFromOrders(
      String restaurantId, String phone) async {
    final db = await database;
    final result = await db.query(
      '"order"',
      columns: [
        'customer_id',
        'customer_name',
        'customer_phone',
        'delivery_address'
      ],
      where: 'customer_phone = ? AND customer_name IS NOT NULL',
      whereArgs: [phone],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    if (result.isEmpty) return null;
    return result.first;
  }

  /// Live order count and spend for a phone number, counted from the orders
  /// this device actually holds.
  ///
  /// The `customer.total_orders` column is only ever written from a server
  /// response, so it does not move when the cashier rings up a sale. A regular
  /// customer could therefore be looked up at the till and come back reading
  /// "0 orders" while their history sat in the orders table all along.
  static Future<Map<String, num>> getCustomerOrderStats(String phone) async {
    final tail = phoneTail(phone);
    if (tail.isEmpty) return const {'orders': 0, 'spent': 0};
    final db = await database;
    final rows = await db.rawQuery(
      // Matched on the trailing digits rather than the whole string. The same
      // person is stored as 01001234567 at the till and +201001234567 by the
      // server, and an exact comparison counted those as two different people
      // — which is how a regular customer reported zero orders.
      //
      // deleted = 0 matters because orders are soft-deleted: cancelling a
      // sale, or clearing a shift, leaves the row in place. Counting those
      // would credit the customer with orders that no longer exist.
      // Exact match OR trailing digits. The exact form is what the order list
      // in the customer dialog uses and is known to work; the tail is what
      // catches the same person stored as 01001234567 here and +201001234567
      // by the server. Counting on the tail alone left the two disagreeing —
      // the dialog listed the orders while the column beside it read zero.
      'SELECT COUNT(*) AS n, COALESCE(SUM(total), 0) AS spent '
      'FROM "order" '
      'WHERE COALESCE(deleted, 0) = 0 '
      '  AND ('
      '        customer_phone = ?'
      "     OR REPLACE(REPLACE(REPLACE(COALESCE(customer_phone, ''), ' ', ''), '-', ''), '+', '') LIKE ?"
      '      )',
      [phone, '%$tail'],
    );
    if (rows.isEmpty) return const {'orders': 0, 'spent': 0};
    return {
      'orders': (rows.first['n'] as num?) ?? 0,
      'spent': (rows.first['spent'] as num?) ?? 0,
    };
  }

  /// The last nine digits of a phone number, ignoring spaces, dashes and any
  /// country prefix.
  ///
  /// Phone is the business key for a customer, but it is not written down the
  /// same way everywhere: typed as 01001234567 at the till and returned as
  /// +201001234567 by the server. Comparing the tail makes those the same
  /// person without a migration.
  static String phoneTail(String phone) {
    final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return '';
    return digits.length <= 9 ? digits : digits.substring(digits.length - 9);
  }

  /// Every distinct delivery address this customer has ordered to, newest
  /// first, each with the area it was delivered to.
  ///
  /// Used when the customer has no rows in `customer_address` — common for
  /// someone served at the till. The previous fallback took the single most
  /// recent order and built one address from it, which is why a customer with
  /// several saved addresses only ever offered the last one. It also dropped
  /// the area, so picking that address left the cart with no delivery zone and
  /// the sale was refused with "يرجى اختيار منطقة التوصيل".
  static Future<List<Map<String, dynamic>>> getCustomerAddressesFromOrders(
      String phone) async {
    if (phoneTail(phone).isEmpty) return const [];
    final db = await database;
    // MAX(created_at) keeps the newest use of each address for ordering, and
    // MAX(area_id) fills the zone in from whichever order recorded one — the
    // same address is not delivered to two different zones.
    return await db.rawQuery(
      'SELECT delivery_address AS address, MAX(area_id) AS area_id, '
      '       MAX(created_at) AS last_used '
      'FROM "order" '
      'WHERE COALESCE(deleted, 0) = 0 '
      "  AND REPLACE(REPLACE(REPLACE(COALESCE(customer_phone, ''), ' ', ''), '-', ''), '+', '') "
      '      LIKE ? '
      '  AND delivery_address IS NOT NULL '
      "  AND delivery_address != '' "
      'GROUP BY delivery_address '
      'ORDER BY last_used DESC',
      ['%${phoneTail(phone)}'],
    );
  }

  static Future<List<Map<String, dynamic>>> getUnpaidOrders(
      String restaurantId) async {
    final db = await database;
    // UPPER() makes the exclusion case-insensitive so both server-synced
    // lowercase statuses ('cancelled') and local uppercase ('CANCELLED') are
    // handled correctly.
    return await db.rawQuery(
      'SELECT * FROM "order" '
      "WHERE restaurant_id = ? AND is_paid = 0 "
      "AND (deleted IS NULL OR deleted = 0) "
      "AND UPPER(status) NOT IN ('CANCELLED','COMPLETED','REJECTED') "
      'ORDER BY created_at ASC',
      [restaurantId],
    );
  }

  /// Like [getUnpaidOrders] but also loads items and extras for each order.
  /// Used by UnpaidOrdersScreen so print operations have full item data.
  static Future<List<Map<String, dynamic>>> getUnpaidOrdersWithItems(
      String restaurantId) async {
    final db = await database;
    // UPPER() makes the exclusion case-insensitive: handles both server-synced
    // lowercase statuses ('cancelled') and local uppercase ('CANCELLED').
    final orders = await db.rawQuery(
      'SELECT * FROM "order" '
      "WHERE restaurant_id = ? AND is_paid = 0 "
      "AND (deleted IS NULL OR deleted = 0) "
      "AND UPPER(status) NOT IN ('CANCELLED','COMPLETED','REJECTED') "
      'ORDER BY created_at ASC',
      [restaurantId],
    );
    final result = <Map<String, dynamic>>[];
    for (final rawOrder in orders) {
      final order = Map<String, dynamic>.from(rawOrder);
      final orderId = rawOrder['id'] as String;
      final items = await db
          .query('order_item', where: 'order_id = ?', whereArgs: [orderId]);
      final itemsWithExtras = <Map<String, dynamic>>[];
      for (final rawItem in items) {
        final item = Map<String, dynamic>.from(rawItem);
        final extras = await db.query('order_item_extra',
            where: 'order_item_id = ?', whereArgs: [rawItem['id']]);
        item['extras'] =
            extras.map((e) => Map<String, dynamic>.from(e)).toList();
        itemsWithExtras.add(item);
      }
      order['items'] = itemsWithExtras;

      // If driver_id is set (assigned offline), synthesise a driverDelivery map
      // so Order.fromJson populates driverDelivery and the delivery card can
      // show the "تحصيل من الدليفري" button instead of "تسليم للدليفري".
      final driverId = rawOrder['driver_id'] as String?;
      if (driverId != null &&
          driverId.isNotEmpty &&
          order['driverDelivery'] == null) {
        final driverRows = await db.query(
          'driver',
          where: 'id = ?',
          whereArgs: [driverId],
          limit: 1,
        );
        final driverName = driverRows.isNotEmpty
            ? (driverRows.first['name'] as String? ?? '')
            : '';
        final driverPhone = driverRows.isNotEmpty
            ? (driverRows.first['phone'] as String? ?? '')
            : '';
        order['driverDelivery'] = {
          'driver': {'id': driverId, 'name': driverName, 'phone': driverPhone},
        };
      }

      result.add(order);
    }
    return result;
  }

  static Future<Map<String, dynamic>?> getOrderById(String orderId) async {
    final db = await database;
    final result =
        await db.query('order', where: 'id = ?', whereArgs: [orderId]);
    if (result.isEmpty) return null;
    // db.query returns unmodifiable maps — copy before mutating
    final order = Map<String, dynamic>.from(result.first);
    final items = await db
        .query('order_item', where: 'order_id = ?', whereArgs: [orderId]);
    order['items'] = [];
    for (final rawItem in items) {
      final item = Map<String, dynamic>.from(rawItem);
      final extras = await db.query('order_item_extra',
          where: 'order_item_id = ?', whereArgs: [rawItem['id']]);
      item['extras'] = extras;
      (order['items'] as List).add(item);
    }
    return order;
  }

  static Future<void> markOrderAsSynced(String orderId) async {
    final db = await database;
    await db.update('order',
        {'is_synced': 1, 'synced_at': DateTime.now().toIso8601String()},
        where: 'id = ?', whereArgs: [orderId]);
  }

  static Future<void> deleteOrder(String orderId) async {
    final db = await database;
    // Soft delete — keeps the row so the deletion can be synced to the server.
    // All read queries filter (deleted IS NULL OR deleted = 0) so this order
    // disappears from every screen on the next poll.
    await db.update(
      '"order"',
      {
        'deleted': 1,
        'last_modified': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [orderId],
    );
    // Cancel any pending INSERT/UPDATE sync queue entries — the order will be
    // re-queued as a DELETE by the caller if server sync is needed.
    try {
      await db.delete(
        'sync_queue',
        where: "entity = 'orders' AND local_id = ? AND is_synced = 0",
        whereArgs: [orderId],
      );
    } catch (e) {
      Log.w('OfflineDatabase', 'deleteOrder failed', e);
    }
  }

  /// Permanently deletes a product and its child rows (sizes, extra relations)
  /// from the local database.  Returns true if a row was actually removed.
  static Future<bool> deleteProduct(String productId) async {
    final db = await database;
    final count = await db.transaction<int>((txn) async {
      await txn.delete('product_size',
          where: 'product_id = ?', whereArgs: [productId]);
      await txn.delete('product_extra_relation',
          where: 'product_id = ?', whereArgs: [productId]);
      return txn.delete('product', where: 'id = ?', whereArgs: [productId]);
    });
    return count > 0;
  }

  /// Permanently deletes a category AND all its products (+ sizes/extras)
  /// from the local database in a single transaction.
  static Future<bool> deleteCategory(String categoryId) async {
    final db = await database;
    int categoryCount = 0;
    await db.transaction((txn) async {
      // 1. Find all products in this category
      final products = await txn.query('product',
          columns: ['id'], where: 'category_id = ?', whereArgs: [categoryId]);

      // 2. For each product, delete child rows
      for (final p in products) {
        final pid = p['id'] as String;
        await txn
            .delete('product_size', where: 'product_id = ?', whereArgs: [pid]);
        await txn.delete('product_extra_relation',
            where: 'product_id = ?', whereArgs: [pid]);
      }

      // 3. Delete all products in this category
      await txn
          .delete('product', where: 'category_id = ?', whereArgs: [categoryId]);

      // 4. Delete the category itself
      categoryCount = await txn
          .delete('category', where: 'id = ?', whereArgs: [categoryId]);
    });
    return categoryCount > 0;
  }

  /// Permanently deletes a customer and their addresses from the local DB.
  /// Delete a customer and detach them from their past orders.
  ///
  /// The orders themselves stay — takings and reports must not move — but they
  /// stop naming the customer. Without this the deletion did not hold: the
  /// till rebuilds an unknown caller from order history, so the name, phone
  /// and addresses of a deleted customer reappeared the moment their number
  /// was typed again.
  static Future<bool> deleteCustomer(String customerId) async {
    final db = await database;
    final rows = await db.query('customer',
        columns: ['phone'], where: 'id = ?', whereArgs: [customerId], limit: 1);
    final phone = rows.isEmpty ? '' : (rows.first['phone'] as String? ?? '');

    final count = await db.transaction<int>((txn) async {
      await txn.delete('customer_address',
          where: 'customer_id = ?', whereArgs: [customerId]);

      // Anonymise by id and, for orders taken before the customer row existed,
      // by phone as well.
      await txn.update(
        '"order"',
        {'customer_id': null, 'customer_name': '', 'customer_phone': ''},
        where: 'customer_id = ?',
        whereArgs: [customerId],
      );
      if (phone.isNotEmpty) {
        await txn.update(
          '"order"',
          {'customer_id': null, 'customer_name': '', 'customer_phone': ''},
          where: 'customer_phone = ?',
          whereArgs: [phone],
        );
      }

      return txn.delete('customer', where: 'id = ?', whereArgs: [customerId]);
    });
    return count > 0;
  }

  /// Wipe every locally stored customer, their addresses, and their identity
  /// on past orders.
  ///
  /// The orders themselves survive with their totals intact, so takings and
  /// reports do not move — they simply stop naming anyone. Intended for
  /// clearing out test data or a bad import.
  static Future<int> deleteAllCustomers() async {
    final db = await database;
    return db.transaction<int>((txn) async {
      await txn.delete('customer_address');
      await txn.update(
        '"order"',
        {'customer_id': null, 'customer_name': '', 'customer_phone': ''},
      );
      return txn.delete('customer');
    });
  }

  /// Permanently deletes a driver row from the local database.
  static Future<bool> deleteDriver(String driverId) async {
    final db = await database;
    final count =
        await db.delete('driver', where: 'id = ?', whereArgs: [driverId]);
    return count > 0;
  }

  /// Permanently deletes an area row from the local database.
  static Future<bool> deleteArea(String areaId) async {
    final db = await database;
    final count = await db.update('area', {'is_deleted': 1, 'is_active': 0},
        where: 'id = ?', whereArgs: [areaId]);
    return count > 0;
  }

  /// Permanently removes an area row (used during sync only).
  static Future<void> hardDeleteArea(String areaId) async {
    final db = await database;
    await db.delete('area', where: 'id = ?', whereArgs: [areaId]);
  }

  /// Permanently deletes a global extra row from the local database.
  static Future<bool> deleteGlobalExtra(String extraId) async {
    final db = await database;
    final count =
        await db.delete('global_extra', where: 'id = ?', whereArgs: [extraId]);
    return count > 0;
  }

  // ──────────────────────────────────────────────────────────────
  // Individual upsert helpers (local-first writes)
  // ──────────────────────────────────────────────────────────────

  static Future<void> upsertCategory(
      Map<String, dynamic> cat, String restaurantId) async {
    final db = await database;
    await db.insert(
        'category',
        {
          'id': cat['id'],
          'restaurant_id': restaurantId,
          'name': cat['name'] ?? cat['nameAr'] ?? '',
          'name_ar': cat['nameAr'] ?? cat['name_ar'] ?? cat['name'] ?? '',
          'description': cat['description'],
          'image_url': cat['imageUrl'] ?? cat['image_url'],
          'order_index': cat['orderIndex'] ?? cat['order_index'] ?? 0,
          'is_active': _boolToInt(cat['isActive'] ?? cat['is_active'] ?? true),
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> upsertProduct(
      Map<String, dynamic> product, String restaurantId) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      await txn.insert(
          'product',
          {
            'id': product['id'],
            'restaurant_id': restaurantId,
            'category_id': product['categoryId'] ?? product['category_id'],
            'name': product['name'] ?? product['nameAr'] ?? '',
            'name_ar': product['nameAr'] ??
                product['name_ar'] ??
                product['name'] ??
                '',
            'description': product['description'],
            'image_url': product['imageUrl'] ?? product['image_url'],
            'type': product['type'] ?? 'FIXED',
            'is_active':
                _boolToInt(product['isActive'] ?? product['is_active'] ?? true),
            'is_available': _boolToInt(
                product['isAvailable'] ?? product['is_available'] ?? true),
            'updated_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace);

      await txn.delete('product_size',
          where: 'product_id = ?', whereArgs: [product['id']]);
      final sizes = product['sizes'] as List? ?? [];
      for (final size in sizes) {
        final sizeMap =
            size is Map<String, dynamic> ? size : <String, dynamic>{};
        final sizeId = sizeMap['id'] as String?;
        if (sizeId == null || sizeId.isEmpty) continue;
        await txn.insert(
            'product_size',
            {
              'id': sizeId,
              'product_id': product['id'],
              'name': sizeMap['name'] ?? sizeMap['nameAr'] ?? '',
              'name_ar': sizeMap['nameAr'] ??
                  sizeMap['name_ar'] ??
                  sizeMap['name'] ??
                  '',
              'price': (sizeMap['price'] as num?)?.toDouble() ?? 0,
              'sku': sizeMap['sku'],
              'prep_time': sizeMap['prepTime'] ?? sizeMap['prep_time'] ?? 15,
              'is_available': 1,
              'updated_at': now,
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }

      await txn.delete('product_extra_relation',
          where: 'product_id = ?', whereArgs: [product['id']]);
      final extraIds = product['extraIds'] as List? ?? [];
      for (final eid in extraIds) {
        if (eid == null) continue;
        await txn.insert(
            'product_extra_relation',
            {
              'product_id': product['id'],
              'extra_id': eid.toString(),
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  static Future<void> upsertGlobalExtra(
      Map<String, dynamic> extra, String restaurantId) async {
    final db = await database;
    await db.insert(
        'global_extra',
        {
          'id': extra['id'],
          'restaurant_id': restaurantId,
          'name': extra['name'] ?? extra['nameAr'] ?? '',
          'name_ar': extra['nameAr'] ?? extra['name_ar'] ?? extra['name'] ?? '',
          'description': extra['description'],
          'price': (extra['price'] as num?)?.toDouble() ?? 0,
          'is_active':
              _boolToInt(extra['isActive'] ?? extra['is_active'] ?? true),
          'show_on_web':
              _boolToInt(extra['showOnWeb'] ?? extra['show_on_web'] ?? true),
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> upsertArea(
      Map<String, dynamic> area, String restaurantId) async {
    final db = await database;
    await db.insert(
        'area',
        {
          'id': area['id'],
          'restaurant_id': restaurantId,
          'name': area['name'] ?? area['nameAr'] ?? '',
          'name_ar': area['nameAr'] ?? area['name_ar'] ?? area['name'] ?? '',
          'delivery_fee':
              (area['deliveryFee'] ?? area['delivery_fee'] ?? 0 as num)
                  .toDouble(),
          'min_order':
              (area['minOrder'] ?? area['min_order'] ?? 0 as num).toDouble(),
          'estimated_time':
              area['estimatedTime'] ?? area['estimated_time'] ?? 30,
          'is_active':
              _boolToInt(area['isActive'] ?? area['is_active'] ?? true),
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> upsertUser(
      Map<String, dynamic> user, String restaurantId) async {
    final db = await database;
    final pin = (user['pin'] as String? ?? '').trim();
    await db.insert(
        '"user"',
        {
          'id': user['id'],
          'restaurant_id': restaurantId,
          'name': user['name'] ?? '',
          'username': user['username'] ?? '',
          if (pin.isNotEmpty) 'pin': pin,
          'role': user['role'] ?? 'CASHIER',
          'is_active':
              _boolToInt(user['isActive'] ?? user['is_active'] ?? true),
          'branch_id': user['branchId'] ?? user['branch_id'],
          'phone': user['phone'] ?? '',
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<bool> deleteUser(String userId) async {
    final db = await database;
    final count =
        await db.delete('"user"', where: 'id = ?', whereArgs: [userId]);
    return count > 0;
  }

  // All-inclusive query variants (include inactive records for admin management)

  static Future<List<Map<String, dynamic>>> getAllCategories(
      String restaurantId) async {
    final db = await database;
    return db.query('category',
        where: 'restaurant_id = ?',
        whereArgs: [restaurantId],
        orderBy: 'order_index ASC');
  }

  static Future<List<Map<String, dynamic>>> getAllAreas(
      String restaurantId) async {
    final db = await database;
    return db.query('area',
        where: 'restaurant_id = ? AND (is_deleted IS NULL OR is_deleted = 0)',
        whereArgs: [restaurantId],
        orderBy: 'name_ar ASC');
  }

  static Future<List<Map<String, dynamic>>> getAllDrivers(
      String restaurantId) async {
    final db = await database;
    return db.query('driver',
        where: 'restaurant_id = ?',
        whereArgs: [restaurantId],
        orderBy: 'name ASC');
  }

  static Future<List<Map<String, dynamic>>> getAllProducts(
      String restaurantId) async {
    final db = await database;
    return db.query('product',
        where: 'restaurant_id = ?', whereArgs: [restaurantId]);
  }

  static Future<List<Map<String, dynamic>>> getUsers(
      String restaurantId) async {
    final db = await database;
    return db.query('"user"',
        where: 'restaurant_id = ?',
        whereArgs: [restaurantId],
        orderBy: 'name ASC');
  }

  /// After a full server sync, soft-deletes local orders that no longer exist
  /// on the server. Guards against destroying offline-created orders that are
  /// still pending INSERT in the sync queue.
  static Future<void> purgeStaleServerOrders(
      String restaurantId, Set<String> serverIds) async {
    if (serverIds.isEmpty) return;
    final db = await database;
    final placeholders = serverIds.map((_) => '?').join(',');
    await db.rawUpdate('''
      UPDATE "order"
      SET deleted = 1, last_modified = ?
      WHERE restaurant_id = ?
        AND (deleted IS NULL OR deleted = 0)
        AND id NOT IN ($placeholders)
        AND id NOT IN (
          SELECT local_id FROM sync_queue
          WHERE entity = 'orders' AND sync_action = 'INSERT' AND is_synced = 0
        )
    ''', [
      DateTime.now().millisecondsSinceEpoch,
      restaurantId,
      ...serverIds,
    ]);
  }

  static Future<void> updateOrderStatus(String orderId, String status) async {
    final db = await database;
    await db.update(
        'order',
        {
          'status': status,
          'last_modified': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [orderId]);
  }

  /// Assign a driver to an order locally (offline-first).
  /// Sets driver_id and flips status to 'handed_to_driver' so
  /// UnpaidOrdersScreen can switch the button to "تحصيل من الدليفري".
  static Future<void> updateOrderDriver(String orderId, String driverId) async {
    final db = await database;
    await db.update(
        'order',
        {
          'driver_id': driverId,
          'status': 'handed_to_driver',
          'last_modified': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [orderId]);
  }

  static Future<void> updateOrderPayment(String orderId, bool isPaid) async {
    final db = await database;
    await db.update(
        'order',
        {
          'is_paid': isPaid ? 1 : 0,
          'last_modified': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [orderId]);
  }

  /// Full field update for edit-order flow (offline-first, no server call).
  /// Updates the order row and replaces its items when [data] contains 'items'.
  static Future<void> updateOrderLocally(
    String orderId,
    Map<String, dynamic> data,
  ) async {
    final db = await database;
    final ts = DateTime.now().millisecondsSinceEpoch;

    final update = <String, dynamic>{'last_modified': ts, 'is_synced': 0};
    if (data.containsKey('type')) update['type'] = data['type'];
    if (data.containsKey('status')) update['status'] = data['status'];
    if (data.containsKey('isPaid')) {
      update['is_paid'] = data['isPaid'] == true ? 1 : 0;
    }
    if (data.containsKey('customerName')) {
      update['customer_name'] = data['customerName'];
    }
    if (data.containsKey('customerPhone')) {
      update['customer_phone'] = data['customerPhone'];
    }
    if (data.containsKey('deliveryAddress')) {
      update['delivery_address'] = data['deliveryAddress'];
    }
    if (data.containsKey('areaId')) update['area_id'] = data['areaId'];
    if (data.containsKey('notes')) update['notes'] = data['notes'];
    if (data.containsKey('deliveryFee')) {
      update['delivery_fee'] = (data['deliveryFee'] as num?)?.toDouble() ?? 0;
    }
    if (data.containsKey('subtotal')) {
      update['subtotal'] = (data['subtotal'] as num?)?.toDouble();
    }
    if (data.containsKey('total')) {
      update['total'] = (data['total'] as num?)?.toDouble();
    }

    await db.update('"order"', update, where: 'id = ?', whereArgs: [orderId]);

    final itemsList = data['items'] as List?;
    if (itemsList != null) {
      final oldItems = await db.query('order_item',
          columns: ['id'], where: 'order_id = ?', whereArgs: [orderId]);
      for (final old in oldItems) {
        await db.delete('order_item_extra',
            where: 'order_item_id = ?', whereArgs: [old['id']]);
      }
      await db
          .delete('order_item', where: 'order_id = ?', whereArgs: [orderId]);

      for (int i = 0; i < itemsList.length; i++) {
        final item = itemsList[i] as Map;
        final itemId = '${orderId}_item_$i';
        await db.insert('order_item', {
          'id': itemId,
          'order_id': orderId,
          'product_id': item['productId'],
          'product_name': item['productName'],
          'size_id': item['sizeId'],
          'size_name': item['sizeName'],
          'size_price': (item['sizePrice'] ?? 0).toDouble(),
          'quantity': item['quantity'],
          'unit_price': (item['unitPrice'] ?? 0).toDouble(),
          'total_price': (item['totalPrice'] ?? 0).toDouble(),
          'notes': item['notes'],
          'weight_grams': (item['weightGrams'] as num?)?.toDouble(),
        });
      }
    }
  }

  /// Atomically marks an order COMPLETED + paid across ALL rows that belong to
  /// the same logical order (local UUID row AND any duplicate server-UUID row
  /// that arrived via sync). Using the same [ts] for both updates ensures the
  /// dedup logic in [loadLocalOrders] always sees the correct values regardless
  /// of which row wins the last_modified comparison.
  static Future<void> markOrderCompletedAndPaid(
      String orderId, String orderNumber) async {
    final db = await database;
    final ts = DateTime.now().millisecondsSinceEpoch;
    final payload = {'status': 'COMPLETED', 'is_paid': 1, 'last_modified': ts};
    await db.update('"order"', payload, where: 'id = ?', whereArgs: [orderId]);
    if (orderNumber.isNotEmpty) {
      await db.update('"order"', payload,
          where:
              'order_number = ? AND id != ? AND (deleted IS NULL OR deleted = 0)',
          whereArgs: [orderNumber, orderId]);
    }
  }

  // ============ SYNC METADATA ==========

  static Future<void> updateLastSync(String key) async {
    final db = await database;
    await db.insert(
        'sync_metadata',
        {
          'key': key,
          'last_sync_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<DateTime?> getLastSync(String key) async {
    final db = await database;
    final result =
        await db.query('sync_metadata', where: 'key = ?', whereArgs: [key]);
    if (result.isEmpty) return null;
    return DateTime.parse(result.first['last_sync_at'] as String);
  }

  // ============ PREFERENCES ==========

  static Future<void> savePreference(String key, String value) async {
    final db = await database;
    await db.insert('preferences', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<String?> getPreference(String key) async {
    final db = await database;
    final result =
        await db.query('preferences', where: 'key = ?', whereArgs: [key]);
    if (result.isEmpty) return null;
    return result.first['value'] as String?;
  }

  // ============ WEB ORDERS STATUS ==========

  /// Persist the accepting_web_orders flag locally so the POS can show
  /// the correct toggle state even when the server is offline.
  static Future<void> updateWebOrdersStatus(String slug, bool accepting) async {
    final db = await database;
    await db.update(
      'restaurant',
      {'accepting_web_orders': accepting ? 1 : 0},
      where: 'slug = ?',
      whereArgs: [slug],
    );
  }
}

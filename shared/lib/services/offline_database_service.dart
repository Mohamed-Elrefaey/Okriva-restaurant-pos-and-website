import 'package:bcrypt/bcrypt.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart';
class OfflineDatabaseService {
  static Database? _database;
  static bool _isInitialized = false;

  static Future<void> init() async {
    if (_isInitialized) return;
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
    return await openDatabase(
      path,
      version: 11,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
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
        order_index INTEGER,
        is_active INTEGER,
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
        is_active INTEGER,
        is_available INTEGER,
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
        FOREIGN KEY (product_id) REFERENCES product(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE global_extra (
        id TEXT PRIMARY KEY,
        restaurant_id TEXT,
        name TEXT,
        name_ar TEXT,
        price REAL,
        is_active INTEGER,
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

  static Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 7) {
      // ALTER TABLE ADD COLUMN forbids expression defaults — use 0 then back-fill.
      try {
        await db.execute('ALTER TABLE "order" ADD COLUMN last_modified INTEGER DEFAULT 0');
        await db.execute('UPDATE "order" SET last_modified = CAST(strftime(\'%s\', \'now\') AS INTEGER) WHERE last_modified IS NULL OR last_modified = 0');
      } catch (_) {}
      try { await db.execute('ALTER TABLE "order" ADD COLUMN deleted INTEGER DEFAULT 0'); } catch (_) {}
    }
    if (oldVersion < 8) {
      try {
        await db.execute('ALTER TABLE "order" ADD COLUMN last_modified INTEGER DEFAULT 0');
        await db.execute('UPDATE "order" SET last_modified = CAST(strftime(\'%s\', \'now\') AS INTEGER) WHERE last_modified IS NULL OR last_modified = 0');
      } catch (_) {}
      try { await db.execute('ALTER TABLE customer ADD COLUMN last_modified INTEGER'); } catch (_) {}
    }
    if (oldVersion < 9) {
      // Safety net for DBs at v8 that were created before the column existed.
      // PRAGMA-guard prevents duplicate-column errors; no expression defaults used.
      final orderCols = await db.rawQuery('PRAGMA table_info("order")');
      if (!orderCols.any((c) => c['name'] == 'last_modified')) {
        await db.execute('ALTER TABLE "order" ADD COLUMN last_modified INTEGER DEFAULT 0');
        await db.execute('UPDATE "order" SET last_modified = CAST(strftime(\'%s\', \'now\') AS INTEGER) WHERE last_modified IS NULL OR last_modified = 0');
        debugPrint('DB migration v9: added last_modified to "order"');
      }
      if (!orderCols.any((c) => c['name'] == 'deleted')) {
        await db.execute('ALTER TABLE "order" ADD COLUMN deleted INTEGER DEFAULT 0');
        debugPrint('DB migration v9: added deleted to "order"');
      }
      final customerCols = await db.rawQuery('PRAGMA table_info(customer)');
      if (!customerCols.any((c) => c['name'] == 'last_modified')) {
        await db.execute('ALTER TABLE customer ADD COLUMN last_modified INTEGER');
        debugPrint('DB migration v9: added last_modified to customer');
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
        debugPrint('DB migration v10: patched orders with NULL restaurant_id');
      } catch (e) {
        debugPrint('DB migration v10: patch failed (non-fatal): $e');
      }
    }
    if (oldVersion < 11) {
      try {
        await db.execute('ALTER TABLE customer_address ADD COLUMN landmark TEXT');
        debugPrint('DB migration v11: added landmark to customer_address');
      } catch (_) {}
    }
  }

  // ============ SYNC METHODS ============

  static Future<void> syncRestaurant(Map<String, dynamic> restaurant) async {
    final db = await database;
    await db.insert('restaurant', {
      'id': restaurant['id'],
      'slug': restaurant['slug'],
      'name': restaurant['name'],
      'name_ar': restaurant['nameAr'],
      'is_active': restaurant['isActive'] ? 1 : 0,
      'accepting_web_orders': restaurant['acceptingWebOrders'] ? 1 : 0,
      'current_serial_number': restaurant['currentSerialNumber'] ?? 0,
      'last_synced': DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> syncCategories(List<Map<String, dynamic>> categories, String restaurantId) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('category', where: 'restaurant_id = ?', whereArgs: [restaurantId]);
      for (final cat in categories) {
        await txn.insert('category', {
          'id': cat['id'],
          'restaurant_id': restaurantId,
          'name': cat['name'],
          'name_ar': cat['nameAr'],
          'description': cat['description'],
          'order_index': cat['orderIndex'] ?? cat['sortOrder'] ?? 0,
          'is_active': cat['isActive'] ? 1 : 0,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  static Future<void> syncProducts(List<Map<String, dynamic>> products, String restaurantId) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('product_size',
          where: 'product_id IN (SELECT id FROM product WHERE restaurant_id = ?)',
          whereArgs: [restaurantId]);
      await txn.delete('product_extra_relation',
          where: 'product_id IN (SELECT id FROM product WHERE restaurant_id = ?)',
          whereArgs: [restaurantId]);
      await txn.delete('product', where: 'restaurant_id = ?', whereArgs: [restaurantId]);

      for (final product in products) {
        await txn.insert('product', {
          'id': product['id'],
          'restaurant_id': restaurantId,
          'category_id': product['categoryId'],
          'name': product['name'],
          'name_ar': product['nameAr'],
          'description': product['description'],
          'image_url': product['imageUrl'],
          'type': product['type'],
          'is_active': product['isActive'] ? 1 : 0,
          'is_available': product['isAvailable'] ? 1 : 0,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        final sizes = product['sizes'] as List? ?? [];
        for (final size in sizes) {
          await txn.insert('product_size', {
            'id': size['id'],
            'product_id': product['id'],
            'name': size['name'],
            'name_ar': size['nameAr'],
            'price': size['price'],
            'sku': size['sku'],
            'prep_time': size['prepTime'] ?? 15,
            'is_available': 1,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        final extras = product['extras'] as List? ?? [];
        for (final extra in extras) {
          await txn.insert('product_extra_relation', {
            'product_id': product['id'],
            'extra_id': extra['id'],
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
    });
  }

  static Future<void> syncGlobalExtras(List<Map<String, dynamic>> extras, String restaurantId) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('global_extra', where: 'restaurant_id = ?', whereArgs: [restaurantId]);
      for (final extra in extras) {
        await txn.insert('global_extra', {
          'id': extra['id'],
          'restaurant_id': restaurantId,
          'name': extra['name'],
          'name_ar': extra['nameAr'],
          'price': extra['price'],
          'is_active': extra['isActive'] ? 1 : 0,
        });
      }
    });
  }

  static Future<void> syncAreas(List<Map<String, dynamic>> areas, String restaurantId) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('area', where: 'restaurant_id = ?', whereArgs: [restaurantId]);
      for (final area in areas) {
        await txn.insert('area', {
          'id': area['id'],
          'restaurant_id': restaurantId,
          'name': area['name'],
          'name_ar': area['nameAr'],
          'delivery_fee': area['deliveryFee'],
          'min_order': area['minOrder'] ?? 0,
          'estimated_time': area['estimatedTime'] ?? 30,
          'is_active': area['isActive'] ? 1 : 0,
        });
      }
    });
  }

  static Future<void> syncCustomers(List<Map<String, dynamic>> customers, String restaurantId) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('customer_address',
          where: 'customer_id IN (SELECT id FROM customer WHERE restaurant_id = ?)',
          whereArgs: [restaurantId]);
      await txn.delete('customer', where: 'restaurant_id = ?', whereArgs: [restaurantId]);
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
          await txn.insert('customer_address', {
            'id': addrId,
            'customer_id': customer['id'],
            'area_id': addr['areaId'],
            'address': addr['address'] ?? '',
            'building': addr['building'],
            'floor': addr['floor'],
            'apartment': addr['apartment'],
            'label': addr['label'],
            'landmark': addr['landmark'],
            'is_default': (addr['isDefault'] == true || addr['isDefault'] == 1) ? 1 : 0,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
    });
  }

  static Future<void> syncDrivers(List<Map<String, dynamic>> drivers, String restaurantId) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('driver', where: 'restaurant_id = ?', whereArgs: [restaurantId]);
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
  static Future<void> saveDriver(Map<String, dynamic> driver, String restaurantId) async {
    final id = driver['id'] as String?;
    if (id == null || id.isEmpty) return;
    final db = await database;
    await db.insert('driver', {
      'id': id,
      'restaurant_id': restaurantId,
      'name': driver['name'] ?? '',
      'phone': driver['phone'] ?? '',
      'is_active': (driver['isActive'] == true || driver['is_active'] == 1) ? 1 : 0,
      'total_deliveries': driver['totalDeliveries'] ?? driver['total_deliveries'] ?? 0,
      'total_collected': ((driver['totalCollected'] ?? driver['total_collected'] ?? 0) as num).toDouble(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> syncUsers(List<Map<String, dynamic>> users, String restaurantId) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('user', where: 'restaurant_id = ?', whereArgs: [restaurantId]);
      for (final user in users) {
        await txn.insert('user', {
          'id': user['id'],
          'restaurant_id': restaurantId,
          'name': user['name'],
          'username': user['username'],
          'pin': user['pin'],
          'role': user['role'],
          'is_active': user['isActive'] == true ? 1 : 0,
          'branch_id': user['branchId'],
          'phone': user['phone'],
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  // ============ READ METHODS ============

  static Future<List<Map<String, dynamic>>> getCategories(String restaurantId) async {
    final db = await database;
    return await db.query('category',
        where: 'restaurant_id = ? AND is_active = 1',
        whereArgs: [restaurantId],
        orderBy: 'order_index ASC');
  }

  static Future<List<Map<String, dynamic>>> getProducts(String restaurantId, {String? categoryId}) async {
    final db = await database;
    String where = 'restaurant_id = ? AND is_active = 1';
    List<Object> args = [restaurantId];
    if (categoryId != null) {
      where += ' AND category_id = ?';
      args.add(categoryId);
    }
    return await db.query('product', where: where, whereArgs: args);
  }

  static Future<List<Map<String, dynamic>>> getProductSizes(String productId) async {
    final db = await database;
    return await db.query('product_size',
        where: 'product_id = ? AND is_available = 1',
        whereArgs: [productId]);
  }

  static Future<List<Map<String, dynamic>>> getProductExtras(String productId) async {
    final db = await database;
    return await db.rawQuery('''
      SELECT e.* FROM global_extra e
      JOIN product_extra_relation r ON e.id = r.extra_id
      WHERE r.product_id = ? AND e.is_active = 1
    ''', [productId]);
  }

  static Future<List<Map<String, dynamic>>> getGlobalExtras(String restaurantId) async {
    final db = await database;
    return await db.query('global_extra',
        where: 'restaurant_id = ? AND is_active = 1',
        whereArgs: [restaurantId]);
  }

  /// Returns ALL global extras for [restaurantId] (active and inactive).
  static Future<List<Map<String, dynamic>>> getAllGlobalExtras(String restaurantId) async {
    final db = await database;
    return await db.query('global_extra',
        where: 'restaurant_id = ?',
        whereArgs: [restaurantId],
        orderBy: 'name_ar ASC');
  }

  static Future<List<Map<String, dynamic>>> getAreas(String restaurantId) async {
    final db = await database;
    return await db.query('area',
        where: 'restaurant_id = ? AND is_active = 1',
        whereArgs: [restaurantId]);
  }

  /// Upsert a single customer into local DB (including any addresses in the map).
  static Future<void> saveCustomer(Map<String, dynamic> customer, String restaurantId) async {
    if ((customer['id'] as String?)?.isEmpty ?? true) return;
    final db = await database;
    await db.insert('customer', {
      'id': customer['id'],
      'restaurant_id': restaurantId,
      'name': customer['name'],
      'phone': customer['phone'] ?? '',
      'total_orders': (customer['totalOrders'] as num?)?.toInt() ?? 0,
      'total_spent': (customer['totalSpent'] as num?)?.toDouble() ?? 0.0,
      'first_order_at': customer['firstOrderAt'],
      'last_order_at': customer['lastOrderAt'],
      'last_modified': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);

    // Save any addresses included in the customer map (camelCase keys from API/toJson)
    final rawAddrs = customer['addresses'] ?? customer['allAddresses'];
    final addresses = rawAddrs is List ? rawAddrs : <dynamic>[];
    for (final addr in addresses) {
      final a = addr is Map<String, dynamic> ? addr : <String, dynamic>{};
      final addrId = a['id'] as String?;
      if (addrId == null || addrId.isEmpty) continue;
      await db.insert('customer_address', {
        'id': addrId,
        'customer_id': customer['id'],
        'area_id': a['areaId'],
        'address': a['address'] ?? '',
        'building': a['building'],
        'floor': a['floor'],
        'apartment': a['apartment'],
        'label': a['label'],
        'landmark': a['landmark'],
        'is_default': (a['isDefault'] == true || a['isDefault'] == 1) ? 1 : 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  /// Upsert a single customer address (accepts camelCase or snake_case keys).
  static Future<void> saveCustomerAddress(Map<String, dynamic> addr) async {
    final db = await database;
    final id = addr['id'] as String?;
    if (id == null || id.isEmpty) return;
    await db.insert('customer_address', {
      'id': id,
      'customer_id': addr['customerId'] ?? addr['customer_id'],
      'area_id': addr['areaId'] ?? addr['area_id'],
      'address': addr['address'] ?? addr['address_line'] ?? '',
      'building': addr['building'],
      'floor': addr['floor'],
      'apartment': addr['apartment'],
      'label': addr['label'],
      'landmark': addr['landmark'],
      'is_default': (addr['isDefault'] == true || addr['isDefault'] == 1 ||
              addr['is_default'] == 1)
          ? 1
          : 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<Map<String, dynamic>?> getCustomer(String restaurantId, String phone) async {
    final db = await database;
    final result = await db.query('customer',
        where: 'restaurant_id = ? AND phone = ?',
        whereArgs: [restaurantId, phone]);
    if (result.isEmpty) return null;
    return result.first;
  }

  static Future<List<Map<String, dynamic>>> searchCustomers(String restaurantId, {String? query}) async {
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

  static Future<List<Map<String, dynamic>>> getCustomerAddresses(String customerId) async {
    final db = await database;
    return await db.query('customer_address',
        where: 'customer_id = ?',
        whereArgs: [customerId]);
  }

  static Future<List<Map<String, dynamic>>> getDrivers(String restaurantId) async {
    final db = await database;
    return await db.query('driver',
        where: 'restaurant_id = ? AND is_active = 1',
        whereArgs: [restaurantId]);
  }

  static Future<Map<String, dynamic>?> getUserByPin(String pin, String restaurantId) async {
    final db = await database;
    final users = await db.query('user',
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

  static Future<Map<String, dynamic>?> getRestaurant(String slug) async {
    final db = await database;
    final result = await db.query('restaurant', where: 'slug = ?', whereArgs: [slug]);
    if (result.isEmpty) return null;
    return result.first;
  }

  // ============ ORDER METHODS ============

  static Future<String> saveOrder(Map<String, dynamic> order) async {
    final db = await database;
    final id = order['id'] ?? DateTime.now().millisecondsSinceEpoch.toString();
    final newTs = (order['lastModified'] as int?) ?? DateTime.now().millisecondsSinceEpoch;

    // LWW check: if the local record is already newer, do not overwrite it.
    // Wrapped in try/catch: a pre-migration DB missing the column must not crash order save.
    try {
      final existing = await db.query('order',
          columns: ['last_modified'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (existing.isNotEmpty) {
        final storedTs = existing.first['last_modified'] as int? ?? 0;
        if (storedTs > newTs) {
          debugPrint('⏭ saveOrder: skip LWW (local=$storedTs > incoming=$newTs) id=$id');
          return id;
        }
      }
    } catch (e) {
      // Column may not exist yet on databases that haven't migrated — allow write
      debugPrint('⚠️ saveOrder: LWW check skipped ($e)');
    }

    // Atomic write: order header + items + extras in a single transaction.
    // Any failure rolls the entire save back, preventing orphaned order records.
    await db.transaction((txn) async {
      await txn.insert('order', {
        'id': id,
        'local_id': id,
        'restaurant_id': order['branchId'] ?? order['restaurantId'],
        'order_number': order['orderNumber'],
        'serial_number': order['serialNumber'],
        'simple_order_number': order['simpleOrderNumber'],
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
        'is_paid': (order['isPaid'] == true || order['isPaid'] == 1) ? 1 : 0,
        'is_printed': (order['isPrinted'] == true || order['isPrinted'] == 1) ? 1 : 0,
        'is_synced': (order['isSynced'] == true || order['isSynced'] == 1) ? 1 : 0,
        'last_modified': newTs,
        'deleted': 0,
        'created_at': order['createdAt'] ?? DateTime.now().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);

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
        where: 'is_synced = 0 AND source = ?',
        whereArgs: ['POS']);
  }

  static Future<List<Map<String, dynamic>>> getWebOrders(String restaurantId) async {
    final db = await database;
    return await db.query('order',
        where: 'restaurant_id = ? AND source = ? AND is_paid = 0 AND status != ?',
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
      columns: ['customer_id', 'customer_name', 'customer_phone'],
      where: 'customer_phone = ? AND customer_name IS NOT NULL',
      whereArgs: [phone],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    if (result.isEmpty) return null;
    return result.first;
  }

  static Future<List<Map<String, dynamic>>> getUnpaidOrders(String restaurantId) async {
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
      final items =
          await db.query('order_item', where: 'order_id = ?', whereArgs: [orderId]);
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
      if (driverId != null && driverId.isNotEmpty && order['driverDelivery'] == null) {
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
    final result = await db.query('order', where: 'id = ?', whereArgs: [orderId]);
    if (result.isEmpty) return null;
    // db.query returns unmodifiable maps — copy before mutating
    final order = Map<String, dynamic>.from(result.first);
    final items = await db.query('order_item',
        where: 'order_id = ?', whereArgs: [orderId]);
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
    } catch (_) {}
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
    await db.update('order', {
      'status': status,
      'last_modified': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: [orderId]);
  }

  /// Assign a driver to an order locally (offline-first).
  /// Sets driver_id and flips status to 'handed_to_driver' so
  /// UnpaidOrdersScreen can switch the button to "تحصيل من الدليفري".
  static Future<void> updateOrderDriver(String orderId, String driverId) async {
    final db = await database;
    await db.update('order', {
      'driver_id': driverId,
      'status': 'handed_to_driver',
      'last_modified': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: [orderId]);
  }

  static Future<void> updateOrderPayment(String orderId, bool isPaid) async {
    final db = await database;
    await db.update('order', {
      'is_paid': isPaid ? 1 : 0,
      'last_modified': DateTime.now().millisecondsSinceEpoch,
    }, where: 'id = ?', whereArgs: [orderId]);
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
    await db.update('"order"', payload,
        where: 'id = ?', whereArgs: [orderId]);
    if (orderNumber.isNotEmpty) {
      await db.update('"order"', payload,
          where: 'order_number = ? AND id != ? AND (deleted IS NULL OR deleted = 0)',
          whereArgs: [orderNumber, orderId]);
    }
  }

  // ============ SYNC METADATA ==========

  static Future<void> updateLastSync(String key) async {
    final db = await database;
    await db.insert('sync_metadata', {
      'key': key,
      'last_sync_at': DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<DateTime?> getLastSync(String key) async {
    final db = await database;
    final result = await db.query('sync_metadata',
        where: 'key = ?', whereArgs: [key]);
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
    final result = await db.query('preferences',
        where: 'key = ?', whereArgs: [key]);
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

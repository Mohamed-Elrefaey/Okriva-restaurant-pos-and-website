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
      version: 6,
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
          await txn.insert('customer_address', {
            'id': addr['id'],
            'customer_id': customer['id'],
            'area_id': addr['areaId'],
            'address': addr['address'],
            'building': addr['building'],
            'floor': addr['floor'],
            'apartment': addr['apartment'],
            'label': addr['label'],
            'is_default': addr['isDefault'] ? 1 : 0,
          });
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
          'is_active': driver['isActive'] ? 1 : 0,
          'total_deliveries': driver['totalDeliveries'] ?? 0,
          'total_collected': (driver['totalCollected'] ?? 0).toDouble(),
        });
      }
    });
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
          'is_active': user['isActive'] ? 1 : 0,
        });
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

  static Future<List<Map<String, dynamic>>> getAreas(String restaurantId) async {
    final db = await database;
    return await db.query('area',
        where: 'restaurant_id = ? AND is_active = 1',
        whereArgs: [restaurantId]);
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
    final result = await db.query('user',
        where: 'pin = ? AND restaurant_id = ? AND is_active = 1',
        whereArgs: [pin, restaurantId]);
    if (result.isEmpty) return null;
    return result.first;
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
    await db.insert('order', {
      'id': id,
      'local_id': id,
      'restaurant_id': order['restaurantId'],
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
      'is_paid': order['isPaid'] ? 1 : 0,
      'is_printed': order['isPrinted'] ? 1 : 0,
      'is_synced': order['isSynced'] ? 1 : 0,
      'created_at': order['createdAt'] ?? DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);

    final items = order['items'] as List? ?? [];
    for (final item in items) {
      final itemId = item['id'] ?? '${id}_${DateTime.now().millisecondsSinceEpoch}';
      await db.insert('order_item', {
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
      for (final extra in extras) {
        await db.insert('order_item_extra', {
          'id': '${itemId}_${extra['extraId']}',
          'order_item_id': itemId,
          'extra_id': extra['extraId'],
          'extra_name': extra['extraName'],
          'quantity': extra['quantity'] ?? 1,
          'unit_price': (extra['unitPrice'] ?? 0).toDouble(),
          'total_price': (extra['totalPrice'] ?? 0).toDouble(),
        });
      }
    }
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
    String where = 'restaurant_id = ?';
    List<Object> args = [restaurantId];
    if (status != null && status != 'all') {
      where += ' AND status = ?';
      args.add(status);
    }
    if (type != null && type != 'all') {
      where += ' AND type = ?';
      args.add(type);
    }
    return await db.query('order',
        where: where, whereArgs: args, orderBy: 'created_at DESC');
  }

  static Future<List<Map<String, dynamic>>> getUnpaidOrders(String restaurantId) async {
    final db = await database;
    return await db.query('order',
        where: 'restaurant_id = ? AND is_paid = 0 AND status != ?',
        whereArgs: [restaurantId, 'CANCELLED'],
        orderBy: 'created_at ASC');
  }

  static Future<Map<String, dynamic>?> getOrderById(String orderId) async {
    final db = await database;
    final result = await db.query('order', where: 'id = ?', whereArgs: [orderId]);
    if (result.isEmpty) return null;
    final order = result.first;
    final items = await db.query('order_item',
        where: 'order_id = ?', whereArgs: [orderId]);
    order['items'] = [];
    for (final item in items) {
      final extras = await db.query('order_item_extra',
          where: 'order_item_id = ?', whereArgs: [item['id']]);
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

  static Future<void> updateOrderStatus(String orderId, String status) async {
    final db = await database;
    await db.update('order', {'status': status},
        where: 'id = ?', whereArgs: [orderId]);
  }

  static Future<void> updateOrderPayment(String orderId, bool isPaid) async {
    final db = await database;
    await db.update('order', {'is_paid': isPaid ? 1 : 0},
        where: 'id = ?', whereArgs: [orderId]);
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
}

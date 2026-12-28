import 'package:sqflite/sqflite.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart';
import 'dart:convert';
import 'dart:developer' as developer;

class OfflineStorageService {
  static Database? _database;
  static bool _isInitialized = false;

  static Future<void> init() async {
    if (_isInitialized) return;
    try {
      _database = await _initDatabase();
      _isInitialized = true;
      developer.log('OfflineStorageService initialized',
          name: 'OfflineStorage');
    } catch (e) {
      developer.log('Failed to init database: $e', name: 'OfflineStorage');
    }
  }

  static Future<Database> get database async {
    if (_database == null) {
      await init();
    }
    return _database!;
  }

  static Future<Database> _initDatabase() async {
    final documentsPath = await getApplicationDocumentsDirectory();
    final path = join(documentsPath.path, 'quickserve_offline.db');

    developer.log('Database path: $path', name: 'OfflineStorage');

    return await openDatabase(
      path,
      version: 2,
      onCreate: (db, version) async {
        developer.log('Creating new database tables...',
            name: 'OfflineStorage');

        await db.execute('''
          CREATE TABLE offline_users (
            id TEXT PRIMARY KEY,
            restaurant_id TEXT,
            user_id TEXT,
            name TEXT,
            username TEXT,
            pin TEXT,
            role TEXT,
            is_active INTEGER,
            last_sync_at TEXT
          )
        ''');

        await db.execute('''
          CREATE TABLE pending_orders (
            id TEXT PRIMARY KEY,
            order_data TEXT,
            created_at TEXT,
            synced INTEGER DEFAULT 0
          )
        ''');

        await db.execute('''
          CREATE TABLE restaurant_info (
            id TEXT PRIMARY KEY,
            slug TEXT,
            name TEXT,
            name_ar TEXT,
            is_active INTEGER,
            last_selected INTEGER DEFAULT 0
          )
        ''');

        await db.execute('''
          CREATE TABLE app_preferences (
            key TEXT PRIMARY KEY,
            value TEXT
          )
        ''');

        developer.log('Database tables created', name: 'OfflineStorage');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        developer.log('Upgrading database from $oldVersion to $newVersion',
            name: 'OfflineStorage');
        if (oldVersion < 2) {
          await db.execute(
              'ALTER TABLE restaurant_info ADD COLUMN last_selected INTEGER DEFAULT 0');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS app_preferences (
              key TEXT PRIMARY KEY,
              value TEXT
            )
          ''');
        }
      },
    );
  }

  static Future<void> saveSelectedRestaurant(
      Map<String, dynamic> restaurant) async {
    final db = await database;
    await db.insert(
      'restaurant_info',
      {
        'id': restaurant['id'],
        'slug': restaurant['slug'],
        'name': restaurant['name'],
        'name_ar': restaurant['nameAr'],
        'is_active': restaurant['isActive'] ? 1 : 0,
        'last_selected': 1,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    // Reset other restaurants as not selected
    await db.rawUpdate(
      'UPDATE restaurant_info SET last_selected = 0 WHERE id != ?',
      [restaurant['id']],
    );

    final prefsDb = await database;
    await prefsDb.insert(
      'app_preferences',
      {'key': 'last_restaurant_slug', 'value': restaurant['slug']},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    // Also save slug -> id mapping
    await prefsDb.insert(
      'app_preferences',
      {'key': 'restaurant_id_${restaurant['slug']}', 'value': restaurant['id']},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    developer.log('Saved selected restaurant: ${restaurant['name']}',
        name: 'OfflineStorage');
  }

  static Future<Map<String, dynamic>?> getSelectedRestaurant() async {
    final db = await database;
    final result = await db.query(
      'restaurant_info',
      where: 'last_selected = 1',
    );

    if (result.isEmpty) {
      final prefs = await db.query(
        'app_preferences',
        where: 'key = ?',
        whereArgs: ['last_restaurant_slug'],
      );
      if (prefs.isNotEmpty) {
        final slug = prefs.first['value'] as String;
        final restaurantResult = await db.query(
          'restaurant_info',
          where: 'slug = ?',
          whereArgs: [slug],
        );
        if (restaurantResult.isNotEmpty) return restaurantResult.first;
      }
      return null;
    }
    return result.first;
  }

  static Future<void> clearSelectedRestaurant() async {
    final db = await database;
    await db.update('restaurant_info', {'last_selected': 0});
    await db.delete('app_preferences',
        where: 'key = ?', whereArgs: ['last_restaurant_slug']);
  }

  static Future<String?> getRestaurantIdBySlug(String slug) async {
    final db = await database;
    final prefs = await db.query(
      'app_preferences',
      where: 'key = ?',
      whereArgs: ['restaurant_id_$slug'],
    );
    if (prefs.isNotEmpty) {
      return prefs.first['value'] as String?;
    }
    // Fallback: check restaurant_info table
    final result = await db.query(
      'restaurant_info',
      where: 'slug = ?',
      whereArgs: [slug],
    );
    if (result.isNotEmpty) {
      return result.first['id'] as String?;
    }
    return null;
  }

  // ========== OFFLINE USERS (for login) ==========
  static Future<void> saveOfflineUsers(
      List<Map<String, dynamic>> users, String restaurantId) async {
    final db = await database;
    await db.transaction((txn) async {
      for (final user in users) {
        await txn.insert(
          'offline_users',
          {
            'id': '${restaurantId}_${user['id']}',
            'restaurant_id': restaurantId,
            'user_id': user['id'],
            'name': user['name'],
            'username': user['username'],
            'pin': user['pin'],
            'role': user['role'],
            'is_active': user['isActive'] ? 1 : 0,
            'last_sync_at': DateTime.now().toIso8601String(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
    developer.log(
        'Saved ${users.length} offline users for restaurant $restaurantId',
        name: 'OfflineStorage');
  }

  static Future<Map<String, dynamic>?> getUserByPin(
      String pin, String restaurantId) async {
    final db = await database;
    final result = await db.query(
      'offline_users',
      where: 'pin = ? AND restaurant_id = ? AND is_active = 1',
      whereArgs: [pin, restaurantId],
    );

    if (result.isEmpty) return null;
    return result.first;
  }

  static Future<void> addSingleOfflineUser(
      Map<String, dynamic> user, String restaurantId) async {
    final db = await database;
    await db.insert(
      'offline_users',
      {
        'id': '${restaurantId}_${user['id']}',
        'restaurant_id': restaurantId,
        'user_id': user['id'],
        'name': user['name'],
        'username': user['username'],
        'pin': user['pin'],
        'role': user['role'],
        'is_active': user['isActive'] ? 1 : 0,
        'last_sync_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    developer.log('Added offline user: ${user['name']} (PIN: ${user['pin']})',
        name: 'OfflineStorage');
  }

  static Future<List<Map<String, dynamic>>> getAllOfflineUsers() async {
    final db = await database;
    return await db.query('offline_users', where: 'is_active = 1');
  }

  // ========== PENDING ORDERS (offline orders queue) ==========
  static Future<void> savePendingOrder(Map<String, dynamic> orderData) async {
    final db = await database;
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    await db.insert('pending_orders', {
      'id': id,
      'order_data': jsonEncode(orderData),
      'created_at': DateTime.now().toIso8601String(),
      'synced': 0,
    });
    developer.log('Saved pending order: $id', name: 'OfflineStorage');
  }

  static Future<List<Map<String, dynamic>>> getPendingOrders() async {
    final db = await database;
    return await db.query('pending_orders', where: 'synced = 0');
  }

  static Future<void> markOrderSynced(String id) async {
    final db = await database;
    await db.update(
      'pending_orders',
      {'synced': 1},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  static Future<void> deleteSyncedOrders() async {
    final db = await database;
    await db.delete('pending_orders', where: 'synced = 1');
  }

  static Future<void> saveRestaurantInfo(
      Map<String, dynamic> restaurant) async {
    final db = await database;
    await db.insert(
      'restaurant_info',
      {
        'id': restaurant['id'],
        'slug': restaurant['slug'],
        'name': restaurant['name'],
        'name_ar': restaurant['nameAr'],
        'is_active': restaurant['isActive'] ? 1 : 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<Map<String, dynamic>?> getRestaurantInfo(String slug) async {
    final db = await database;
    final result = await db.query(
      'restaurant_info',
      where: 'slug = ?',
      whereArgs: [slug],
    );
    if (result.isEmpty) return null;
    return result.first;
  }
}

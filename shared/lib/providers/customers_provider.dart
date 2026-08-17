import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/customer_model.dart';
import 'package:quickserve_shared/models/order_model.dart';
import 'package:quickserve_shared/services/api_service.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import '../utils/log.dart';

class CustomersProvider extends ChangeNotifier {
  final ApiService _apiService;
  ApiService get apiService => _apiService;
  DateTimeRange? _initialDateRange;
  String? _selectedUserId;
  List<Customer> _customers = [];
  Customer? _selectedCustomer;
  List<Order> _customerOrders = [];
  bool _isLoading = false;
  String? _error;

  CustomersProvider(this._apiService);

  DateTimeRange? get initialDateRange => _initialDateRange;
  set initialDateRange(DateTimeRange? value) {
    _initialDateRange = value;
    notifyListeners();
  }

  String? get selectedUserId => _selectedUserId;
  set selectedUserId(String? value) {
    _selectedUserId = value;
    notifyListeners();
  }

  List<Customer> get customers => _customers;

  Future<String?> _resolveRestaurantId() async {
    final slug = await OfflineDatabaseService.getPreference('last_restaurant_slug');
    if (slug != null) {
      final restaurant = await OfflineDatabaseService.getRestaurant(slug);
      if (restaurant != null) return restaurant['id'] as String?;
    }
    try {
      final db = await OfflineDatabaseService.database;
      final rows = await db.query('restaurant', limit: 1);
      if (rows.isNotEmpty) return rows.first['id'] as String?;
    } catch (e) {
      Log.w('Customers', '_resolveRestaurantId failed', e);
    }
    return null;
  }

  /// Converts a local `customer` table row (snake_case) into a [Customer].
  Future<Customer> _customerFromRow(Map<String, dynamic> row) async {
    final addrRows = await OfflineDatabaseService.getCustomerAddresses(row['id'] as String);
    return Customer.fromJson({
      'id': row['id'],
      'phone': row['phone'],
      'name': row['name'],
      'totalOrders': row['total_orders'],
      'totalSpent': row['total_spent'],
      'firstOrderAt': row['first_order_at'],
      'lastOrderAt': row['last_order_at'],
      'addresses': addrRows
          .map((a) => {
                'id': a['id'],
                'customerId': a['customer_id'],
                'label': a['label'],
                'address': a['address'],
                'areaId': a['area_id'],
                'building': a['building'],
                'floor': a['floor'],
                'apartment': a['apartment'],
                'landmark': a['landmark'],
                'isDefault': a['is_default'] == 1,
              })
          .toList(),
    });
  }

  Future<void> loadCustomers(String branchId) async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _customers = await _apiService.getBranchCustomers(branchId);
    } catch (e) {
      Log.e('Customers', 'CustomersProvider: loadCustomers server failed ($e) — using local cache');
      final rid = await _resolveRestaurantId();
      if (rid != null) {
        final rows = await OfflineDatabaseService.searchCustomers(rid);
        _customers = await Future.wait(rows.map(_customerFromRow));
      } else {
        _error = e.toString();
      }
    }
    _isLoading = false;
    notifyListeners();
  }

  void updateCustomerInList(Customer updated) {
    final idx = _customers.indexWhere((c) => c.id == updated.id);
    if (idx != -1) {
      _customers[idx] = updated;
    }
    notifyListeners();
  }
  Customer? get selectedCustomer => _selectedCustomer;
  List<Order> get customerOrders => _customerOrders;
  bool get isLoading => _isLoading;
  String? get error => _error;

  Future<List<Customer>> searchCustomers(String query) async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _customers = await _apiService.getCustomers(search: query);
      notifyListeners();
      return _customers;
    } catch (e) {
      Log.e('Customers', 'CustomersProvider: searchCustomers server failed ($e) — using local cache');
      final rid = await _resolveRestaurantId();
      if (rid != null) {
        final rows = await OfflineDatabaseService.searchCustomers(rid, query: query);
        _customers = await Future.wait(rows.map(_customerFromRow));
      } else {
        _error = e.toString();
        _customers = [];
      }
      notifyListeners();
      return _customers;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<Customer?> searchByPhone(String phone) async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _selectedCustomer = await _apiService.getCustomerByPhone(phone);
      if (_selectedCustomer != null) {
        _customerOrders = await _apiService.getCustomerOrders(_selectedCustomer!.id);
      }
      notifyListeners();
      return _selectedCustomer;
    } catch (e) {
      Log.e('Customers', 'CustomersProvider: searchByPhone server failed ($e) — using local cache');
      final row = await OfflineDatabaseService.getCustomerByPhone(phone);
      if (row != null) {
        _selectedCustomer = await _customerFromRow(row);
        _customerOrders = []; // order history unavailable offline
      } else {
        _selectedCustomer = null;
      }
      notifyListeners();
      return _selectedCustomer;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Finds an existing customer by phone, or creates one. Tries the server
  /// first; if that fails (offline, server down), the customer is created/
  /// updated in the local cache directly so cashiers can keep taking orders
  /// without a connection. It'll sync up next time the server sync runs.
  Future<Customer?> findOrCreate(String phone, {String? name}) async {
    try {
      _selectedCustomer = await _apiService.findOrCreateCustomer(phone, name: name);
      notifyListeners();
      return _selectedCustomer;
    } catch (e) {
      Log.e('Customers', 'CustomersProvider: findOrCreate server failed ($e) — saving locally');
      final rid = await _resolveRestaurantId() ?? '';
      final existing = await OfflineDatabaseService.getCustomer(rid, phone);
      final id = existing?['id'] as String? ?? 'local-${DateTime.now().microsecondsSinceEpoch}';
      await OfflineDatabaseService.saveCustomer({
        'id': id,
        'phone': phone,
        if (name != null && name.isNotEmpty && existing == null) 'name': name,
      }, rid);
      final row = await OfflineDatabaseService.getCustomerById(id);
      _selectedCustomer = row != null ? await _customerFromRow(row) : null;
      notifyListeners();
      return _selectedCustomer;
    }
  }

  Future<void> selectCustomer(String customerId) async {
    _isLoading = true;
    notifyListeners();
    try {
      _selectedCustomer = await _apiService.getCustomer(customerId);
      _customerOrders = await _apiService.getCustomerOrders(customerId);
    } catch (e) {
      Log.e('Customers', 'CustomersProvider: selectCustomer server failed ($e) — using local cache');
      final row = await OfflineDatabaseService.getCustomerById(customerId);
      if (row != null) {
        _selectedCustomer = await _customerFromRow(row);
        _customerOrders = [];
      } else {
        _error = e.toString();
      }
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<bool> updateCustomer(String id, Map<String, dynamic> data) async {
    try {
      await _apiService.updateCustomer(id, data);
      await selectCustomer(id);
      return true;
    } catch (e) {
      Log.e('Customers', 'CustomersProvider: updateCustomer server failed ($e) — saving locally');
      try {
        final db = await OfflineDatabaseService.database;
        final update = <String, dynamic>{'last_modified': DateTime.now().millisecondsSinceEpoch};
        if (data.containsKey('name')) update['name'] = data['name'];
        await db.update('customer', update, where: 'id = ?', whereArgs: [id]);
        final row = await OfflineDatabaseService.getCustomerById(id);
        if (row != null) {
          _selectedCustomer = await _customerFromRow(row);
          updateCustomerInList(_selectedCustomer!);
        }
        notifyListeners();
        return true;
      } catch (e2) {
        _error = e2.toString();
        notifyListeners();
        return false;
      }
    }
  }

  Future<Customer?> createCustomer(String phone, {String? name}) async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      final customer = await _apiService.createCustomer({
        'phone': phone,
        if (name != null && name.isNotEmpty) 'name': name,
      });
      _customers.insert(0, customer);
      notifyListeners();
      return customer;
    } catch (e) {
      Log.e('Customers', 'CustomersProvider: createCustomer server failed ($e) — saving locally');
      try {
        final rid = await _resolveRestaurantId() ?? '';
        final id = 'local-${DateTime.now().microsecondsSinceEpoch}';
        await OfflineDatabaseService.saveCustomer({
          'id': id,
          'phone': phone,
          'name': name,
        }, rid);
        final row = await OfflineDatabaseService.getCustomerById(id);
        final customer = row != null ? await _customerFromRow(row) : null;
        if (customer != null) _customers.insert(0, customer);
        notifyListeners();
        return customer;
      } catch (e2) {
        _error = e2.toString();
        notifyListeners();
        return null;
      }
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> deleteCustomer(String id) async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    bool success = false;
    try {
      success = await _apiService.deleteCustomer(id);
    } catch (e) {
      Log.e('Customers', 'CustomersProvider: deleteCustomer server failed ($e) — deleting locally only');
    }
    try {
      await OfflineDatabaseService.deleteCustomer(id);
      success = true;
    } catch (e) {
      Log.e('Customers', 'CustomersProvider: local delete failed: $e');
    }
    if (success) {
      _customers.removeWhere((c) => c.id == id);
      if (_selectedCustomer?.id == id) {
        _selectedCustomer = null;
        _customerOrders = [];
      }
    }
    _isLoading = false;
    notifyListeners();
    return success;
  }

  Future<Map<String, dynamic>> forceDelete(String branchId, String customerId) async {
    final result = await _apiService.forceDeleteBranchCustomer(branchId, customerId);
    _customers.removeWhere((c) => c.id == customerId);
    if (_selectedCustomer?.id == customerId) {
      _selectedCustomer = null;
      _customerOrders = [];
    }
    notifyListeners();
    return result;
  }

  void clearSelection() {
    _selectedCustomer = null;
    _customerOrders = [];
    notifyListeners();
  }
}

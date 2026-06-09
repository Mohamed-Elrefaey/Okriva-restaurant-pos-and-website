import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/customer_model.dart';
import 'package:quickserve_shared/models/order_model.dart';
import 'package:quickserve_shared/services/api_service.dart';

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

  Future<void> loadCustomers(String branchId) async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _customers = await _apiService.getBranchCustomers(branchId);
    } catch (e) {
      _error = e.toString();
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
      _error = e.toString();
      notifyListeners();
      return [];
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
      _error = e.toString();
      notifyListeners();
      return null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<Customer?> findOrCreate(String phone, {String? name}) async {
    try {
      _selectedCustomer = await _apiService.findOrCreateCustomer(phone, name: name);
      notifyListeners();
      return _selectedCustomer;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<void> selectCustomer(String customerId) async {
    _isLoading = true;
    notifyListeners();
    try {
      _selectedCustomer = await _apiService.getCustomer(customerId);
      _customerOrders = await _apiService.getCustomerOrders(customerId);
    } catch (e) {
      _error = e.toString();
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
      _error = e.toString();
      return false;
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
      _error = e.toString();
      notifyListeners();
      return null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> deleteCustomer(String id) async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      final success = await _apiService.deleteCustomer(id);
      if (success) {
        _customers.removeWhere((c) => c.id == id);
        if (_selectedCustomer?.id == id) {
          _selectedCustomer = null;
          _customerOrders = [];
        }
      }
      notifyListeners();
      return success;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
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

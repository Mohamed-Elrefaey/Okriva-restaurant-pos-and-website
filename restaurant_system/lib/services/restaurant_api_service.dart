import 'dart:convert';
import 'package:flutter/foundation.dart' hide Category;
import 'package:http/http.dart' as http;
import 'package:dio/dio.dart';
import 'package:quickserve_shared/services/api_service.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import 'local_auth_service.dart';

class RestaurantApiService implements ApiService {
  String? _token;
  String? _cachedRestaurantId;
  String? _activeBranchId; // set by BranchProvider for admin branch switching
  final Dio _dio;

  String? get token => _token;

  /// Called by BranchProvider when admin switches branches.
  void setActiveBranchId(String? branchId) {
    _activeBranchId = branchId;
  }

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    if (_token != null) 'Authorization': 'Bearer $_token',
    if (_activeBranchId != null) 'X-Branch-ID': _activeBranchId!,
  };

  RestaurantApiService()
    : _dio = Dio(
        BaseOptions(
          baseUrl: UrlHelper.getApiUrl(),
          connectTimeout: const Duration(seconds: 30),
          receiveTimeout: const Duration(seconds: 30),
        ),
      ) {
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (_token != null) {
            options.headers['Authorization'] = 'Bearer $_token';
          }
          if (_activeBranchId != null) {
            options.headers['X-Branch-ID'] = _activeBranchId!;
          }
          return handler.next(options);
        },
        onError: (error, handler) {
          if (error.response?.statusCode == 401) {
            debugPrint('⚠️ Auth error — token may be expired or missing');
          }
          return handler.next(error);
        },
      ),
    );
  }

  /// Log warning if no token is set for authenticated endpoints
  void _ensureToken(String endpoint) {
    if (_token == null) {
      debugPrint(
        '⚠️ No token available for: $endpoint — request may fail with 401',
      );
    }
  }

  @override
  void setToken(String token) {
    _token = token;
    debugPrint('✅ Token set in RestaurantApiService (length: ${token.length})');
  }

  @override
  void clearToken() {
    _token = null;
    debugPrint('🗑️ Token cleared from RestaurantApiService');
  }

  @override
  Future<AuthResponse?> login(
    String pin, {
    String? username,
    String? appType,
    String? restaurantSlug,
  }) async {
    final slug = restaurantSlug ?? UrlHelper.getRestaurantSlug();
    debugPrint(
      '🔐 Login request: pin=$pin, appType=$appType, restaurantSlug=$slug',
    );
    final body = jsonEncode({
      'pin': pin,
      if (username != null) 'username': username,
      'appType': appType ?? 'unified',
      'restaurantSlug': slug,
    });
    debugPrint('📦 Request body: $body');
    final response = await http.post(
      Uri.parse('${UrlHelper.getApiUrl()}/auth/login'),
      headers: {'Content-Type': 'application/json'},
      body: body,
    );
    debugPrint('📡 Response status: ${response.statusCode}');
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final authResponse = AuthResponse.fromJson(data);
      _token = authResponse.token;
      if (restaurantSlug != null) UrlHelper.setRestaurantSlug(slug);
      debugPrint(
        '✅ Login successful for: ${authResponse.user.name} (role: ${authResponse.user.role})',
      );

      // Save API key for offline-first device auth (never expires)
      if (authResponse.apiKey != null && authResponse.apiKey!.isNotEmpty) {
        final branchId = authResponse.user.branchId ??
            authResponse.user.restaurantId ??
            '';
        if (branchId.isNotEmpty) {
          LocalDatabase.saveBranchConfig(
            branchId: branchId,
            apiKey: authResponse.apiKey!,
          );
        }
      }

      return authResponse;
    }
    debugPrint('❌ Login failed: ${response.body}');
    return null;
  }

  @override
  Future<RestaurantInfo?> getRestaurantInfo() async {
    final slug = UrlHelper.getRestaurantSlug();
    final response = await http.get(
      Uri.parse(
        '${UrlHelper.getApiUrl()}/restaurant/info?restaurantSlug=$slug',
      ),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      return RestaurantInfo.fromJson(data['restaurant']);
    }
    return null;
  }

  @override
  Future<RestaurantInfo?> getRestaurantBySlug(String slug) async =>
      throw UnimplementedError();

  @override
  Future<WebOrder> createWebOrder(Map<String, dynamic> data) async =>
      throw UnimplementedError();

  @override
  void setRestaurantSlug(String slug) {}

  Future<WebOrdersStatus> getWebOrdersStatus() async {
    _ensureToken('getWebOrdersStatus');
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getApiUrl()}/restaurants/web-orders-status'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return WebOrdersStatus(
          acceptingWebOrders: data['acceptingWebOrders'] == true,
          isActive: data['isActive'] == true,
        );
      }
    } catch (e) {
      debugPrint('Get web orders status error: $e');
    }
    return WebOrdersStatus(acceptingWebOrders: true, isActive: true);
  }

  @override
  Future<bool> updateRestaurantSettings({
    required bool acceptingWebOrders,
  }) async {
    _ensureToken('updateRestaurantSettings');
    try {
      final response = await http.patch(
        Uri.parse('${UrlHelper.getApiUrl()}/restaurant/settings'),
        headers: _headers,
        body: jsonEncode({'acceptingWebOrders': acceptingWebOrders}),
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<RestaurantInfo> getRestaurantSettings() async {
    _ensureToken('getRestaurantSettings');
    final response = await http.get(
      Uri.parse('${UrlHelper.getApiUrl()}/restaurants/settings'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return RestaurantInfo.fromJson(jsonDecode(response.body));
    }
    throw Exception('Failed to load settings: ${response.statusCode}');
  }

  @override
  Future<bool> uploadLogo(String base64DataUri) async {
    _ensureToken('uploadLogo');
    try {
      final response = await http.post(
        Uri.parse('${UrlHelper.getApiUrl()}/restaurants/logo'),
        headers: _headers,
        body: jsonEncode({'logoData': base64DataUri}),
      );
      if (response.statusCode == 200) return true;
      debugPrint(
        '⚠️ uploadLogo: HTTP ${response.statusCode} — ${response.body}',
      );
      return false;
    } catch (e) {
      debugPrint('⚠️ uploadLogo error: $e');
      return false;
    }
  }

  @override
  Future<bool> uploadLogoUrl(String imageUrl) async {
    _ensureToken('uploadLogoUrl');
    try {
      final response = await http.post(
        Uri.parse('${UrlHelper.getApiUrl()}/restaurants/logo'),
        headers: _headers,
        body: jsonEncode({'logoUrl': imageUrl}),
      );
      if (response.statusCode == 200) return true;
      debugPrint(
        '⚠️ uploadLogoUrl: HTTP ${response.statusCode} — ${response.body}',
      );
      return false;
    } catch (e) {
      debugPrint('⚠️ uploadLogoUrl error: $e');
      return false;
    }
  }

  @override
  Future<bool> deleteLogo() async {
    _ensureToken('deleteLogo');
    try {
      final response = await http.delete(
        Uri.parse('${UrlHelper.getApiUrl()}/restaurants/logo'),
        headers: _headers,
      );
      if (response.statusCode == 200) return true;
      debugPrint(
        '⚠️ deleteLogo: HTTP ${response.statusCode} — ${response.body}',
      );
      return false;
    } catch (e) {
      debugPrint('⚠️ deleteLogo error: $e');
      return false;
    }
  }

  @override
  Future<bool> updateRestaurantNameAndPhones({
    String? nameAr,
    String? nameEn,
    String? phoneNumbers,
  }) async {
    _ensureToken('updateRestaurantNameAndPhones');
    try {
      final body = <String, dynamic>{};
      if (nameAr != null) body['nameAr'] = nameAr;
      if (nameEn != null) body['nameEn'] = nameEn;
      if (phoneNumbers != null) body['phoneNumbers'] = phoneNumbers;
      final response = await http.put(
        Uri.parse('${UrlHelper.getApiUrl()}/restaurants/settings'),
        headers: _headers,
        body: jsonEncode(body),
      );
      if (response.statusCode == 200) return true;
      debugPrint(
        '⚠️ updateRestaurantNameAndPhones: HTTP ${response.statusCode} — ${response.body}',
      );
      return false;
    } catch (e) {
      debugPrint('⚠️ updateRestaurantNameAndPhones error: $e');
      return false;
    }
  }

  @override
  Future<Map<String, dynamic>?> getTimeSettings() async {
    _ensureToken('getTimeSettings');
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getApiUrl()}/restaurants/time'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(response.body));
      }
      debugPrint('⚠️ getTimeSettings: HTTP ${response.statusCode}');
      return null;
    } catch (e) {
      debugPrint('⚠️ getTimeSettings error: $e');
      return null;
    }
  }

  @override
  Future<bool> updateTimeSettings(Map<String, dynamic> data) async {
    _ensureToken('updateTimeSettings');
    try {
      final response = await http.put(
        Uri.parse('${UrlHelper.getApiUrl()}/restaurants/time'),
        headers: _headers,
        body: jsonEncode(data),
      );
      if (response.statusCode == 200) return true;
      debugPrint(
        '⚠️ updateTimeSettings: HTTP ${response.statusCode} — ${response.body}',
      );
      return false;
    } catch (e) {
      debugPrint('⚠️ updateTimeSettings error: $e');
      return false;
    }
  }

  @override
  Future<UpdateWebOrdersResult> updateWebOrdersStatus(bool accepting) async {
    _ensureToken('updateWebOrdersStatus');
    try {
      final response = await http.patch(
        Uri.parse('${UrlHelper.getApiUrl()}/restaurants/settings/web-orders'),
        headers: _headers,
        body: jsonEncode({'acceptingWebOrders': accepting}),
      );
      if (response.statusCode == 200) {
        return UpdateWebOrdersResult.fromJson(jsonDecode(response.body));
      }
      return UpdateWebOrdersResult(success: false);
    } catch (e) {
      debugPrint('Update web orders status error: $e');
      return UpdateWebOrdersResult(success: false);
    }
  }

  Future<ToggleWebOrdersResult> toggleWebOrders(bool accepting) async {
    _ensureToken('toggleWebOrders');
    try {
      final response = await http.patch(
        Uri.parse('${UrlHelper.getApiUrl()}/restaurants/toggle-web-orders'),
        headers: _headers,
        body: jsonEncode({'acceptingWebOrders': accepting}),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return ToggleWebOrdersResult(
          success: true,
          acceptingWebOrders: data['acceptingWebOrders'] == true,
          message: data['message'] as String?,
        );
      }
      return ToggleWebOrdersResult(success: false);
    } catch (e) {
      debugPrint('Toggle web orders error: $e');
      return ToggleWebOrdersResult(success: false);
    }
  }

  @override
  Future<List<Map<String, dynamic>>> getActiveRestaurants() async {
    final response = await http.get(
      Uri.parse('${UrlHelper.getApiUrl()}/dev/restaurants/active'),
      headers: {'Content-Type': 'application/json'},
    );
    if (response.statusCode == 200) {
      return List<Map<String, dynamic>>.from(jsonDecode(response.body));
    }
    return [];
  }

  @override
  Future<List<Map<String, dynamic>>> getBranchesForRestaurant(
    String restaurantSlug,
  ) async {
    try {
      final response = await http.get(
        Uri.parse(
          '${UrlHelper.getApiUrl()}/dev/restaurants/$restaurantSlug/branches',
        ),
        headers: {'Content-Type': 'application/json'},
      );
      if (response.statusCode == 200) {
        return List<Map<String, dynamic>>.from(jsonDecode(response.body));
      }
    } catch (_) {}
    return [];
  }

  @override
  Future<RestaurantInfo?> getRestaurantStatus(String slug) async {
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getApiUrl()}/restaurants/by-slug/$slug'),
        headers: {'Content-Type': 'application/json'},
      );
      if (response.statusCode == 200) {
        return RestaurantInfo.fromJson(jsonDecode(response.body));
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<List<Category>> getCategories() async {
    _ensureToken('getCategories');
    final slug = UrlHelper.getRestaurantSlug();
    final uri = slug.isNotEmpty
        ? Uri.parse('${UrlHelper.getApiUrl()}/categories?restaurantSlug=$slug')
        : Uri.parse('${UrlHelper.getApiUrl()}/categories');
    debugPrint('📦 Fetching categories from: $uri');
    final response = await http.get(uri, headers: _headers);
    debugPrint('   Response status: ${response.statusCode}');
    if (response.statusCode == 200) {
      final list = (jsonDecode(response.body) as List)
          .map((c) => Category.fromJson(c))
          .toList();
      debugPrint('   Categories loaded: ${list.length}');
      return list;
    }
    debugPrint('   ⚠️ Failed to load categories, body: ${response.body}');
    return [];
  }

  @override
  Future<Category> getCategory(String id) async {
    _ensureToken('getCategory');
    final response = await http.get(
      Uri.parse('${UrlHelper.getApiUrl()}/categories/$id'),
      headers: _headers,
    );
    return Category.fromJson(jsonDecode(response.body));
  }

  @override
  Future<Category> createCategory(Map<String, dynamic> data) async {
    _ensureToken('createCategory');
    final response = await http.post(
      Uri.parse('${UrlHelper.getApiUrl()}/categories'),
      headers: _headers,
      body: jsonEncode(data),
    );
    return Category.fromJson(jsonDecode(response.body));
  }

  @override
  Future<Category> updateCategory(String id, Map<String, dynamic> data) async {
    _ensureToken('updateCategory');
    final response = await http.put(
      Uri.parse('${UrlHelper.getApiUrl()}/categories/$id'),
      headers: _headers,
      body: jsonEncode(data),
    );
    return Category.fromJson(jsonDecode(response.body));
  }

  @override
  Future<bool> deleteCategory(String id) async {
    _ensureToken('deleteCategory');
    final response = await http.delete(
      Uri.parse('${UrlHelper.getApiUrl()}/categories/$id'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  @override
  Future<List<Product>> getProducts() async {
    _ensureToken('getProducts');
    final slug = UrlHelper.getRestaurantSlug();
    final uri = slug.isNotEmpty
        ? Uri.parse('${UrlHelper.getApiUrl()}/products?restaurantSlug=$slug')
        : Uri.parse('${UrlHelper.getApiUrl()}/products');
    debugPrint('📦 Fetching products from: $uri');
    final response = await http.get(uri, headers: _headers);
    debugPrint('   Response status: ${response.statusCode}');
    if (response.statusCode == 200) {
      final list = (jsonDecode(response.body) as List)
          .map((p) => Product.fromJson(p))
          .toList();
      debugPrint('   Products loaded: ${list.length}');
      return list;
    }
    debugPrint('   ⚠️ Failed to load products, body: ${response.body}');
    return [];
  }

  @override
  Future<Product> getProduct(String id) async {
    _ensureToken('getProduct');
    final response = await http.get(
      Uri.parse('${UrlHelper.getApiUrl()}/products/$id'),
      headers: _headers,
    );
    return Product.fromJson(jsonDecode(response.body));
  }

  @override
  Future<bool> createProduct(Map<String, dynamic> data) async {
    _ensureToken('createProduct');
    final response = await http.post(
      Uri.parse('${UrlHelper.getApiUrl()}/products'),
      headers: _headers,
      body: jsonEncode(data),
    );
    return response.statusCode == 201 || response.statusCode == 200;
  }

  @override
  Future<bool> updateProduct(String id, Map<String, dynamic> data) async {
    _ensureToken('updateProduct');
    final response = await http.put(
      Uri.parse('${UrlHelper.getApiUrl()}/products/$id'),
      headers: _headers,
      body: jsonEncode(data),
    );
    return response.statusCode == 200;
  }

  @override
  Future<bool> deleteProduct(String id) async {
    _ensureToken('deleteProduct');
    final response = await http.delete(
      Uri.parse('${UrlHelper.getApiUrl()}/products/$id'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  @override
  Future<List<Area>> getAreas() async {
    _ensureToken('getAreas');
    final response = await http.get(
      Uri.parse('${UrlHelper.getApiUrl()}/areas'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return (jsonDecode(response.body) as List)
          .map((a) => Area.fromJson(a))
          .toList();
    }
    return [];
  }

  @override
  Future<Area> getArea(String id) async {
    _ensureToken('getArea');
    final response = await http.get(
      Uri.parse('${UrlHelper.getApiUrl()}/areas/$id'),
      headers: _headers,
    );
    return Area.fromJson(jsonDecode(response.body));
  }

  @override
  Future<Area> createArea(Map<String, dynamic> data) async {
    _ensureToken('createArea');
    final response = await http.post(
      Uri.parse('${UrlHelper.getApiUrl()}/areas'),
      headers: _headers,
      body: jsonEncode(data),
    );
    return Area.fromJson(jsonDecode(response.body));
  }

  @override
  Future<Area> updateArea(String id, Map<String, dynamic> data) async {
    _ensureToken('updateArea');
    final response = await http.put(
      Uri.parse('${UrlHelper.getApiUrl()}/areas/$id'),
      headers: _headers,
      body: jsonEncode(data),
    );
    return Area.fromJson(jsonDecode(response.body));
  }

  @override
  Future<bool> deleteArea(String id) async {
    _ensureToken('deleteArea');
    final response = await http.delete(
      Uri.parse('${UrlHelper.getApiUrl()}/areas/$id'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  @override
  Future<List<Customer>> getCustomers({String? search}) async {
    _ensureToken('getCustomers');
    final uri = Uri.parse(
      '${UrlHelper.getApiUrl()}/customers',
    ).replace(queryParameters: search != null ? {'search': search} : null);
    final response = await http.get(uri, headers: _headers);
    if (response.statusCode == 200) {
      return (jsonDecode(response.body) as List)
          .map((c) => Customer.fromJson(c))
          .toList();
    }
    return [];
  }

  @override
  Future<Customer?> getCustomerByPhone(String phone) async {
    _ensureToken('getCustomerByPhone');
    final response = await http.get(
      Uri.parse('${UrlHelper.getApiUrl()}/customers/phone/$phone'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return Customer.fromJson(jsonDecode(response.body));
    }
    return null;
  }

  @override
  Future<Customer> findOrCreateCustomer(String phone, {String? name}) async {
    _ensureToken('findOrCreateCustomer');
    final response = await http.post(
      Uri.parse('${UrlHelper.getApiUrl()}/customers/find-or-create'),
      headers: _headers,
      body: jsonEncode({'phone': phone, if (name != null) 'name': name}),
    );
    return Customer.fromJson(jsonDecode(response.body));
  }

  @override
  Future<Order?> createOrder(Map<String, dynamic> data) async {
    _ensureToken('createOrder');
    final response = await http.post(
      Uri.parse('${UrlHelper.getApiUrl()}/orders'),
      headers: _headers,
      body: jsonEncode(data),
    );
    if (response.statusCode == 201 || response.statusCode == 200) {
      return Order.fromJson(jsonDecode(response.body));
    }
    return null;
  }

  @override
  Future<Order?> updateOrderStatus(String orderId, String status) async {
    _ensureToken('updateOrderStatus');
    final response = await http.patch(
      Uri.parse('${UrlHelper.getApiUrl()}/orders/$orderId/status'),
      headers: _headers,
      body: jsonEncode({'status': status}),
    );
    if (response.statusCode == 200) {
      return Order.fromJson(jsonDecode(response.body));
    }
    return null;
  }

  @override
  Future<List<Order>> getOrders({
    String? status,
    String? type,
    String? date,
    String? source,
    int limit = 500,
  }) async {
    _ensureToken('getOrders');
    final queryParams = <String, String>{'limit': limit.toString()};
    if (status != null) queryParams['status'] = status;
    if (type != null) queryParams['type'] = type;
    if (date != null) queryParams['date'] = date;
    if (source != null) queryParams['source'] = source;
    final uri = Uri.parse(
      '${UrlHelper.getApiUrl()}/orders',
    ).replace(queryParameters: queryParams);
    try {
      final response = await http.get(uri, headers: _headers);
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is! List) {
          debugPrint(
            '⚠️ getOrders: expected List, got ${decoded.runtimeType}: ${response.body.substring(0, 200)}',
          );
          return [];
        }
        final orders = <Order>[];
        for (final o in decoded) {
          try {
            orders.add(Order.fromJson(o));
          } catch (e) {
            debugPrint('⚠️ getOrders: failed to parse order ${o['id']}: $e');
          }
        }
        debugPrint(
          '✅ getOrders: parsed ${orders.length}/${decoded.length} orders',
        );
        return orders;
      }
      debugPrint(
        '⚠️ getOrders: HTTP ${response.statusCode} — ${response.body}',
      );
      return [];
    } catch (e) {
      debugPrint('⚠️ getOrders: exception — $e');
      return [];
    }
  }

  @override
  Future<Order?> acceptOrder(String orderId) async {
    _ensureToken('acceptOrder');
    final response = await http.post(
      Uri.parse('${UrlHelper.getApiUrl()}/orders/$orderId/accept'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return Order.fromJson(jsonDecode(response.body));
    }
    if (response.statusCode == 401) {
      debugPrint('⚠️ acceptOrder: 401 — token may be expired');
    }
    return null;
  }

  @override
  Future<Order?> rejectOrder(String orderId, {String? reason}) async {
    _ensureToken('rejectOrder');
    final response = await http.post(
      Uri.parse('${UrlHelper.getApiUrl()}/orders/$orderId/reject'),
      headers: _headers,
      body: reason != null ? jsonEncode({'reason': reason}) : null,
    );
    if (response.statusCode == 200) {
      return Order.fromJson(jsonDecode(response.body));
    }
    if (response.statusCode == 401) {
      debugPrint('⚠️ rejectOrder: 401 — token may be expired');
    }
    return null;
  }

  @override
  Future<Order?> updateOrder(String orderId, Map<String, dynamic> data) async {
    _ensureToken('updateOrder');
    final response = await http.put(
      Uri.parse('${UrlHelper.getApiUrl()}/orders/$orderId'),
      headers: _headers,
      body: jsonEncode(data),
    );
    if (response.statusCode == 200) {
      return Order.fromJson(jsonDecode(response.body));
    }
    return null;
  }

  @override
  Future<bool> deleteOrder(String orderId) async {
    _ensureToken('deleteOrder');
    final response = await http.delete(
      Uri.parse('${UrlHelper.getApiUrl()}/orders/$orderId'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  @override
  Future<Order?> payOrder(String orderId, String paymentMethod) async {
    _ensureToken('payOrder');
    final response = await http.patch(
      Uri.parse('${UrlHelper.getApiUrl()}/orders/$orderId/pay'),
      headers: _headers,
      body: jsonEncode({'paymentMethod': paymentMethod}),
    );
    if (response.statusCode == 200) {
      return Order.fromJson(jsonDecode(response.body));
    }
    return null;
  }

  @override
  Future<Order?> markOrderPrinted(String orderId) async {
    _ensureToken('markOrderPrinted');
    // Try the lenient /print endpoint first (accepts any non-cancelled status)
    final response = await http.patch(
      Uri.parse('${UrlHelper.getApiUrl()}/orders/$orderId/print'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      // /print returns { success: true, order: {...} }
      if (data['order'] != null) {
        return Order.fromJson(data['order']);
      }
      // Fallback to direct Order object
      return Order.fromJson(data);
    }

    // Fallback to the stricter /printed endpoint
    final fallback = await http.patch(
      Uri.parse('${UrlHelper.getApiUrl()}/orders/$orderId/printed'),
      headers: _headers,
    );
    if (fallback.statusCode == 200) {
      return Order.fromJson(jsonDecode(fallback.body));
    }
    return null;
  }

  @override
  Future<CustomerAddress> createCustomerAddress(
    String customerId,
    Map<String, dynamic> data,
  ) async {
    _ensureToken('createCustomerAddress');
    final response = await http.post(
      Uri.parse('${UrlHelper.getApiUrl()}/customers/$customerId/addresses'),
      headers: _headers,
      body: jsonEncode(data),
    );
    return CustomerAddress.fromJson(jsonDecode(response.body));
  }

  @override
  Future<CustomerAddress> updateCustomerAddress(
    String addressId,
    Map<String, dynamic> data,
  ) async {
    _ensureToken('updateCustomerAddress');
    final response = await http.put(
      Uri.parse('${UrlHelper.getApiUrl()}/customers/addresses/$addressId'),
      headers: _headers,
      body: jsonEncode(data),
    );
    return CustomerAddress.fromJson(jsonDecode(response.body));
  }

  @override
  Future<bool> deleteCustomerAddress(String addressId) async {
    _ensureToken('deleteCustomerAddress');
    final response = await http.delete(
      Uri.parse('${UrlHelper.getApiUrl()}/customers/addresses/$addressId'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  @override
  Future<Customer?> getCustomer(String id) async {
    _ensureToken('getCustomer');
    final response = await http.get(
      Uri.parse('${UrlHelper.getApiUrl()}/customers/$id'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return Customer.fromJson(jsonDecode(response.body));
    }
    return null;
  }

  @override
  Future<List<Order>> getCustomerOrders(String customerId) async {
    _ensureToken('getCustomerOrders');
    final response = await http.get(
      Uri.parse('${UrlHelper.getApiUrl()}/customers/$customerId/orders'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return (jsonDecode(response.body) as List)
          .map((o) => Order.fromJson(o))
          .toList();
    }
    return [];
  }

  @override
  Future<Customer> updateCustomer(String id, Map<String, dynamic> data) async {
    _ensureToken('updateCustomer');
    final response = await http.put(
      Uri.parse('${UrlHelper.getApiUrl()}/customers/$id'),
      headers: _headers,
      body: jsonEncode(data),
    );
    return Customer.fromJson(jsonDecode(response.body));
  }

  @override
  Future<Customer> createCustomer(Map<String, dynamic> data) async {
    _ensureToken('createCustomer');
    final response = await http.post(
      Uri.parse('${UrlHelper.getApiUrl()}/customers'),
      headers: _headers,
      body: jsonEncode(data),
    );
    if (response.statusCode == 201) {
      return Customer.fromJson(jsonDecode(response.body));
    }
    throw Exception(jsonDecode(response.body)['error'] ?? 'فشل إنشاء العميل');
  }

  @override
  Future<bool> deleteCustomer(String id) async {
    _ensureToken('deleteCustomer');
    final response = await http.delete(
      Uri.parse('${UrlHelper.getApiUrl()}/customers/$id'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  @override
  Future<CashierSession?> openSession(double openingBalance) async {
    _ensureToken('openSession');
    final response = await http.post(
      Uri.parse('${UrlHelper.getApiUrl()}/sessions/open'),
      headers: _headers,
      body: jsonEncode({'openingBalance': openingBalance}),
    );
    if (response.statusCode == 200 || response.statusCode == 201) {
      return CashierSession.fromJson(jsonDecode(response.body));
    }
    return null;
  }

  @override
  Future<CashierSession?> closeSession(
    String sessionId,
    double closingBalance, {
    String? notes,
  }) async {
    _ensureToken('closeSession');
    final response = await http.post(
      Uri.parse('${UrlHelper.getApiUrl()}/sessions/close'),
      headers: _headers,
      body: jsonEncode({
        'sessionId': sessionId,
        'closingBalance': closingBalance,
        if (notes != null) 'notes': notes,
      }),
    );
    if (response.statusCode == 200) {
      return CashierSession.fromJson(jsonDecode(response.body));
    }
    return null;
  }

  @override
  Future<CashierSession?> getCurrentSession() async {
    _ensureToken('getCurrentSession');
    final response = await http.get(
      Uri.parse('${UrlHelper.getApiUrl()}/sessions/current'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return CashierSession.fromJson(jsonDecode(response.body));
    }
    return null;
  }

  @override
  Future<List<CashierSession>> getSessionHistory() async {
    _ensureToken('getSessionHistory');
    final response = await http.get(
      Uri.parse('${UrlHelper.getApiUrl()}/sessions/history'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return (jsonDecode(response.body) as List)
          .map((s) => CashierSession.fromJson(s))
          .toList();
    }
    return [];
  }

  @override
  Future<User?> createUser(Map<String, dynamic> data) async {
    _ensureToken('createUser');
    final response = await http.post(
      Uri.parse('${UrlHelper.getApiUrl()}/users'),
      headers: _headers,
      body: jsonEncode(data),
    );
    if (response.statusCode == 201 || response.statusCode == 200) {
      return User.fromJson(jsonDecode(response.body));
    }
    return null;
  }

  @override
  Future<User?> updateUser(String id, Map<String, dynamic> data) async {
    _ensureToken('updateUser');
    final response = await http.put(
      Uri.parse('${UrlHelper.getApiUrl()}/users/$id'),
      headers: _headers,
      body: jsonEncode(data),
    );
    if (response.statusCode == 200) {
      return User.fromJson(jsonDecode(response.body));
    }
    return null;
  }

  @override
  Future<bool> deleteUser(String id) async {
    _ensureToken('deleteUser');
    final response = await http.delete(
      Uri.parse('${UrlHelper.getApiUrl()}/users/$id'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  @override
  Future<List<Map<String, dynamic>>> getCashiersForOffline() async {
    _ensureToken('getCashiersForOffline');
    final response = await http.get(
      Uri.parse('${UrlHelper.getApiUrl()}/users/offline-sync'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      return List<Map<String, dynamic>>.from(data['cashiers'] ?? []);
    }
    return [];
  }

  @override
  Future<bool> resetUserPin(String userId, String newPin) async {
    _ensureToken('resetUserPin');
    try {
      final response = await http.post(
        Uri.parse('${UrlHelper.getApiUrl()}/users/$userId/reset-pin'),
        headers: _headers,
        body: jsonEncode({'newPin': newPin}),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('Reset PIN error: $e');
      return false;
    }
  }

  @override
  Future<List<User>> getUsers() async {
    _ensureToken('getUsers');
    final response = await http.get(
      Uri.parse('${UrlHelper.getApiUrl()}/users'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return (jsonDecode(response.body) as List)
          .map((u) => User.fromJson(u))
          .toList();
    }
    return [];
  }

  @override
  Future<List<GlobalExtra>> getGlobalExtras() async {
    _ensureToken('getGlobalExtras');
    final response = await http.get(
      Uri.parse('${UrlHelper.getApiUrl()}/global-extras'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return (jsonDecode(response.body) as List)
          .map((e) => GlobalExtra.fromJson(e))
          .toList();
    }
    return [];
  }

  @override
  Future<GlobalExtra> createGlobalExtra({
    required String name,
    required String nameAr,
    required double price,
    String? description,
  }) async {
    _ensureToken('createGlobalExtra');
    final response = await http.post(
      Uri.parse('${UrlHelper.getApiUrl()}/global-extras'),
      headers: _headers,
      body: jsonEncode({
        'name': name,
        'nameAr': nameAr,
        'price': price,
        if (description != null) 'description': description,
      }),
    );
    return GlobalExtra.fromJson(jsonDecode(response.body));
  }

  @override
  Future<GlobalExtra> updateGlobalExtra({
    required String id,
    String? name,
    String? nameAr,
    double? price,
    bool? isActive,
  }) async {
    _ensureToken('updateGlobalExtra');
    final body = <String, dynamic>{};
    if (name != null) body['name'] = name;
    if (nameAr != null) body['nameAr'] = nameAr;
    if (price != null) body['price'] = price;
    if (isActive != null) body['isActive'] = isActive;
    final response = await http.put(
      Uri.parse('${UrlHelper.getApiUrl()}/global-extras/$id'),
      headers: _headers,
      body: jsonEncode(body),
    );
    return GlobalExtra.fromJson(jsonDecode(response.body));
  }

  @override
  Future<void> deleteGlobalExtra(String id) async {
    _ensureToken('deleteGlobalExtra');
    await http.delete(
      Uri.parse('${UrlHelper.getApiUrl()}/global-extras/$id'),
      headers: _headers,
    );
  }

  Future<String?> _resolveRestaurantId() async {
    if (_cachedRestaurantId != null) return _cachedRestaurantId;

    final slug = UrlHelper.getRestaurantSlug();
    if (slug.isNotEmpty) {
      try {
        final resp = await http.get(
          Uri.parse('${UrlHelper.getApiUrl()}/restaurants/by-slug/$slug'),
          headers: {'Content-Type': 'application/json'},
        );
        if (resp.statusCode == 200) {
          _cachedRestaurantId = jsonDecode(resp.body)['id'] as String?;
          return _cachedRestaurantId;
        }
      } catch (_) {}
    }

    final deviceBranchId = await LocalAuthService.getDeviceBranchId();
    if (deviceBranchId.isNotEmpty) {
      _cachedRestaurantId = deviceBranchId;
      return _cachedRestaurantId;
    }

    return null;
  }

  Future<List<WebOrder>> getPendingWebOrders() async {
    _ensureToken('getPendingWebOrders');
    try {
      final restaurantId = await _resolveRestaurantId();
      if (restaurantId == null) return [];
      final response = await http.get(
        Uri.parse('${UrlHelper.getApiUrl()}/web-orders/pending/$restaurantId'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return (jsonDecode(response.body) as List)
            .map((o) => WebOrder.fromJson(o))
            .toList();
      }
      if (response.statusCode == 401) {
        debugPrint('⚠️ getPendingWebOrders: 401 — token may be expired');
      }
    } catch (_) {}
    return [];
  }

  Future<WebOrder?> acceptWebOrder(String id) async {
    _ensureToken('acceptWebOrder');
    try {
      final response = await http.patch(
        Uri.parse('${UrlHelper.getApiUrl()}/web-orders/$id/accept'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return WebOrder.fromJson(jsonDecode(response.body));
      }
      debugPrint(
        '⚠️ acceptWebOrder: ${response.statusCode} — ${response.body}',
      );
      if (response.statusCode == 400) {
        throw Exception('already_processed');
      }
    } catch (e) {
      if (e is Exception && e.toString().contains('already_processed')) rethrow;
      debugPrint('❌ acceptWebOrder error: $e');
    }
    return null;
  }

  Future<WebOrder?> rejectWebOrder(String id, {String? reason}) async {
    _ensureToken('rejectWebOrder');
    try {
      final response = await http.patch(
        Uri.parse('${UrlHelper.getApiUrl()}/web-orders/$id/reject'),
        headers: _headers,
        body: jsonEncode({'reason': reason ?? 'بدون سبب'}),
      );
      if (response.statusCode == 200) {
        return WebOrder.fromJson(jsonDecode(response.body));
      }
      debugPrint(
        '⚠️ rejectWebOrder: ${response.statusCode} — ${response.body}',
      );
      if (response.statusCode == 400) {
        throw Exception('already_processed');
      }
    } catch (e) {
      if (e is Exception && e.toString().contains('already_processed')) rethrow;
      debugPrint('❌ rejectWebOrder error: $e');
    }
    return null;
  }

  Future<WebOrder?> completeWebOrder(String id) async {
    _ensureToken('completeWebOrder');
    try {
      final response = await http.patch(
        Uri.parse('${UrlHelper.getApiUrl()}/web-orders/$id/complete'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return WebOrder.fromJson(jsonDecode(response.body));
      }
    } catch (_) {}
    return null;
  }

  Future<bool> deleteWebOrder(String id) async {
    _ensureToken('deleteWebOrder');
    try {
      final response = await http.delete(
        Uri.parse('${UrlHelper.getApiUrl()}/web-orders/$id'),
        headers: _headers,
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<Driver>> getDrivers({bool? isActive}) async {
    _ensureToken('getDrivers');
    try {
      final uri = Uri.parse('${UrlHelper.getApiUrl()}/drivers').replace(
        queryParameters: isActive != null
            ? {'isActive': isActive.toString()}
            : null,
      );
      final response = await http.get(uri, headers: _headers);
      if (response.statusCode == 200) {
        return (jsonDecode(response.body) as List)
            .map((d) => Driver.fromJson(d))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  @override
  Future<Driver> createDriver(String name, String phone) async {
    _ensureToken('createDriver');
    final response = await http.post(
      Uri.parse('${UrlHelper.getApiUrl()}/drivers'),
      headers: _headers,
      body: jsonEncode({'name': name, 'phone': phone}),
    );
    return Driver.fromJson(jsonDecode(response.body));
  }

  @override
  Future<Driver> updateDriver(
    String id, {
    String? name,
    String? phone,
    bool? isActive,
  }) async {
    _ensureToken('updateDriver');
    final body = <String, dynamic>{};
    if (name != null) body['name'] = name;
    if (phone != null) body['phone'] = phone;
    if (isActive != null) body['isActive'] = isActive;
    final response = await http.put(
      Uri.parse('${UrlHelper.getApiUrl()}/drivers/$id'),
      headers: _headers,
      body: jsonEncode(body),
    );
    return Driver.fromJson(jsonDecode(response.body));
  }

  @override
  Future<bool> deleteDriver(String id) async {
    _ensureToken('deleteDriver');
    final response = await http.delete(
      Uri.parse('${UrlHelper.getApiUrl()}/drivers/$id'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  @override
  Future<List<DriverDelivery>> getDriverDeliveries(
    String driverId, {
    String? from,
    String? to,
  }) async {
    _ensureToken('getDriverDeliveries');
    try {
      final queryParams = <String, String>{};
      if (from != null) queryParams['from'] = from;
      if (to != null) queryParams['to'] = to;
      final uri = Uri.parse(
        '${UrlHelper.getApiUrl()}/drivers/$driverId/deliveries',
      ).replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
      final response = await http.get(uri, headers: _headers);
      if (response.statusCode == 200) {
        return (jsonDecode(response.body) as List)
            .map((d) => DriverDelivery.fromJson(d))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  // ── Offers ─────────────────────────────────────────────────────────────────

  @override
  Future<List<Offer>> getOffers() async {
    _ensureToken('getOffers');
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getApiUrl()}/offers'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return (data['offers'] as List)
            .map((o) => Offer.fromJson(o))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  @override
  Future<Offer?> createOffer(Map<String, dynamic> offerData) async {
    _ensureToken('createOffer');
    try {
      final response = await http.post(
        Uri.parse('${UrlHelper.getApiUrl()}/offers'),
        headers: _headers,
        body: jsonEncode(offerData),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return Offer.fromJson(data['offer']);
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<Offer?> updateOffer(String id, Map<String, dynamic> offerData) async {
    _ensureToken('updateOffer');
    try {
      final response = await http.put(
        Uri.parse('${UrlHelper.getApiUrl()}/offers/$id'),
        headers: _headers,
        body: jsonEncode(offerData),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return Offer.fromJson(data['offer']);
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<bool> deleteOffer(String id) async {
    _ensureToken('deleteOffer');
    try {
      final response = await http.delete(
        Uri.parse('${UrlHelper.getApiUrl()}/offers/$id'),
        headers: _headers,
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<Offer?> toggleOffer(String id) async {
    _ensureToken('toggleOffer');
    try {
      final response = await http.patch(
        Uri.parse('${UrlHelper.getApiUrl()}/offers/$id/toggle'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return Offer.fromJson(data['offer']);
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<List<Offer>> getCustomerOffers(String restaurantSlug) async {
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getApiUrl()}/customer/offers?restaurantSlug=$restaurantSlug'),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return (data['offers'] as List)
            .map((o) => Offer.fromJson(o))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  @override
  Future<Map<String, List<Order>>> getUnpaidOrders({String? type}) async {
    _ensureToken('getUnpaidOrders');
    List<Order> _parseList(List raw, String label) {
      final result = <Order>[];
      for (final o in raw) {
        try {
          result.add(Order.fromJson(o));
        } catch (e) {
          debugPrint(
            '⚠️ getUnpaidOrders[$label]: failed to parse order ${o['id']}: $e',
          );
        }
      }
      return result;
    }

    try {
      final uri = Uri.parse(
        '${UrlHelper.getApiUrl()}/orders/unpaid',
      ).replace(queryParameters: type != null ? {'type': type} : null);
      final response = await http.get(uri, headers: _headers);
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final result = {
          'dineIn': _parseList(data['dineIn'] as List, 'dineIn'),
          'delivery': _parseList(data['delivery'] as List, 'delivery'),
          'pickup': _parseList(data['pickup'] as List, 'pickup'),
        };
        debugPrint(
          '✅ getUnpaidOrders: dineIn=${result['dineIn']!.length} delivery=${result['delivery']!.length} pickup=${result['pickup']!.length}',
        );
        return result;
      }
      debugPrint(
        '⚠️ getUnpaidOrders: HTTP ${response.statusCode} — ${response.body}',
      );
    } catch (e) {
      debugPrint('⚠️ getUnpaidOrders: exception — $e');
    }
    return {'dineIn': [], 'delivery': [], 'pickup': []};
  }

  @override
  Future<Order?> assignDriver(String orderId, String driverId) async {
    _ensureToken('assignDriver');
    try {
      final response = await http.post(
        Uri.parse('${UrlHelper.getApiUrl()}/orders/$orderId/assign-driver'),
        headers: _headers,
        body: jsonEncode({'driverId': driverId}),
      );
      if (response.statusCode == 200) {
        return Order.fromJson(jsonDecode(response.body));
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<Order?> collectCash(String orderId) async {
    _ensureToken('collectCash');
    try {
      final response = await http.post(
        Uri.parse('${UrlHelper.getApiUrl()}/orders/$orderId/collect-cash'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return Order.fromJson(jsonDecode(response.body));
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<CustomerWithAddress?> getCustomerWithAddress(String phone) async {
    _ensureToken('getCustomerWithAddress');
    try {
      debugPrint('🔍 API: Fetching customer with phone=$phone');
      final response = await http.get(
        Uri.parse('${UrlHelper.getApiUrl()}/customers/by-phone/$phone'),
        headers: _headers,
      );
      debugPrint('📡 API: Status=${response.statusCode}');
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final addresses = data['allAddresses'] as List?;
        debugPrint('📦 API: addresses=${addresses?.length ?? 0}');
        if (addresses != null && addresses.isNotEmpty) {
          debugPrint('📦 API: first address="${addresses[0]['address']}"');
        }
        return CustomerWithAddress.fromJson(data);
      }
      if (response.statusCode == 404) {
        debugPrint('❌ API: Customer not found');
      }
      return null;
    } catch (e) {
      debugPrint('❌ API: getCustomerWithAddress error: $e');
      return null;
    }
  }

  @override
  Future<bool> markCashCollected(String orderId) async {
    _ensureToken('markCashCollected');
    try {
      final response = await http.post(
        Uri.parse('${UrlHelper.getApiUrl()}/orders/$orderId/cash-collected'),
        headers: _headers,
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('Mark cash collected error: $e');
      return false;
    }
  }

  @override
  Future<Order?> markOrderPaid(String orderId, {String? paymentMethod}) async {
    _ensureToken('markOrderPaid');
    try {
      final response = await http.post(
        Uri.parse('${UrlHelper.getApiUrl()}/orders/$orderId/mark-paid'),
        headers: _headers,
        body: jsonEncode({'paymentMethod': paymentMethod ?? 'cash'}),
      );
      if (response.statusCode == 200) {
        return Order.fromJson(jsonDecode(response.body));
      }
    } catch (_) {}
    return null;
  }

  Future<List<OrderActionLog>> getOrderActionLogs(String orderId) async {
    _ensureToken('getOrderActionLogs');
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getApiUrl()}/orders/$orderId/action-logs'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return (jsonDecode(response.body) as List)
            .map((e) => OrderActionLog.fromJson(e))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  @override
  Future<SyncResult> syncOfflineOrders(
    List<Map<String, dynamic>> orders,
  ) async {
    _ensureToken('syncOfflineOrders');
    final response = await http.post(
      Uri.parse('${UrlHelper.getApiUrl()}/offline/sync'),
      headers: _headers,
      body: jsonEncode({'orders': orders}),
    );
    if (response.statusCode == 200) {
      return SyncResult.fromJson(jsonDecode(response.body));
    }
    return SyncResult(syncedCount: 0, failedCount: orders.length);
  }

  @override
  Future<Map<String, dynamic>> getDailyReport({String? date}) async {
    _ensureToken('getDailyReport');
    final uri = Uri.parse(
      '${UrlHelper.getApiUrl()}/reports/daily',
    ).replace(queryParameters: date != null ? {'date': date} : null);
    final response = await http.get(uri, headers: _headers);
    return jsonDecode(response.body);
  }

  @override
  Future<Map<String, dynamic>> getMonthlyReport({int? year, int? month}) async {
    _ensureToken('getMonthlyReport');
    final queryParams = <String, String>{};
    if (year != null) queryParams['year'] = year.toString();
    if (month != null) queryParams['month'] = month.toString();
    final uri = Uri.parse(
      '${UrlHelper.getApiUrl()}/reports/monthly',
    ).replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
    final response = await http.get(uri, headers: _headers);
    return jsonDecode(response.body);
  }

  @override
  Future<List<Map<String, dynamic>>> getProductReport({
    String? startDate,
    String? endDate,
  }) async {
    _ensureToken('getProductReport');
    final queryParams = <String, String>{};
    if (startDate != null) queryParams['startDate'] = startDate;
    if (endDate != null) queryParams['endDate'] = endDate;
    final uri = Uri.parse(
      '${UrlHelper.getApiUrl()}/reports/products',
    ).replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
    final response = await http.get(uri, headers: _headers);
    return List<Map<String, dynamic>>.from(jsonDecode(response.body));
  }

  @override
  Future<List<Map<String, dynamic>>> getEmployeeReport({
    String? startDate,
    String? endDate,
  }) async {
    _ensureToken('getEmployeeReport');
    final queryParams = <String, String>{};
    if (startDate != null) queryParams['startDate'] = startDate;
    if (endDate != null) queryParams['endDate'] = endDate;
    final uri = Uri.parse(
      '${UrlHelper.getApiUrl()}/reports/employees',
    ).replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
    final response = await http.get(uri, headers: _headers);
    return List<Map<String, dynamic>>.from(jsonDecode(response.body));
  }

  @override
  Future<Map<String, dynamic>> getDashboardReport({
    String? startDate,
    String? endDate,
  }) async {
    _ensureToken('getDashboardReport');
    final queryParams = <String, String>{};
    if (startDate != null) queryParams['startDate'] = startDate;
    if (endDate != null) queryParams['endDate'] = endDate;
    final uri = Uri.parse(
      '${UrlHelper.getApiUrl()}/reports/dashboard',
    ).replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
    final response = await http.get(uri, headers: _headers);
    return jsonDecode(response.body);
  }

  @override
  Future<Map<String, dynamic>> getCustomersReport({
    String? startDate,
    String? endDate,
    int? limit,
  }) async {
    _ensureToken('getCustomersReport');
    final queryParams = <String, String>{};
    if (startDate != null) queryParams['startDate'] = startDate;
    if (endDate != null) queryParams['endDate'] = endDate;
    if (limit != null) queryParams['limit'] = limit.toString();
    final uri = Uri.parse(
      '${UrlHelper.getApiUrl()}/reports/customers',
    ).replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
    final response = await http.get(uri, headers: _headers);
    return jsonDecode(response.body);
  }

  @override
  Future<Map<String, dynamic>> getAreasReport({
    String? startDate,
    String? endDate,
  }) async {
    _ensureToken('getAreasReport');
    final queryParams = <String, String>{};
    if (startDate != null) queryParams['startDate'] = startDate;
    if (endDate != null) queryParams['endDate'] = endDate;
    final uri = Uri.parse(
      '${UrlHelper.getApiUrl()}/reports/areas',
    ).replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
    final response = await http.get(uri, headers: _headers);
    return jsonDecode(response.body);
  }

  @override
  Future<Map<String, dynamic>> getExportReport(
    String type, {
    String? startDate,
    String? endDate,
    String? format,
  }) async {
    _ensureToken('getExportReport');
    final queryParams = <String, String>{'format': format ?? 'csv'};
    if (startDate != null) queryParams['startDate'] = startDate;
    if (endDate != null) queryParams['endDate'] = endDate;
    final uri = Uri.parse(
      '${UrlHelper.getApiUrl()}/reports/export/$type',
    ).replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
    final response = await http.get(uri, headers: _headers);
    return jsonDecode(response.body);
  }

  // ── Branch-scoped areas ────────────────────────────────────────────────────

  @override
  Future<List<Area>> getBranchAreas(String branchId) async {
    final r = await _dio.get('/branches/$branchId/areas');
    return (r.data as List).map((a) => Area.fromJson(a)).toList();
  }

  @override
  Future<Area> createBranchArea(
    String branchId,
    Map<String, dynamic> data,
  ) async {
    final r = await _dio.post('/branches/$branchId/areas', data: data);
    return Area.fromJson(r.data);
  }

  @override
  Future<Area> updateBranchArea(
    String branchId,
    String areaId,
    Map<String, dynamic> data,
  ) async {
    final r = await _dio.put('/branches/$branchId/areas/$areaId', data: data);
    return Area.fromJson(r.data);
  }

  @override
  Future<Map<String, dynamic>> deleteBranchArea(
    String branchId,
    String areaId,
  ) async {
    final r = await _dio.delete('/branches/$branchId/areas/$areaId');
    return r.data as Map<String, dynamic>;
  }

  @override
  Future<Area> reactivateBranchArea(String branchId, String areaId) async {
    final r = await _dio.post('/branches/$branchId/areas/$areaId/reactivate');
    return Area.fromJson(r.data as Map<String, dynamic>);
  }

  // ── Branch-scoped drivers ──────────────────────────────────────────────────

  @override
  Future<List<Driver>> getBranchDrivers(
    String branchId, {
    bool? isActive,
  }) async {
    final params = isActive != null ? {'isActive': isActive.toString()} : null;
    final r = await _dio.get(
      '/branches/$branchId/drivers',
      queryParameters: params,
    );
    return (r.data as List).map((d) => Driver.fromJson(d)).toList();
  }

  @override
  Future<Driver> createBranchDriver(
    String branchId,
    String name,
    String phone,
  ) async {
    final r = await _dio.post(
      '/branches/$branchId/drivers',
      data: {'name': name, 'phone': phone},
    );
    return Driver.fromJson(r.data);
  }

  @override
  Future<Driver> updateBranchDriver(
    String branchId,
    String driverId, {
    String? name,
    String? phone,
    bool? isActive,
  }) async {
    final body = <String, dynamic>{
      if (name != null) 'name': name,
      if (phone != null) 'phone': phone,
      if (isActive != null) 'isActive': isActive,
    };
    final r = await _dio.put(
      '/branches/$branchId/drivers/$driverId',
      data: body,
    );
    return Driver.fromJson(r.data);
  }

  @override
  Future<Map<String, dynamic>> deleteBranchDriver(
    String branchId,
    String driverId,
  ) async {
    final r = await _dio.delete('/branches/$branchId/drivers/$driverId');
    return r.data as Map<String, dynamic>;
  }

  @override
  Future<Driver> reactivateBranchDriver(
    String branchId,
    String driverId,
  ) async {
    final r = await _dio.post(
      '/branches/$branchId/drivers/$driverId/reactivate',
    );
    return Driver.fromJson(r.data as Map<String, dynamic>);
  }

  // ── Branch-scoped categories ───────────────────────────────────────────────

  @override
  Future<List<Category>> getBranchCategories(String branchId) async {
    final r = await _dio.get('/branches/$branchId/categories');
    return (r.data as List).map((c) => Category.fromJson(c)).toList();
  }

  @override
  Future<Category> createBranchCategory(
    String branchId,
    Map<String, dynamic> data,
  ) async {
    final r = await _dio.post('/branches/$branchId/categories', data: data);
    return Category.fromJson(r.data);
  }

  @override
  Future<Category> updateBranchCategory(
    String branchId,
    String categoryId,
    Map<String, dynamic> data,
  ) async {
    final r = await _dio.put(
      '/branches/$branchId/categories/$categoryId',
      data: data,
    );
    return Category.fromJson(r.data);
  }

  @override
  Future<Map<String, dynamic>> deleteBranchCategory(
    String branchId,
    String categoryId,
  ) async {
    final r = await _dio.delete('/branches/$branchId/categories/$categoryId');
    return r.data as Map<String, dynamic>;
  }

  @override
  Future<Category> reactivateBranchCategory(
    String branchId,
    String categoryId,
  ) async {
    final r = await _dio.post(
      '/branches/$branchId/categories/$categoryId/reactivate',
    );
    return Category.fromJson(r.data as Map<String, dynamic>);
  }

  // ── Branch-scoped products ─────────────────────────────────────────────────

  @override
  Future<List<Product>> getBranchProducts(String branchId) async {
    final r = await _dio.get('/branches/$branchId/products');
    return (r.data as List).map((p) => Product.fromJson(p)).toList();
  }

  @override
  Future<bool> createBranchProduct(
    String branchId,
    Map<String, dynamic> data,
  ) async {
    final r = await _dio.post('/branches/$branchId/products', data: data);
    return r.statusCode == 201 || r.statusCode == 200;
  }

  @override
  Future<bool> updateBranchProduct(
    String branchId,
    String productId,
    Map<String, dynamic> data,
  ) async {
    final r = await _dio.put(
      '/branches/$branchId/products/$productId',
      data: data,
    );
    return r.statusCode == 200;
  }

  @override
  Future<Map<String, dynamic>> deleteBranchProduct(
    String branchId,
    String productId,
  ) async {
    final r = await _dio.delete('/branches/$branchId/products/$productId');
    return r.data as Map<String, dynamic>;
  }

  @override
  Future<Product> reactivateBranchProduct(
    String branchId,
    String productId,
  ) async {
    final r = await _dio.post(
      '/branches/$branchId/products/$productId/reactivate',
    );
    return Product.fromJson(r.data as Map<String, dynamic>);
  }

  // ── Branch-scoped customers ────────────────────────────────────────────────

  @override
  Future<List<Customer>> getBranchCustomers(
    String branchId, {
    String? search,
  }) async {
    final params = search != null && search.isNotEmpty
        ? {'search': search}
        : null;
    final r = await _dio.get(
      '/branches/$branchId/customers',
      queryParameters: params,
    );
    return (r.data as List).map((c) => Customer.fromJson(c)).toList();
  }

  @override
  Future<Customer> createBranchCustomer(
    String branchId,
    Map<String, dynamic> data,
  ) async {
    final r = await _dio.post('/branches/$branchId/customers', data: data);
    if (r.statusCode == 201) return Customer.fromJson(r.data);
    throw Exception(r.data['error'] ?? 'فشل إنشاء العميل');
  }

  @override
  Future<Customer> updateBranchCustomer(
    String branchId,
    String customerId,
    Map<String, dynamic> data,
  ) async {
    final r = await _dio.put(
      '/branches/$branchId/customers/$customerId',
      data: data,
    );
    return Customer.fromJson(r.data);
  }

  @override
  Future<Map<String, dynamic>> deleteBranchCustomer(
    String branchId,
    String customerId,
  ) async {
    final r = await _dio.delete('/branches/$branchId/customers/$customerId');
    return r.data as Map<String, dynamic>;
  }

  @override
  Future<Customer> reactivateBranchCustomer(
    String branchId,
    String customerId,
  ) async {
    final r = await _dio.post(
      '/branches/$branchId/customers/$customerId/reactivate',
    );
    return Customer.fromJson(r.data as Map<String, dynamic>);
  }

  // ── Branch-scoped extras ───────────────────────────────────────────────────

  @override
  Future<List<GlobalExtra>> getBranchExtras(String branchId) async {
    final r = await _dio.get('/branches/$branchId/extras');
    return (r.data as List).map((e) => GlobalExtra.fromJson(e)).toList();
  }

  @override
  Future<GlobalExtra> createBranchExtra(
    String branchId,
    Map<String, dynamic> data,
  ) async {
    final r = await _dio.post('/branches/$branchId/extras', data: data);
    return GlobalExtra.fromJson(r.data);
  }

  @override
  Future<GlobalExtra> updateBranchExtra(
    String branchId,
    String extraId,
    Map<String, dynamic> data,
  ) async {
    final r = await _dio.put('/branches/$branchId/extras/$extraId', data: data);
    return GlobalExtra.fromJson(r.data);
  }

  @override
  Future<Map<String, dynamic>> deleteBranchExtra(
    String branchId,
    String extraId,
  ) async {
    final r = await _dio.delete('/branches/$branchId/extras/$extraId');
    return r.data as Map<String, dynamic>;
  }

  @override
  Future<GlobalExtra> reactivateBranchExtra(
    String branchId,
    String extraId,
  ) async {
    final r = await _dio.post('/branches/$branchId/extras/$extraId/reactivate');
    return GlobalExtra.fromJson(r.data as Map<String, dynamic>);
  }

  // ── Force delete (permanent removal, preserves denormalized order data) ──────

  @override
  Future<Map<String, dynamic>> forceDeleteBranchProduct(
    String branchId,
    String productId,
  ) async {
    final r = await _dio.delete(
      '/branches/$branchId/products/$productId/force',
    );
    return r.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> forceDeleteBranchCategory(
    String branchId,
    String categoryId,
  ) async {
    final r = await _dio.delete(
      '/branches/$branchId/categories/$categoryId/force',
    );
    return r.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> forceDeleteBranchExtra(
    String branchId,
    String extraId,
  ) async {
    final r = await _dio.delete('/branches/$branchId/extras/$extraId/force');
    return r.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> forceDeleteBranchCustomer(
    String branchId,
    String customerId,
  ) async {
    final r = await _dio.delete(
      '/branches/$branchId/customers/$customerId/force',
    );
    return r.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> forceDeleteBranchDriver(
    String branchId,
    String driverId,
  ) async {
    final r = await _dio.delete('/branches/$branchId/drivers/$driverId/force');
    return r.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> forceDeleteBranchArea(
    String branchId,
    String areaId,
  ) async {
    final r = await _dio.delete('/branches/$branchId/areas/$areaId/force');
    return r.data as Map<String, dynamic>;
  }

  // ── Per-branch web orders control ─────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> getBranches() async {
    _ensureToken('getBranches');
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getApiUrl()}/branches'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return List<Map<String, dynamic>>.from(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Get branches error: $e');
    }
    return [];
  }

  Future<ToggleWebOrdersResult> toggleBranchWebOrders(
    String branchId,
    bool accepting,
  ) async {
    _ensureToken('toggleBranchWebOrders');
    try {
      final response = await http.patch(
        Uri.parse(
          '${UrlHelper.getApiUrl()}/branches/$branchId/toggle-web-orders',
        ),
        headers: _headers,
        body: jsonEncode({'acceptingWebOrders': accepting}),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return ToggleWebOrdersResult(
          success: true,
          acceptingWebOrders: data['branch']['acceptingWebOrders'] == true,
          message: data['message'] ?? '',
        );
      }
    } catch (e) {
      debugPrint('Toggle branch web orders error: $e');
    }
    return ToggleWebOrdersResult(success: false);
  }

  // ── Printer CRUD ─────────────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> getPrinters() async {
    _ensureToken('getPrinters');
    try {
      final response = await http
          .get(
            Uri.parse('${UrlHelper.getApiUrl()}/printers'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        return List<Map<String, dynamic>>.from(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Get printers error: $e');
    }
    return [];
  }

  Future<Map<String, dynamic>?> addPrinter(Map<String, dynamic> data) async {
    _ensureToken('addPrinter');
    try {
      final response = await http.post(
        Uri.parse('${UrlHelper.getApiUrl()}/printers'),
        headers: _headers,
        body: jsonEncode(data),
      );
      if (response.statusCode == 201 || response.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Add printer error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> updatePrinter(
    String id,
    Map<String, dynamic> data,
  ) async {
    _ensureToken('updatePrinter');
    try {
      final response = await http.put(
        Uri.parse('${UrlHelper.getApiUrl()}/printers/$id'),
        headers: _headers,
        body: jsonEncode(data),
      );
      if (response.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(response.body));
      }
    } catch (e) {
      debugPrint('Update printer error: $e');
    }
    return null;
  }

  Future<bool> deletePrinter(String id) async {
    _ensureToken('deletePrinter');
    try {
      final response = await http
          .delete(
            Uri.parse('${UrlHelper.getApiUrl()}/printers/$id'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 5));
      return response.statusCode == 200 || response.statusCode == 204;
    } catch (e) {
      debugPrint('Delete printer error: $e');
    }
    return false;
  }

  // ─── Sync API ───────────────────────────────────────────────

  /// دفع التغييرات المحلية للسيرفر — POST /api/sync/push
  Future<List<Map<String, dynamic>>> syncPush(
    String table,
    List<Map<String, dynamic>> records,
  ) async {
    _ensureToken('syncPush');
    try {
      final response = await _dio
          .post('/sync/push', data: {'table': table, 'records': records})
          .timeout(const Duration(seconds: 30));
      if (response.statusCode == 200) {
        final data = response.data as Map<String, dynamic>? ?? {};
        final results = data['results'];
        if (results is List) {
          return results.whereType<Map<String, dynamic>>().toList();
        }
      }
    } catch (e) {
      debugPrint('syncPush error ($table): $e');
      rethrow;
    }
    return [];
  }

  /// سحب التغييرات من السيرفر منذ آخر مزامنة — GET /api/sync/pull
  Future<List<Map<String, dynamic>>> syncPull(
    String table,
    String since,
  ) async {
    _ensureToken('syncPull');
    try {
      final response = await _dio
          .get('/sync/pull', queryParameters: {'table': table, 'after': since})
          .timeout(const Duration(seconds: 30));
      if (response.statusCode == 200) {
        final data = response.data as Map<String, dynamic>? ?? {};
        final records = data['records'];
        if (records is List) {
          return records.whereType<Map<String, dynamic>>().toList();
        }
      }
    } catch (e) {
      debugPrint('syncPull error ($table): $e');
    }
    return [];
  }

  // ── Hybrid-auth device endpoints ────────────────────────────────────────

  /// Validates whether [userId] is still active on the server.
  /// Returns `{active, pinHash?, name?, role?}` or null on timeout/error.
  /// Uses the stored device JWT token (refreshed on each login).
  Future<Map<String, dynamic>?> validateUser(String userId) async {
    if (_token == null) return null;
    try {
      final response = await http
          .get(
            Uri.parse('${UrlHelper.getApiUrl()}/auth/validate-user/$userId'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 3));
      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
      return null; // 401/403 → expired token → treat as offline
    } catch (_) {
      return null; // timeout / network error → treat as offline
    }
  }

  /// Fetches the active user list for the current branch from the server.
  /// Returns empty list on timeout/error.
  Future<List<Map<String, dynamic>>> getBranchUsers() async {
    if (_token == null) return [];
    try {
      final response = await http
          .get(
            Uri.parse('${UrlHelper.getApiUrl()}/auth/branch-users'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        return List<Map<String, dynamic>>.from(
          (jsonDecode(response.body) as List).map(
            (e) => Map<String, dynamic>.from(e as Map),
          ),
        );
      }
    } catch (_) {}
    return [];
  }

  /// Called during bootstrap — logs in with just a PIN, server uses main branch.
  /// Returns raw response map including user.pin (bcrypt hash) on success, null on fail.
  Future<Map<String, dynamic>?> loginWithPinOnly(String pin) async {
    try {
      final response = await http
          .post(
            Uri.parse('${UrlHelper.getApiUrl()}/auth/login'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'pin': pin, 'appType': 'unified'}),
          )
          .timeout(const Duration(seconds: 6));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        _token = data['token'] as String?;
        return data;
      }
    } catch (_) {}
    return null;
  }

  /// Fetches branch users WITH their pin hashes (admin-only endpoint).
  /// Used to populate local DB so PIN-based login works offline.
  Future<List<Map<String, dynamic>>> getBranchUsersWithPins(
    String branchId,
  ) async {
    if (_token == null) return [];
    try {
      final response = await http
          .get(
            Uri.parse('${UrlHelper.getApiUrl()}/branches/$branchId/users'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        return List<Map<String, dynamic>>.from(
          (jsonDecode(response.body) as List).map(
            (e) => Map<String, dynamic>.from(e as Map),
          ),
        );
      }
    } catch (_) {}
    return [];
  }

  // ── Buffer sync endpoints (branch → server → admin) ─────────────────────

  /// Branch pushes operational data to the server buffer.
  /// Returns true on success. [apiKey] optional — used instead of the JWT
  /// when the device authenticates as a branch.
  Future<bool> pushSyncBuffer(
    Map<String, dynamic> payload, {
    String dataType = 'mixed',
    String? apiKey,
  }) async {
    try {
      final headers = <String, String>{
        'Content-Type': 'application/json',
        if (apiKey != null && apiKey.isNotEmpty)
          'X-Api-Key': apiKey
        else if (_token != null)
          'Authorization': 'Bearer $_token',
        if (_activeBranchId != null) 'X-Branch-ID': _activeBranchId!,
      };
      final response = await http
          .post(
            Uri.parse('${UrlHelper.getApiUrl()}/sync/buffer'),
            headers: headers,
            body: jsonEncode({'dataType': dataType, 'payload': payload}),
          )
          .timeout(const Duration(seconds: 10));
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('pushSyncBuffer error: $e');
      return false;
    }
  }

  /// Admin pulls all pending buffered items.
  /// Returns `{items: [...], count: N}` or null on error.
  Future<Map<String, dynamic>?> pullSyncBuffer() async {
    if (_token == null) return null;
    try {
      final response = await http
          .get(
            Uri.parse('${UrlHelper.getApiUrl()}/sync/buffer'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('pullSyncBuffer error: $e');
    }
    return null;
  }

  /// Admin confirms receipt → server deletes the buffer items.
  Future<bool> clearSyncBuffer(List<String> ids) async {
    if (_token == null || ids.isEmpty) return false;
    try {
      final response = await http
          .delete(
            Uri.parse('${UrlHelper.getApiUrl()}/sync/buffer'),
            headers: _headers,
            body: jsonEncode({'ids': ids}),
          )
          .timeout(const Duration(seconds: 10));
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('clearSyncBuffer error: $e');
      return false;
    }
  }

  /// Admin: per-branch sync/connection status.
  /// Returns a map of branchId → isOnline (POS connected). Empty on error.
  Future<Map<String, bool>> getBranchSyncStatus() async {
    if (_token == null) return {};
    try {
      final response = await http
          .get(
            Uri.parse('${UrlHelper.getApiUrl()}/sync/buffer/status'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final list = (data['status'] as List?) ?? const [];
        final result = <String, bool>{};
        for (final raw in list) {
          final item = Map<String, dynamic>.from(raw as Map);
          final id = item['branchId'] as String? ?? '';
          if (id.isEmpty) continue;
          result[id] = (item['isBranchOnline'] as bool?) ?? false;
        }
        return result;
      }
    } catch (_) {
      // Silently ignore — expected when server is unreachable or URL isn't configured.
    }
    return {};
  }
}

class WebOrdersStatus {
  final bool acceptingWebOrders;
  final bool isActive;

  WebOrdersStatus({required this.acceptingWebOrders, required this.isActive});
}

class ToggleWebOrdersResult {
  final bool success;
  final bool acceptingWebOrders;
  final String? message;

  ToggleWebOrdersResult({
    required this.success,
    this.acceptingWebOrders = false,
    this.message,
  });
}

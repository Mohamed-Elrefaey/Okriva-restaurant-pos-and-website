import 'dart:convert';
import 'package:flutter/foundation.dart' hide Category;
import 'package:image/image.dart' as image;
import 'package:http/http.dart' as http;
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quickserve_shared/services/api_service.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import 'local_database.dart';
import 'package:quickserve_shared/utils/log.dart';

class RestaurantApiService implements ApiService {
  String? _token;
  String? _apiKey;
  final Dio _dio;

  Dio get dio => _dio;

  @override
  String? get token => _token;

  /// Single-branch: branch ID sent as header for all API calls.
  String? _activeBranchId;

  void setActiveBranchId(String? branchId) {
    _activeBranchId = branchId;
  }

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    'X-Api-Key': ?_apiKey,
    'X-Branch-ID': ?_activeBranchId,
    if (_token != null) 'Authorization': 'Bearer $_token',
  };

  /// Authentication headers for multipart uploads. Deliberately excludes
  /// Content-Type because MultipartRequest supplies its own boundary.
  Map<String, String> get uploadHeaders => {
    'X-Api-Key': ?_apiKey,
    'X-Branch-ID': ?_activeBranchId,
    if (_token != null) 'Authorization': 'Bearer $_token',
  };

  Future<String> uploadCatalogImage(Uint8List bytes, String fileName) async {
    _ensureToken('uploadCatalogImage');
    // Restaurant photos from modern phones are often several megabytes while
    // cards on the customer site are only 84 px. Resize and JPEG-compress once
    // before upload so every later customer download is small and fast.
    final prepared = await compute(_prepareCatalogImageForUpload, {
      'bytes': bytes,
      'fileName': fileName,
    });
    final uploadBytes = prepared['bytes'] as Uint8List;
    final uploadFileName = prepared['fileName'] as String;
    final response = await http
        .post(
          Uri.parse('${UrlHelper.getBaseUrl()}/api/products/upload-image'),
          headers: _headers,
          body: jsonEncode({
            'image': base64Encode(uploadBytes),
            'fileName': uploadFileName,
          }),
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200 && response.statusCode != 201) {
      throw http.ClientException(
        'Image upload failed with status ${response.statusCode}',
      );
    }
    final url =
        (jsonDecode(response.body) as Map<String, dynamic>)['url'] as String?;
    if (url == null || url.isEmpty)
      throw StateError('Image upload returned no URL');
    return url;
  }

  RestaurantApiService()
    : _dio = Dio(
        BaseOptions(
          baseUrl: UrlHelper.getPosApiUrl(),
          connectTimeout: const Duration(seconds: 30),
          receiveTimeout: const Duration(seconds: 30),
        ),
      ) {
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (_apiKey != null) {
            options.headers['X-Api-Key'] = _apiKey!;
          }
          if (_activeBranchId != null) {
            options.headers['X-Branch-ID'] = _activeBranchId!;
          }
          if (_token != null) {
            options.headers['Authorization'] = 'Bearer $_token';
          }
          return handler.next(options);
        },
      ),
    );
  }

  /// Requests that change or expose restaurant operations require a session.
  void _ensureToken(String endpoint) {
    if (_token == null || _token!.isEmpty) {
      throw StateError('Authentication is required for $endpoint');
    }
  }

  @override
  void setToken(String token) {
    _token = token;
    Log.d(
      'RestaurantApi',
      '✅ Token set in RestaurantApiService (length: ${token.length})',
    );
    _loadApiKey();
  }

  Future<void> _loadApiKey() async {
    try {
      final fromDb = await OfflineDatabaseService.getPreference('api_key');
      if (fromDb != null && fromDb.isNotEmpty) {
        _apiKey = fromDb;
        return;
      }
    } catch (e) {
      Log.w('RestaurantApi', '_loadApiKey failed', e);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = prefs.getString('api_key');
      if (key != null && key.isNotEmpty) _apiKey = key;
    } catch (e) {
      Log.w('RestaurantApi', '_loadApiKey failed', e);
    }
  }

  @override
  void clearToken() {
    _token = null;
    _apiKey = null;
    Log.d('RestaurantApi', '🗑️ Token cleared from RestaurantApiService');
  }

  @override
  Future<AuthResponse?> login(
    String pin, {
    String? username,
    String? appType,
  }) async {
    final body = jsonEncode({
      'pin': pin,
      'username': ?username,
      'appType': appType ?? 'unified',
    });
    final response = await http.post(
      Uri.parse('${UrlHelper.getPosApiUrl()}/auth/login'),
      headers: {'Content-Type': 'application/json'},
      body: body,
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final authResponse = AuthResponse.fromJson(data);
      _token = authResponse.token;
      Log.d(
        'RestaurantApi',
        '✅ Login successful for: ${authResponse.user.name} (role: ${authResponse.user.role})',
      );

      // Save API key for offline-first device auth (never expires)
      if (authResponse.apiKey != null && authResponse.apiKey!.isNotEmpty) {
        _apiKey = authResponse.apiKey;
        final branchId =
            authResponse.user.branchId ?? authResponse.user.restaurantId;
        if (branchId.isNotEmpty) {
          LocalDatabase.saveBranchConfig(
            branchId: branchId,
            apiKey: authResponse.apiKey!,
          );
        }
      }

      return authResponse;
    }
    Log.e('RestaurantApi', '❌ Login failed: ${response.body}');
    return null;
  }

  @override
  Future<List<Offer>> getCustomerOffers() async {
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getPosApiUrl()}/menu/promotions'),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return (data['offers'] as List).map((o) => Offer.fromJson(o)).toList();
      }
    } catch (e) {
      Log.w('RestaurantApi', 'login failed', e);
    }
    return [];
  }

  @override
  Future<RestaurantInfo?> getRestaurantInfo() async {
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getPosApiUrl()}/auth/info'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return RestaurantInfo.fromJson(data['restaurant']);
      }
    } catch (e) {
      Log.w('RestaurantApi', 'getRestaurantInfo failed', e);
    }
    return null;
  }

  @override
  Future<WebOrder> createWebOrder(Map<String, dynamic> data) async =>
      throw UnimplementedError();

  Future<WebOrdersStatus?> getWebOrdersStatus() async {
    _ensureToken('getWebOrdersStatus');
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getPosApiUrl()}/branches/status'),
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
      Log.e('RestaurantApi', 'Get web orders status error: $e');
    }
    return null;
  }

  @override
  Future<bool> updateRestaurantSettings({
    required bool acceptingWebOrders,
  }) async {
    _ensureToken('updateRestaurantSettings');
    try {
      final response = await http.patch(
        Uri.parse('${UrlHelper.getPosApiUrl()}/restaurant/settings'),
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
      Uri.parse('${UrlHelper.getPosApiUrl()}/restaurants/settings'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return RestaurantInfo.fromJson(jsonDecode(response.body));
    }
    throw Exception('Failed to load settings: ${response.statusCode}');
  }

  @override
  Future<bool> uploadLogo(String base64DataUri) async {
    try {
      final body = <String, dynamic>{'logoData': base64DataUri};
      if (_activeBranchId != null) body['branchId'] = _activeBranchId;
      final response = await http.post(
        Uri.parse('${UrlHelper.getPosApiUrl()}/restaurants/logo'),
        // Must send the auth headers: every /api/pos route is behind the
        // posOrApiKey middleware, so a bare Content-Type request is rejected
        // and the logo silently never uploads.
        headers: _headers,
        body: jsonEncode(body),
      );
      if (response.statusCode == 200) return true;
      Log.w(
        'RestaurantApi',
        '⚠️ uploadLogo: HTTP ${response.statusCode} — ${response.body}',
      );
      return false;
    } catch (e) {
      Log.e('RestaurantApi', '⚠️ uploadLogo error: $e');
      return false;
    }
  }

  @override
  Future<bool> uploadLogoUrl(String imageUrl) async {
    try {
      final body = <String, dynamic>{'logoUrl': imageUrl};
      if (_activeBranchId != null) body['branchId'] = _activeBranchId;
      final response = await http.post(
        Uri.parse('${UrlHelper.getPosApiUrl()}/restaurants/logo'),
        // Auth headers required — see uploadLogo above.
        headers: _headers,
        body: jsonEncode(body),
      );
      if (response.statusCode == 200) return true;
      Log.w(
        'RestaurantApi',
        '⚠️ uploadLogoUrl: HTTP ${response.statusCode} — ${response.body}',
      );
      return false;
    } catch (e) {
      Log.e('RestaurantApi', '⚠️ uploadLogoUrl error: $e');
      return false;
    }
  }

  @override
  Future<bool> deleteLogo() async {
    try {
      var uri = Uri.parse('${UrlHelper.getPosApiUrl()}/restaurants/logo');
      if (_activeBranchId != null) {
        uri = uri.replace(queryParameters: {'branchId': _activeBranchId});
      }
      final response = await http.delete(
        uri,
        headers: {'Content-Type': 'application/json'},
      );
      if (response.statusCode == 200) return true;
      Log.w(
        'RestaurantApi',
        '⚠️ deleteLogo: HTTP ${response.statusCode} — ${response.body}',
      );
      return false;
    } catch (e) {
      Log.e('RestaurantApi', '⚠️ deleteLogo error: $e');
      return false;
    }
  }

  @override
  Future<bool> updateRestaurantNameAndPhones({
    String? nameAr,
    String? nameEn,
    String? phoneNumbers,
    String? slug,
    bool? announcementEnabled,
    String? announcementText,
    String? announcementDirection,
  }) async {
    _ensureToken('updateRestaurantNameAndPhones');
    try {
      final body = <String, dynamic>{};
      if (nameAr != null) body['nameAr'] = nameAr;
      if (nameEn != null) body['name'] = nameEn;
      if (slug != null) body['slug'] = slug;
      if (phoneNumbers != null) {
        // Decode JSON-stringified array so the backend doesn't double-encode it.
        try {
          body['phones'] = jsonDecode(phoneNumbers);
        } catch (_) {
          body['phones'] = phoneNumbers;
        }
      }
      if (announcementEnabled != null)
        body['announcementEnabled'] = announcementEnabled;
      if (announcementText != null) body['announcementText'] = announcementText;
      if (announcementDirection != null) {
        body['announcementDirection'] = announcementDirection;
      }
      final response = await http.put(
        Uri.parse('${UrlHelper.getAdminApiUrl()}/settings'),
        headers: _headers,
        body: jsonEncode(body),
      );
      if (response.statusCode == 200) {
        Log.d(
          'RestaurantApi',
          '✅ updateRestaurantNameAndPhones: nameAr="$nameAr" slug="$slug"',
        );
        return true;
      }
      Log.w(
        'RestaurantApi',
        '⚠️ updateRestaurantNameAndPhones: HTTP ${response.statusCode} — ${response.body}',
      );
      return false;
    } catch (e) {
      Log.e('RestaurantApi', '⚠️ updateRestaurantNameAndPhones error: $e');
      return false;
    }
  }

  @override
  Future<Map<String, dynamic>?> getTimeSettings() async {
    _ensureToken('getTimeSettings');
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getPosApiUrl()}/restaurants/time'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(response.body));
      }
      Log.w('RestaurantApi', '⚠️ getTimeSettings: HTTP ${response.statusCode}');
      return null;
    } catch (e) {
      Log.e('RestaurantApi', '⚠️ getTimeSettings error: $e');
      return null;
    }
  }

  @override
  Future<bool> updateTimeSettings(Map<String, dynamic> data) async {
    _ensureToken('updateTimeSettings');
    try {
      final response = await http.put(
        Uri.parse('${UrlHelper.getPosApiUrl()}/restaurants/time'),
        headers: _headers,
        body: jsonEncode(data),
      );
      if (response.statusCode == 200) return true;
      Log.w(
        'RestaurantApi',
        '⚠️ updateTimeSettings: HTTP ${response.statusCode} — ${response.body}',
      );
      return false;
    } catch (e) {
      Log.e('RestaurantApi', '⚠️ updateTimeSettings error: $e');
      return false;
    }
  }

  @override
  Future<UpdateWebOrdersResult> updateWebOrdersStatus(bool accepting) async {
    _ensureToken('updateWebOrdersStatus');
    try {
      final response = await http.post(
        Uri.parse('${UrlHelper.getAdminApiUrl()}/toggle-web-orders'),
        headers: _headers,
        body: jsonEncode({'acceptingWebOrders': accepting}),
      );
      if (response.statusCode == 200) {
        return UpdateWebOrdersResult.fromJson(jsonDecode(response.body));
      }
      return UpdateWebOrdersResult(success: false);
    } catch (e) {
      Log.e('RestaurantApi', 'Update web orders status error: $e');
      return UpdateWebOrdersResult(success: false);
    }
  }

  Future<ToggleWebOrdersResult> toggleWebOrders(bool accepting) async {
    _ensureToken('toggleWebOrders');
    try {
      final response = await http.post(
        Uri.parse('${UrlHelper.getPosApiUrl()}/branches/status'),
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
      Log.e('RestaurantApi', 'Toggle web orders error: $e');
      return ToggleWebOrdersResult(success: false);
    }
  }

  @override
  Future<List<Map<String, dynamic>>> getBranches() async {
    _ensureToken('getBranches');
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getPosApiUrl()}/branches'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return List<Map<String, dynamic>>.from(jsonDecode(response.body));
      }
    } catch (e) {
      Log.e('RestaurantApi', 'Get branches error: $e');
    }
    return [];
  }

  /// Fetches all branches (including inactive) from the admin API
  /// for use in branch selection dropdowns in admin screens.
  Future<List<Map<String, dynamic>>> getAdminBranches() async {
    _ensureToken('getAdminBranches');
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getAdminApiUrl()}/branches'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return List<Map<String, dynamic>>.from(jsonDecode(response.body));
      }
    } catch (e) {
      Log.e('RestaurantApi', 'Get admin branches error: $e');
    }
    return [];
  }

  @override
  Future<List<Category>> getCategories() async {
    // Cashiers may read the catalog, but must not need an admin endpoint.
    final url = Uri.parse('${UrlHelper.getApiUrl()}/categories');
    final response = await http
        .get(url, headers: _headers)
        .timeout(const Duration(seconds: 8));
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body) as List;
      return decoded.map((c) => Category.fromJson(c)).toList();
    }
    throw http.ClientException(
      'Categories request failed with status ${response.statusCode}',
      url,
    );
  }

  @override
  Future<Category> getCategory(String id) async {
    final response = await http.get(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/categories/$id'),
      headers: _headers,
    );
    return Category.fromJson(jsonDecode(response.body));
  }

  @override
  Future<Category> createCategory(Map<String, dynamic> data) async {
    _ensureToken('createCategory');
    final url = Uri.parse('${UrlHelper.getAdminApiUrl()}/categories');
    Log.d('RestaurantApi', '🔍 POST category URL: $url data: $data');
    final response = await http.post(
      url,
      headers: _headers,
      body: jsonEncode(data),
    );
    Log.d(
      'RestaurantApi',
      '📦 POST category response: ${response.statusCode} ${response.body}',
    );
    return Category.fromJson(jsonDecode(response.body));
  }

  @override
  Future<Category> updateCategory(String id, Map<String, dynamic> data) async {
    _ensureToken('updateCategory');
    final response = await http.put(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/categories/$id'),
      headers: _headers,
      body: jsonEncode(data),
    );
    return Category.fromJson(jsonDecode(response.body));
  }

  @override
  Future<bool> deleteCategory(String id) async {
    _ensureToken('deleteCategory');
    final response = await http.delete(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/categories/$id'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  @override
  Future<bool> reorderCategories(List<String> orderedIds) async {
    _ensureToken('reorderCategories');
    final response = await http.put(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/categories/reorder'),
      headers: _headers,
      body: jsonEncode({'orderedIds': orderedIds}),
    );
    return response.statusCode == 200;
  }

  @override
  Future<List<Product>> getProducts() async {
    // Cashiers may read the catalog, but must not need an admin endpoint.
    final url = Uri.parse('${UrlHelper.getApiUrl()}/products');
    final response = await http
        .get(url, headers: _headers)
        .timeout(const Duration(seconds: 8));
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body) as List;
      return decoded.map((p) => Product.fromJson(p)).toList();
    }
    throw http.ClientException(
      'Products request failed with status ${response.statusCode}',
      url,
    );
  }

  @override
  Future<Product> getProduct(String id) async {
    final response = await http.get(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/products/$id'),
      headers: _headers,
    );
    return Product.fromJson(jsonDecode(response.body));
  }

  @override
  Future<bool> createProduct(Map<String, dynamic> data) async {
    _ensureToken('createProduct');
    final response = await http.post(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/products'),
      headers: _headers,
      body: jsonEncode(data),
    );
    return response.statusCode == 201 || response.statusCode == 200;
  }

  @override
  Future<bool> updateProduct(String id, Map<String, dynamic> data) async {
    _ensureToken('updateProduct');
    final response = await http.put(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/products/$id'),
      headers: _headers,
      body: jsonEncode(data),
    );
    return response.statusCode == 200;
  }

  /// Full catalog for the admin-only local → server upload. Unlike the normal
  /// POS read endpoint, this includes inactive and web-hidden products so the
  /// upload remains an exact local-source update and never recreates them as
  /// duplicates on every run.
  Future<List<Product>> getAllProductsForServerUpload() async {
    _ensureToken('getAllProductsForServerUpload');
    final url = Uri.parse('${UrlHelper.getAdminApiUrl()}/products');
    final response = await http
        .get(url, headers: _headers)
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw http.ClientException(
        'Admin products request failed with status ${response.statusCode}',
        url,
      );
    }
    final decoded = jsonDecode(response.body) as List;
    return decoded.map((product) => Product.fromJson(product)).toList();
  }

  @override
  Future<bool> deleteProduct(String id) async {
    _ensureToken('deleteProduct');
    final response = await http.delete(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/products/$id'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  @override
  @override
  Future<List<Area>> getAreas() async {
    _ensureToken('getAreas');
    try {
      final response = await http
          .get(
            Uri.parse('${UrlHelper.getAdminApiUrl()}/areas'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        return (jsonDecode(response.body) as List)
            .map((a) => Area.fromJson(a))
            .toList();
      }
      Log.d('RestaurantApi', 'getAreas: HTTP ${response.statusCode}');
    } catch (e) {
      if (e.runtimeType.toString() == 'TimeoutException') {
        Log.d('RestaurantApi', 'getAreas: timeout');
      } else {
        Log.e('RestaurantApi', 'getAreas error: $e');
      }
    }
    return [];
  }

  @override
  Future<Area> getArea(String id) async {
    final response = await http.get(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/areas/$id'),
      headers: _headers,
    );
    return Area.fromJson(jsonDecode(response.body));
  }

  @override
  Future<Area> createArea(Map<String, dynamic> data) async {
    _ensureToken('createArea');
    final response = await http.post(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/areas'),
      headers: _headers,
      body: jsonEncode(data),
    );
    if (response.statusCode != 201) {
      throw Exception('فشل إنشاء المنطقة (${response.statusCode})');
    }
    return Area.fromJson(jsonDecode(response.body));
  }

  @override
  Future<Area> updateArea(String id, Map<String, dynamic> data) async {
    _ensureToken('updateArea');
    final response = await http.put(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/areas/$id'),
      headers: _headers,
      body: jsonEncode(data),
    );
    if (response.statusCode != 200) {
      throw Exception('فشل تحديث المنطقة (${response.statusCode})');
    }
    return Area.fromJson(jsonDecode(response.body));
  }

  @override
  Future<bool> deleteArea(String id) async {
    _ensureToken('deleteArea');
    final response = await http.delete(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/areas/$id'),
      headers: _headers,
    );
    if (response.statusCode != 200) {
      throw Exception('فشل حذف المنطقة (${response.statusCode})');
    }
    return true;
  }

  /// Pushes all local-only areas to the server, then merges server areas
  /// into local cache (preserving soft-deleted areas).
  Future<void> syncAreasToServer() async {
    try {
      final rid = await LocalDatabase.resolveRestaurantId();
      if (rid == null || rid.isEmpty) return;

      final localAreas = await OfflineDatabaseService.getAllAreas(rid);
      final serverAreas = await getAreas();

      // Deduplicate local areas by name — keep the first occurrence
      final seen = <String>{};
      final uniqueLocal = <Map<String, dynamic>>[];
      for (final a in localAreas) {
        final name = ((a['name'] as String?) ?? (a['name_ar'] as String?) ?? '')
            .trim();
        if (name.isEmpty || seen.contains(name)) continue;
        seen.add(name);
        uniqueLocal.add(a);
      }

      for (final local in uniqueLocal) {
        final name = local['name'] as String? ?? '';
        final nameAr = local['name_ar'] as String? ?? '';
        if (name.isEmpty && nameAr.isEmpty) continue;
        final displayName = name.isNotEmpty ? name : nameAr;
        final exists = serverAreas.any(
          (a) => a.name == displayName || a.nameAr == displayName,
        );
        if (exists) continue;
        try {
          await createArea({
            'name': displayName,
            'nameAr': nameAr.isNotEmpty ? nameAr : displayName,
            'deliveryFee': (local['delivery_fee'] as num?)?.toDouble() ?? 0,
          });
          Log.d(
            'RestaurantApi',
            'syncAreasToServer: pushed area "$displayName"',
          );
        } catch (e) {
          Log.e(
            'RestaurantApi',
            'syncAreasToServer: failed to push area "$displayName": $e',
          );
        }
      }

      // Merge server areas into local cache (skips soft-deleted ones).
      final updated = await getAreas();
      if (updated.isNotEmpty) {
        await OfflineDatabaseService.syncAreas(
          updated.map((a) => a.toJson()).toList(),
          rid,
        );
        Log.d(
          'RestaurantApi',
          'syncAreasToServer: merged ${updated.length} server areas',
        );
      }
    } catch (e) {
      Log.d('RestaurantApi', 'syncAreasToServer: $e');
    }
  }

  /// Pushes all local-only customers to the server, then re-fetches and caches.
  Future<void> syncCustomersToServer() async {
    try {
      final rid = await LocalDatabase.resolveRestaurantId();
      if (rid == null || rid.isEmpty) return;

      final localCustomers = await OfflineDatabaseService.searchCustomers(rid);
      localCustomers.removeWhere((c) {
        final phone = c['phone'] as String? ?? '';
        return phone.isEmpty || phone == '0000000000';
      });

      final serverCustomers = await getCustomers();

      for (final local in localCustomers) {
        final phone = local['phone'] as String? ?? '';
        if (phone.isEmpty) continue;
        final exists = serverCustomers.any((c) => c.phone == phone);
        if (!exists) {
          try {
            await createCustomer({
              'phone': phone,
              'name': local['name'] ?? phone,
            });
            Log.d(
              'RestaurantApi',
              'syncCustomersToServer: pushed customer $phone',
            );
          } catch (e) {
            Log.e(
              'RestaurantApi',
              'syncCustomersToServer: failed to push $phone: $e',
            );
          }
        }
      }

      final updated = await getCustomers();
      if (updated.isNotEmpty) {
        await OfflineDatabaseService.syncCustomers(
          updated.map((c) => c.toJson()).toList(),
          rid,
        );
        Log.d(
          'RestaurantApi',
          'syncCustomersToServer: cached ${updated.length} customers',
        );
      }
    } catch (e) {
      Log.d('RestaurantApi', 'syncCustomersToServer: $e');
    }
  }

  @override
  Future<List<Customer>> getCustomers({String? search}) async {
    _ensureToken('getCustomers');
    try {
      final uri = Uri.parse(
        '${UrlHelper.getAdminApiUrl()}/customers',
      ).replace(queryParameters: search != null ? {'search': search} : null);
      final response = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        return (jsonDecode(response.body) as List)
            .map((c) => Customer.fromJson(c))
            .toList();
      }
      Log.d('RestaurantApi', 'getCustomers: HTTP ${response.statusCode}');
    } catch (e) {
      if (e.runtimeType.toString() == 'TimeoutException') {
        Log.d('RestaurantApi', 'getCustomers: timeout');
      } else {
        Log.e('RestaurantApi', 'getCustomers error: $e');
      }
    }
    return [];
  }

  @override
  Future<Customer?> getCustomerByPhone(String phone) async {
    _ensureToken('getCustomerByPhone');
    final response = await http.get(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/customers/phone/$phone'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return Customer.fromJson(jsonDecode(response.body));
    }
    return null;
  }

  @override
  Future<Customer> findOrCreateCustomer(
    String phone, {
    String? name,
    Map<String, dynamic>? address,
  }) async {
    _ensureToken('findOrCreateCustomer');
    final body = <String, dynamic>{'phone': phone};
    if (name != null) body['name'] = name;
    if (address != null) body['address'] = address;
    final response = await http.post(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/customers/find-or-create'),
      headers: _headers,
      body: jsonEncode(body),
    );
    return Customer.fromJson(jsonDecode(response.body));
  }

  @override
  Future<Order?> createOrder(Map<String, dynamic> data) async {
    _ensureToken('createOrder');
    final response = await http.post(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/orders'),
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
      Uri.parse('${UrlHelper.getAdminApiUrl()}/orders/$orderId/status'),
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
    String? startDate,
    String? endDate,
    String? source,
    int limit = 500,
  }) async {
    _ensureToken('getOrders');
    final queryParams = <String, String>{'limit': limit.toString()};
    if (status != null) queryParams['status'] = status;
    if (type != null) queryParams['type'] = type;
    if (date != null) queryParams['date'] = date;
    if (startDate != null) queryParams['startDate'] = startDate;
    if (endDate != null) queryParams['endDate'] = endDate;
    if (source != null) queryParams['source'] = source;
    final uri = Uri.parse(
      '${UrlHelper.getAdminApiUrl()}/orders',
    ).replace(queryParameters: queryParams);
    try {
      final response = await http.get(uri, headers: _headers);
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is! List) {
          Log.w(
            'RestaurantApi',
            '⚠️ getOrders: expected List, got ${decoded.runtimeType}: ${response.body.substring(0, 200)}',
          );
          return [];
        }
        final orders = <Order>[];
        for (final o in decoded) {
          try {
            orders.add(Order.fromJson(o));
          } catch (e) {
            Log.e(
              'RestaurantApi',
              '⚠️ getOrders: failed to parse order ${o['id']}: $e',
            );
          }
        }
        Log.d(
          'RestaurantApi',
          '✅ getOrders: parsed ${orders.length}/${decoded.length} orders',
        );
        return orders;
      }
      Log.w(
        'RestaurantApi',
        '⚠️ getOrders: HTTP ${response.statusCode} — ${response.body}',
      );
      return [];
    } catch (e) {
      Log.e('RestaurantApi', '⚠️ getOrders: exception — $e');
      return [];
    }
  }

  @override
  Future<Order?> acceptOrder(String orderId) async {
    _ensureToken('acceptOrder');
    final response = await http.post(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/orders/$orderId/accept'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return Order.fromJson(jsonDecode(response.body));
    }
    return null;
  }

  @override
  Future<Order?> rejectOrder(String orderId, {String? reason}) async {
    _ensureToken('rejectOrder');
    final response = await http.post(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/orders/$orderId/reject'),
      headers: _headers,
      body: reason != null ? jsonEncode({'reason': reason}) : null,
    );
    if (response.statusCode == 200) {
      return Order.fromJson(jsonDecode(response.body));
    }
    return null;
  }

  @override
  Future<Order?> updateOrder(String orderId, Map<String, dynamic> data) async {
    _ensureToken('updateOrder');
    final response = await http.put(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/orders/$orderId'),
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
      Uri.parse('${UrlHelper.getAdminApiUrl()}/orders/$orderId'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  Future<bool> createShift(Map<String, dynamic> data) async {
    final branchId = _activeBranchId ?? data['branchId'] as String?;
    if (branchId == null) return false;
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (branchId.isNotEmpty) 'X-Branch-ID': branchId,
    };
    try {
      final response = await http
          .post(
            Uri.parse('${UrlHelper.getAdminApiUrl()}/shifts'),
            headers: headers,
            body: jsonEncode(data),
          )
          .timeout(const Duration(seconds: 10));
      return response.statusCode == 201;
    } catch (e) {
      Log.e('RestaurantApi', 'createShift error: $e');
      return false;
    }
  }

  Future<bool> updateShift(String shiftId, Map<String, dynamic> data) async {
    final branchId = _activeBranchId ?? data['branchId'] as String?;
    if (branchId == null) return false;
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (branchId.isNotEmpty) 'X-Branch-ID': branchId,
    };
    try {
      final response = await http
          .patch(
            Uri.parse('${UrlHelper.getAdminApiUrl()}/shifts/$shiftId'),
            headers: headers,
            body: jsonEncode(data),
          )
          .timeout(const Duration(seconds: 10));
      return response.statusCode == 200;
    } catch (e) {
      Log.e('RestaurantApi', 'updateShift error: $e');
      return false;
    }
  }

  @override
  Future<Order?> payOrder(String orderId, String paymentMethod) async {
    _ensureToken('payOrder');
    final response = await http.patch(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/orders/$orderId/pay'),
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
      Uri.parse('${UrlHelper.getAdminApiUrl()}/orders/$orderId/print'),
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
      Uri.parse('${UrlHelper.getAdminApiUrl()}/orders/$orderId/printed'),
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
      Uri.parse(
        '${UrlHelper.getAdminApiUrl()}/customers/$customerId/addresses',
      ),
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
      Uri.parse('${UrlHelper.getAdminApiUrl()}/customers/addresses/$addressId'),
      headers: _headers,
      body: jsonEncode(data),
    );
    return CustomerAddress.fromJson(jsonDecode(response.body));
  }

  @override
  Future<bool> deleteCustomerAddress(String addressId) async {
    _ensureToken('deleteCustomerAddress');
    final response = await http.delete(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/customers/addresses/$addressId'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  @override
  Future<Customer?> getCustomer(String id) async {
    _ensureToken('getCustomer');
    final response = await http.get(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/customers/$id'),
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
      Uri.parse('${UrlHelper.getAdminApiUrl()}/customers/$customerId/orders'),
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
      Uri.parse('${UrlHelper.getAdminApiUrl()}/customers/$id'),
      headers: _headers,
      body: jsonEncode(data),
    );
    return Customer.fromJson(jsonDecode(response.body));
  }

  @override
  Future<Customer> createCustomer(Map<String, dynamic> data) async {
    _ensureToken('createCustomer');
    final response = await http.post(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/customers'),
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
      Uri.parse('${UrlHelper.getAdminApiUrl()}/customers/$id'),
      headers: _headers,
    );
    return response.statusCode == 200;
  }

  @override
  Future<CashierSession?> openSession(double openingBalance) async {
    _ensureToken('openSession');
    final response = await http.post(
      Uri.parse('${UrlHelper.getPosApiUrl()}/shifts/open'),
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
      Uri.parse('${UrlHelper.getPosApiUrl()}/shifts/close'),
      headers: _headers,
      body: jsonEncode({
        'sessionId': sessionId,
        'closingBalance': closingBalance,
        'notes': ?notes,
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
      Uri.parse('${UrlHelper.getPosApiUrl()}/shifts/current'),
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
      Uri.parse('${UrlHelper.getPosApiUrl()}/shifts/history'),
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
      Uri.parse('${UrlHelper.getAdminApiUrl()}/users'),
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
      Uri.parse('${UrlHelper.getAdminApiUrl()}/users/$id'),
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
      Uri.parse('${UrlHelper.getAdminApiUrl()}/users/$id'),
      headers: _headers,
    );
    // 200 = deleted on the server. 404 = already gone — treat as success so the
    // local list is cleared too.
    if (response.statusCode == 200 || response.statusCode == 404) return true;
    // Surface the server's reason (e.g. last admin / developer) to the UI.
    String msg = 'تعذّر حذف المستخدم';
    try {
      final body = jsonDecode(response.body);
      if (body is Map && body['error'] != null) msg = body['error'].toString();
    } catch (e) {
      Log.w('RestaurantApi', 'deleteUser failed', e);
    }
    throw Exception(msg);
  }

  @override
  Future<List<Map<String, dynamic>>> getCashiersForOffline() async {
    _ensureToken('getCashiersForOffline');
    final response = await http.get(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/users/offline-sync'),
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
      final response = await http.put(
        Uri.parse('${UrlHelper.getAdminApiUrl()}/users/$userId'),
        headers: _headers,
        body: jsonEncode({'pin': newPin}),
      );
      return response.statusCode == 200;
    } catch (e) {
      Log.e('RestaurantApi', 'Reset PIN error: $e');
      return false;
    }
  }

  @override
  Future<List<User>> getUsers() async {
    _ensureToken('getUsers');
    final response = await http.get(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/users'),
      headers: _headers,
    );
    if (response.statusCode == 200) {
      return (jsonDecode(response.body) as List)
          .map((u) => User.fromJson(u))
          .toList();
    }
    return [];
  }

  // ── Developer users endpoints ───────────────────────────────────────────

  Future<Map<String, dynamic>?> createFirstUser({
    required String name,
    required String pin,
    String? phone,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('${UrlHelper.getApiUrl()}/setup/first-user'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'name': name, 'pin': pin, 'phone': ?phone}),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 201) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (e) {
      Log.e('RestaurantApi', 'createFirstUser error: $e');
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> getDeveloperUsers() async {
    try {
      final response = await http
          .get(
            Uri.parse('${UrlHelper.getApiUrl()}/developer/users'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return List<Map<String, dynamic>>.from(
          (jsonDecode(response.body) as List).map(
            (e) => Map<String, dynamic>.from(e),
          ),
        );
      }
    } catch (e) {
      Log.e('RestaurantApi', 'getDeveloperUsers error: $e');
    }
    return [];
  }

  Future<Map<String, dynamic>?> createDeveloperUser(
    Map<String, dynamic> data,
  ) async {
    try {
      final response = await http
          .post(
            Uri.parse('${UrlHelper.getApiUrl()}/developer/users'),
            headers: _headers,
            body: jsonEncode(data),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 201) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (e) {
      Log.e('RestaurantApi', 'createDeveloperUser error: $e');
    }
    return null;
  }

  /// Updates a user in the developer panel.
  /// Returns a map with either `{'user': ...}` on success or `{'error': '...'}` on failure.
  Future<Map<String, dynamic>?> updateDeveloperUser(
    String id,
    Map<String, dynamic> data,
  ) async {
    try {
      final response = await http
          .put(
            Uri.parse('${UrlHelper.getApiUrl()}/developer/users/$id'),
            headers: _headers,
            body: jsonEncode(data),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return {'user': jsonDecode(response.body)};
      }
      // Pass through server error message
      try {
        final errBody = jsonDecode(response.body) as Map<String, dynamic>;
        return {
          'error':
              errBody['error'] as String? ??
              'فشل التحديث (${response.statusCode})',
        };
      } catch (_) {
        return {'error': 'فشل التحديث (${response.statusCode})'};
      }
    } catch (e) {
      Log.e('RestaurantApi', 'updateDeveloperUser error: $e');
      return {'error': 'خطأ في الاتصال: $e'};
    }
  }

  /// Deletes a user from the developer panel.
  /// Returns `{'success': true}` on success or `{'error': '...'}` on failure.
  Future<Map<String, dynamic>> deleteDeveloperUser(String id) async {
    try {
      final response = await http
          .delete(
            Uri.parse('${UrlHelper.getApiUrl()}/developer/users/$id'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return {'success': true};
      }
      try {
        final errBody = jsonDecode(response.body) as Map<String, dynamic>;
        return {
          'error':
              errBody['error'] as String? ??
              'فشل الحذف (${response.statusCode})',
        };
      } catch (_) {
        return {'error': 'فشل الحذف (${response.statusCode})'};
      }
    } catch (e) {
      Log.e('RestaurantApi', 'deleteDeveloperUser error: $e');
      return {'error': 'خطأ في الاتصال: $e'};
    }
  }

  Future<bool> developerVerify(String password) async {
    try {
      final response = await http
          .post(
            Uri.parse('${UrlHelper.getApiUrl()}/developer/verify'),
            headers: _headers,
            body: jsonEncode({'password': password}),
          )
          .timeout(const Duration(seconds: 10));
      return response.statusCode == 200;
    } catch (e) {
      Log.e('RestaurantApi', 'developerVerify error: $e');
      return false;
    }
  }

  @override
  Future<List<GlobalExtra>> getGlobalExtras() async {
    _ensureToken('getGlobalExtras');
    final url = Uri.parse('${UrlHelper.getAdminApiUrl()}/extras');
    final response = await http
        .get(url, headers: _headers)
        .timeout(const Duration(seconds: 8));
    if (response.statusCode == 200) {
      return (jsonDecode(response.body) as List)
          .map((e) => GlobalExtra.fromJson(e))
          .toList();
    }
    throw http.ClientException(
      'Extras request failed with status ${response.statusCode}',
      url,
    );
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
      Uri.parse('${UrlHelper.getAdminApiUrl()}/extras'),
      headers: _headers,
      body: jsonEncode({
        'name': name,
        'nameAr': nameAr,
        'price': price,
        'description': ?description,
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
    bool? showOnWeb,
  }) async {
    _ensureToken('updateGlobalExtra');
    final body = <String, dynamic>{};
    if (name != null) body['name'] = name;
    if (nameAr != null) body['nameAr'] = nameAr;
    if (price != null) body['price'] = price;
    if (isActive != null) body['isActive'] = isActive;
    if (showOnWeb != null) body['showOnWeb'] = showOnWeb;
    final response = await http.put(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/extras/$id'),
      headers: _headers,
      body: jsonEncode(body),
    );
    return GlobalExtra.fromJson(jsonDecode(response.body));
  }

  @override
  Future<void> deleteGlobalExtra(String id) async {
    _ensureToken('deleteGlobalExtra');
    await http.delete(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/extras/$id'),
      headers: _headers,
    );
  }

  // ── Web visibility ────────────────────────────────────────────────────────
  // POS-only (not on the ApiService interface) — the customer web client has no
  // business reading or writing these flags.

  /// The full web-visibility tree for the active branch: categories → products
  /// → sizes, plus branch-wide extras and a summary. Deliberately includes rows
  /// hidden from the web and rows deactivated on the POS, so both can be shown
  /// and restored. Throws on failure so callers can distinguish offline from
  /// "the branch has no catalog".
  Future<Map<String, dynamic>> getWebVisibility() async {
    _ensureToken('getWebVisibility');
    var url = Uri.parse('${UrlHelper.getPosApiUrl()}/web-visibility');
    var response = await http
        .get(url, headers: _headers)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode == 404) {
      final legacyUrl = Uri.parse(
        '${UrlHelper.getAdminApiUrl()}/web-visibility',
      );
      final legacyResponse = await http
          .get(legacyUrl, headers: _headers)
          .timeout(const Duration(seconds: 12));
      if (legacyResponse.statusCode != 404) {
        url = legacyUrl;
        response = legacyResponse;
      }
    }
    if (response.statusCode == 200) {
      return jsonDecode(response.body) as Map<String, dynamic>;
    }
    throw http.ClientException(
      'Web visibility request failed with status ${response.statusCode}',
      url,
    );
  }

  /// Sets `showOnWeb` on one or more items in a single request.
  /// Each entry: `{'type': 'category'|'product'|'size'|'extra', 'id': String,
  /// 'showOnWeb': bool}`. Returns false on any non-200 so the caller can revert
  /// its optimistic update.
  Future<bool> setWebVisibility(List<Map<String, dynamic>> items) async {
    _ensureToken('setWebVisibility');
    if (items.isEmpty) return true;
    try {
      var response = await http
          .patch(
            Uri.parse('${UrlHelper.getPosApiUrl()}/web-visibility'),
            headers: _headers,
            body: jsonEncode({'items': items}),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 404) {
        response = await http
            .patch(
              Uri.parse('${UrlHelper.getAdminApiUrl()}/web-visibility'),
              headers: _headers,
              body: jsonEncode({'items': items}),
            )
            .timeout(const Duration(seconds: 15));
      }
      return response.statusCode == 200;
    } catch (e) {
      Log.e('RestaurantApi', '❌ setWebVisibility error: $e');
      return false;
    }
  }

  Future<List<WebOrder>> getPendingWebOrders() async {
    try {
      final url = '${UrlHelper.getPosApiUrl()}/web-orders/pending';
      final response = await http.get(Uri.parse(url), headers: _headers);
      if (response.statusCode == 200) {
        return (jsonDecode(response.body) as List)
            .map((o) => WebOrder.fromJson(o))
            .toList();
      }
    } catch (e) {
      Log.e('RestaurantApi', '❌ getPendingWebOrders error: $e');
    }
    return [];
  }

  Future<WebOrder?> acceptWebOrder(String id) async {
    _ensureToken('acceptWebOrder');
    try {
      final response = await http.patch(
        Uri.parse('${UrlHelper.getPosApiUrl()}/web-orders/$id/accept'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return WebOrder.fromJson(jsonDecode(response.body));
      }
      Log.w(
        'RestaurantApi',
        '⚠️ acceptWebOrder: ${response.statusCode} — ${response.body}',
      );
      if (response.statusCode == 400) {
        throw Exception('already_processed');
      }
    } catch (e) {
      if (e is Exception && e.toString().contains('already_processed')) rethrow;
      Log.e('RestaurantApi', '❌ acceptWebOrder error: $e');
    }
    return null;
  }

  Future<WebOrder?> rejectWebOrder(String id, {String? reason}) async {
    _ensureToken('rejectWebOrder');
    try {
      final response = await http.patch(
        Uri.parse('${UrlHelper.getPosApiUrl()}/web-orders/$id/reject'),
        headers: _headers,
        body: jsonEncode({'reason': reason ?? 'بدون سبب'}),
      );
      if (response.statusCode == 200) {
        return WebOrder.fromJson(jsonDecode(response.body));
      }
      Log.w(
        'RestaurantApi',
        '⚠️ rejectWebOrder: ${response.statusCode} — ${response.body}',
      );
      if (response.statusCode == 400) {
        throw Exception('already_processed');
      }
    } catch (e) {
      if (e is Exception && e.toString().contains('already_processed')) rethrow;
      Log.e('RestaurantApi', '❌ rejectWebOrder error: $e');
    }
    return null;
  }

  Future<WebOrder?> completeWebOrder(String id) async {
    _ensureToken('completeWebOrder');
    try {
      final response = await http.patch(
        Uri.parse('${UrlHelper.getPosApiUrl()}/web-orders/$id/complete'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return WebOrder.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      Log.w('RestaurantApi', 'completeWebOrder failed', e);
    }
    return null;
  }

  Future<bool> deleteWebOrder(String id) async {
    _ensureToken('deleteWebOrder');
    try {
      final response = await http.delete(
        Uri.parse('${UrlHelper.getPosApiUrl()}/web-orders/$id'),
        headers: _headers,
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<Driver>> getDrivers({bool? isActive}) async {
    try {
      final uri = Uri.parse('${UrlHelper.getAdminApiUrl()}/drivers').replace(
        queryParameters: isActive != null
            ? {'isActive': isActive.toString()}
            : null,
      );
      final response = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        return (jsonDecode(response.body) as List)
            .map((d) => Driver.fromJson(d))
            .toList();
      }
      Log.d('RestaurantApi', 'getDrivers: HTTP ${response.statusCode}');
    } catch (e) {
      if (e.runtimeType.toString() == 'TimeoutException') {
        Log.d('RestaurantApi', 'getDrivers: timeout');
      } else {
        Log.e('RestaurantApi', 'getDrivers error: $e');
      }
    }
    return [];
  }

  @override
  Future<Driver> createDriver(String name, String phone) async {
    _ensureToken('createDriver');
    final response = await http.post(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/drivers'),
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
      Uri.parse('${UrlHelper.getAdminApiUrl()}/drivers/$id'),
      headers: _headers,
      body: jsonEncode(body),
    );
    return Driver.fromJson(jsonDecode(response.body));
  }

  @override
  Future<bool> deleteDriver(String id) async {
    _ensureToken('deleteDriver');
    final response = await http.delete(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/drivers/$id'),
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
        '${UrlHelper.getAdminApiUrl()}/drivers/$driverId/deliveries',
      ).replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
      final response = await http.get(uri, headers: _headers);
      if (response.statusCode == 200) {
        return (jsonDecode(response.body) as List)
            .map((d) => DriverDelivery.fromJson(d))
            .toList();
      }
    } catch (e) {
      Log.w('RestaurantApi', 'deleteDriver failed', e);
    }
    return [];
  }

  // ── Offers ─────────────────────────────────────────────────────────────────

  // ── Slides ──────────────────────────────────────────────────────────────

  Future<List<Slide>> getSlides() async {
    _ensureToken('getSlides');
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getAdminApiUrl()}/slides'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return (jsonDecode(response.body) as List)
            .map((s) => Slide.fromJson(s))
            .toList();
      }
    } catch (e) {
      Log.w('RestaurantApi', 'deleteDriver failed', e);
    }
    return [];
  }

  Future<Slide?> createSlide(
    String imageUrl, {
    int displayOrder = 0,
    bool isActive = true,
  }) async {
    _ensureToken('createSlide');
    try {
      final response = await http.post(
        Uri.parse('${UrlHelper.getAdminApiUrl()}/slides'),
        headers: _headers,
        body: jsonEncode({
          'imageUrl': imageUrl,
          'displayOrder': displayOrder,
          'isActive': isActive,
        }),
      );
      if (response.statusCode == 201) {
        return Slide.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      Log.w('RestaurantApi', 'createSlide failed', e);
    }
    return null;
  }

  Future<Slide?> updateSlide(String id, Map<String, dynamic> data) async {
    _ensureToken('updateSlide');
    try {
      final response = await http.put(
        Uri.parse('${UrlHelper.getAdminApiUrl()}/slides/$id'),
        headers: _headers,
        body: jsonEncode(data),
      );
      if (response.statusCode == 200) {
        return Slide.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      Log.w('RestaurantApi', 'updateSlide failed', e);
    }
    return null;
  }

  Future<bool> deleteSlide(String id) async {
    _ensureToken('deleteSlide');
    try {
      final response = await http.delete(
        Uri.parse('${UrlHelper.getAdminApiUrl()}/slides/$id'),
        headers: _headers,
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<Offer>> getOffers() async {
    _ensureToken('getOffers');
    try {
      final response = await http
          .get(
            Uri.parse('${UrlHelper.getAdminApiUrl()}/offers'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return (data as List).map((o) => Offer.fromJson(o)).toList();
      }
      Log.d('RestaurantApi', 'getOffers: HTTP ${response.statusCode}');
    } catch (e) {
      if (e.runtimeType.toString() == 'TimeoutException') {
        Log.d('RestaurantApi', 'getOffers: timeout');
      } else {
        Log.e('RestaurantApi', 'getOffers error: $e');
      }
    }
    return [];
  }

  @override
  Future<Offer?> createOffer(Map<String, dynamic> offerData) async {
    _ensureToken('createOffer');
    try {
      final response = await http
          .post(
            Uri.parse('${UrlHelper.getAdminApiUrl()}/offers'),
            headers: _headers,
            body: jsonEncode(offerData),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 200 || response.statusCode == 201) {
        return Offer.fromJson(jsonDecode(response.body));
      }
      Log.d('RestaurantApi', 'createOffer: HTTP ${response.statusCode}');
    } catch (e) {
      if (e.runtimeType.toString() == 'TimeoutException') {
        Log.d('RestaurantApi', 'createOffer: timeout');
      } else {
        Log.e('RestaurantApi', 'createOffer error: $e');
      }
    }
    return null;
  }

  @override
  Future<Offer?> updateOffer(String id, Map<String, dynamic> offerData) async {
    _ensureToken('updateOffer');
    try {
      final response = await http
          .put(
            Uri.parse('${UrlHelper.getAdminApiUrl()}/offers/$id'),
            headers: _headers,
            body: jsonEncode(offerData),
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        return Offer.fromJson(jsonDecode(response.body));
      }
      Log.d('RestaurantApi', 'updateOffer: HTTP ${response.statusCode}');
    } catch (e) {
      if (e.runtimeType.toString() == 'TimeoutException') {
        Log.d('RestaurantApi', 'updateOffer: timeout');
      } else {
        Log.e('RestaurantApi', 'updateOffer error: $e');
      }
    }
    return null;
  }

  @override
  Future<bool> deleteOffer(String id) async {
    _ensureToken('deleteOffer');
    try {
      final response = await http
          .delete(
            Uri.parse('${UrlHelper.getAdminApiUrl()}/offers/$id'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 15));
      return response.statusCode == 200;
    } catch (e) {
      if (e.runtimeType.toString() == 'TimeoutException') {
        Log.d('RestaurantApi', 'deleteOffer: timeout');
      } else {
        Log.e('RestaurantApi', 'deleteOffer error: $e');
      }
    }
    return false;
  }

  @override
  Future<Offer?> toggleOffer(String id) async {
    _ensureToken('toggleOffer');
    try {
      final response = await http
          .post(
            Uri.parse('${UrlHelper.getAdminApiUrl()}/offers/$id/toggle'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 200) {
        return Offer.fromJson(jsonDecode(response.body));
      }
      Log.d('RestaurantApi', 'toggleOffer: HTTP ${response.statusCode}');
    } catch (e) {
      if (e.runtimeType.toString() == 'TimeoutException') {
        Log.d('RestaurantApi', 'toggleOffer: timeout');
      } else {
        Log.e('RestaurantApi', 'toggleOffer error: $e');
      }
    }
    return null;
  }

  @override
  Future<Map<String, List<Order>>> getUnpaidOrders({String? type}) async {
    _ensureToken('getUnpaidOrders');
    List<Order> parseList(List raw, String label) {
      final result = <Order>[];
      for (final o in raw) {
        try {
          result.add(Order.fromJson(o));
        } catch (e) {
          Log.e(
            'RestaurantApi',
            '⚠️ getUnpaidOrders[$label]: failed to parse order ${o['id']}: $e',
          );
        }
      }
      return result;
    }

    try {
      final uri = Uri.parse(
        '${UrlHelper.getAdminApiUrl()}/orders/unpaid',
      ).replace(queryParameters: type != null ? {'type': type} : null);
      final response = await http.get(uri, headers: _headers);
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final result = {
          'dineIn': parseList(data['dineIn'] as List, 'dineIn'),
          'delivery': parseList(data['delivery'] as List, 'delivery'),
          'pickup': parseList(data['pickup'] as List, 'pickup'),
        };
        Log.d(
          'RestaurantApi',
          '✅ getUnpaidOrders: dineIn=${result['dineIn']!.length} delivery=${result['delivery']!.length} pickup=${result['pickup']!.length}',
        );
        return result;
      }
      Log.w(
        'RestaurantApi',
        '⚠️ getUnpaidOrders: HTTP ${response.statusCode} — ${response.body}',
      );
    } catch (e) {
      Log.e('RestaurantApi', '⚠️ getUnpaidOrders: exception — $e');
    }
    return {'dineIn': [], 'delivery': [], 'pickup': []};
  }

  @override
  Future<Order?> assignDriver(String orderId, String driverId) async {
    _ensureToken('assignDriver');
    try {
      final response = await http.post(
        Uri.parse(
          '${UrlHelper.getAdminApiUrl()}/orders/$orderId/assign-driver',
        ),
        headers: _headers,
        body: jsonEncode({'driverId': driverId}),
      );
      if (response.statusCode == 200) {
        return Order.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      Log.w('RestaurantApi', 'assignDriver failed', e);
    }
    return null;
  }

  @override
  Future<Order?> collectCash(String orderId) async {
    _ensureToken('collectCash');
    try {
      final response = await http.post(
        Uri.parse('${UrlHelper.getAdminApiUrl()}/orders/$orderId/collect-cash'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return Order.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      Log.w('RestaurantApi', 'collectCash failed', e);
    }
    return null;
  }

  @override
  Future<CustomerWithAddress?> getCustomerWithAddress(String phone) async {
    _ensureToken('getCustomerWithAddress');
    try {
      Log.d('RestaurantApi', '🔍 API: Fetching customer with phone=$phone');
      final response = await http.get(
        Uri.parse('${UrlHelper.getAdminApiUrl()}/customers/by-phone/$phone'),
        headers: _headers,
      );
      Log.d('RestaurantApi', '📡 API: Status=${response.statusCode}');
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final addresses = data['allAddresses'] as List?;
        Log.d('RestaurantApi', '📦 API: addresses=${addresses?.length ?? 0}');
        if (addresses != null && addresses.isNotEmpty) {
          Log.d(
            'RestaurantApi',
            '📦 API: first address="${addresses[0]['address']}"',
          );
        }
        return CustomerWithAddress.fromJson(data);
      }
      if (response.statusCode == 404) {
        Log.e('RestaurantApi', '❌ API: Customer not found');
      }
      return null;
    } catch (e) {
      Log.e('RestaurantApi', '❌ API: getCustomerWithAddress error: $e');
      return null;
    }
  }

  @override
  Future<bool> markCashCollected(String orderId) async {
    _ensureToken('markCashCollected');
    try {
      final response = await http.post(
        Uri.parse(
          '${UrlHelper.getAdminApiUrl()}/orders/$orderId/cash-collected',
        ),
        headers: _headers,
      );
      return response.statusCode == 200;
    } catch (e) {
      Log.e('RestaurantApi', 'Mark cash collected error: $e');
      return false;
    }
  }

  @override
  Future<Order?> markOrderPaid(String orderId, {String? paymentMethod}) async {
    _ensureToken('markOrderPaid');
    try {
      final response = await http.post(
        Uri.parse('${UrlHelper.getAdminApiUrl()}/orders/$orderId/mark-paid'),
        headers: _headers,
        body: jsonEncode({'paymentMethod': paymentMethod ?? 'cash'}),
      );
      if (response.statusCode == 200) {
        return Order.fromJson(jsonDecode(response.body));
      }
    } catch (e) {
      Log.w('RestaurantApi', 'markOrderPaid failed', e);
    }
    return null;
  }

  Future<List<OrderActionLog>> getOrderActionLogs(String orderId) async {
    _ensureToken('getOrderActionLogs');
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getAdminApiUrl()}/orders/$orderId/action-logs'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        return (jsonDecode(response.body) as List)
            .map((e) => OrderActionLog.fromJson(e))
            .toList();
      }
    } catch (e) {
      Log.w('RestaurantApi', 'markOrderPaid failed', e);
    }
    return [];
  }

  @override
  Future<SyncResult> syncOfflineOrders(
    List<Map<String, dynamic>> orders,
  ) async {
    _ensureToken('syncOfflineOrders');
    final response = await http.post(
      Uri.parse('${UrlHelper.getPosApiUrl()}/sync/push'),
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
      '${UrlHelper.getPosApiUrl()}/reports/daily',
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
      '${UrlHelper.getPosApiUrl()}/reports/monthly',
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
      '${UrlHelper.getPosApiUrl()}/reports/products',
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
      '${UrlHelper.getPosApiUrl()}/reports/employees',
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
      '${UrlHelper.getPosApiUrl()}/reports/dashboard',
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
      '${UrlHelper.getPosApiUrl()}/reports/customers',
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
      '${UrlHelper.getPosApiUrl()}/reports/areas',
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
      '${UrlHelper.getPosApiUrl()}/reports/export/$type',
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
    final response = await http.post(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/drivers'),
      headers: _headers,
      body: jsonEncode({'name': name, 'phone': phone}),
    );
    if (response.statusCode != 201) {
      throw Exception('فشل إنشاء السائق (${response.statusCode})');
    }
    return Driver.fromJson(jsonDecode(response.body));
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
      'name': ?name,
      'phone': ?phone,
      'isActive': ?isActive,
    };
    final response = await http.put(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/drivers/$driverId'),
      headers: _headers,
      body: jsonEncode(body),
    );
    if (response.statusCode != 200) {
      throw Exception('فشل تحديث السائق (${response.statusCode})');
    }
    return Driver.fromJson(jsonDecode(response.body));
  }

  @override
  Future<Map<String, dynamic>> deleteBranchDriver(
    String branchId,
    String driverId,
  ) async {
    final response = await http.delete(
      Uri.parse('${UrlHelper.getAdminApiUrl()}/drivers/$driverId'),
      headers: _headers,
    );
    if (response.statusCode != 200) {
      throw Exception('فشل حذف السائق (${response.statusCode})');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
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
  Future<List<Order>> getBranchCustomerOrders(
    String branchId,
    String customerId,
  ) async {
    final r = await _dio.get(
      '/branches/$branchId/customers/$customerId/orders',
    );
    return (r.data as List).map((o) => Order.fromJson(o)).toList();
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

  Future<ToggleWebOrdersResult> toggleBranchWebOrders(
    String branchId,
    bool accepting,
  ) async {
    _ensureToken('toggleBranchWebOrders');
    try {
      final response = await http.patch(
        Uri.parse(
          '${UrlHelper.getPosApiUrl()}/branches/$branchId/toggle-web-orders',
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
      Log.e('RestaurantApi', 'Toggle branch web orders error: $e');
    }
    return ToggleWebOrdersResult(success: false);
  }

  // ── Printer CRUD ─────────────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> getPrinters() async {
    try {
      final response = await http
          .get(
            Uri.parse('${UrlHelper.getPosApiUrl()}/printers'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        return List<Map<String, dynamic>>.from(jsonDecode(response.body));
      }
    } catch (e) {
      Log.e('RestaurantApi', 'Get printers error: $e');
    }
    return [];
  }

  Future<Map<String, dynamic>> addPrinter(Map<String, dynamic> data) async {
    _ensureToken('addPrinter');
    final response = await http.post(
      Uri.parse('${UrlHelper.getPosApiUrl()}/printers'),
      headers: _headers,
      body: jsonEncode(data),
    );
    if (response.statusCode == 201 || response.statusCode == 200) {
      return Map<String, dynamic>.from(jsonDecode(response.body));
    }
    final msg = 'HTTP ${response.statusCode}: ${response.body}';
    Log.e('RestaurantApi', 'Add printer error: $msg');
    throw Exception(msg);
  }

  Future<Map<String, dynamic>> updatePrinter(
    String id,
    Map<String, dynamic> data,
  ) async {
    _ensureToken('updatePrinter');
    final response = await http.put(
      Uri.parse('${UrlHelper.getPosApiUrl()}/printers/$id'),
      headers: _headers,
      body: jsonEncode(data),
    );
    if (response.statusCode == 200) {
      return Map<String, dynamic>.from(jsonDecode(response.body));
    }
    final msg = 'HTTP ${response.statusCode}: ${response.body}';
    Log.e('RestaurantApi', 'Update printer error: $msg');
    throw Exception(msg);
  }

  Future<void> deletePrinter(String id) async {
    _ensureToken('deletePrinter');
    final response = await http
        .delete(
          Uri.parse('${UrlHelper.getPosApiUrl()}/printers/$id'),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 5));
    if (response.statusCode == 200 || response.statusCode == 204) return;
    final msg = 'HTTP ${response.statusCode}: ${response.body}';
    Log.e('RestaurantApi', 'Delete printer error: $msg');
    throw Exception(msg);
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
      Log.e('RestaurantApi', 'syncPush error ($table): $e');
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
      Log.e('RestaurantApi', 'syncPull error ($table): $e');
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
            Uri.parse('${UrlHelper.getPosApiUrl()}/auth/validate-user/$userId'),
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
            Uri.parse('${UrlHelper.getPosApiUrl()}/auth/branch-users'),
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
    } catch (e) {
      Log.w('RestaurantApi', 'deletePrinter failed', e);
    }
    return [];
  }

  /// Called during bootstrap — logs in with just a PIN against the server's
  /// Prisma users table. Returns raw response map including user.pin (bcrypt
  /// hash) on success, null on fail.
  /// Passes through error codes: NO_USERS, USER_NOT_FOUND, USER_DISABLED.
  Future<Map<String, dynamic>?> loginWithPinOnly(String pin) async {
    try {
      final response = await http
          .post(
            Uri.parse('${UrlHelper.getApiUrl()}/auth/login-pin'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'pin': pin}),
          )
          .timeout(const Duration(seconds: 6));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        _token = data['token'] as String?;
        // Save apiKey for offline-first device auth (never expires)
        final branch = data['branch'] as Map<String, dynamic>?;
        final apiKey = branch?['apiKey'] as String?;
        if (apiKey != null && apiKey.isNotEmpty) {
          _apiKey = apiKey;
        }
        return data;
      }
      // Pass through all 401 error codes (NO_USERS, USER_NOT_FOUND, USER_DISABLED)
      if (response.statusCode == 401) {
        try {
          final errData = jsonDecode(response.body) as Map<String, dynamic>;
          return errData;
        } catch (e) {
          Log.w('RestaurantApi', 'deletePrinter failed', e);
        }
      }
    } catch (e) {
      Log.w('RestaurantApi', 'deletePrinter failed', e);
    }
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
            Uri.parse('${UrlHelper.getPosApiUrl()}/branches/$branchId/users'),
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
    } catch (e) {
      Log.w('RestaurantApi', 'deletePrinter failed', e);
    }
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
        if (apiKey != null && apiKey.isNotEmpty) 'X-Api-Key': apiKey,
        'X-Branch-ID': ?_activeBranchId,
      };
      final response = await http
          .post(
            Uri.parse('${UrlHelper.getPosApiUrl()}/sync/push'),
            headers: headers,
            body: jsonEncode({'dataType': dataType, 'payload': payload}),
          )
          .timeout(const Duration(seconds: 10));
      return response.statusCode == 200;
    } catch (e) {
      Log.e('RestaurantApi', 'pushSyncBuffer error: $e');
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
            Uri.parse('${UrlHelper.getPosApiUrl()}/sync/push'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (e) {
      Log.e('RestaurantApi', 'pullSyncBuffer error: $e');
    }
    return null;
  }

  /// Admin confirms receipt → server deletes the buffer items.
  Future<bool> clearSyncBuffer(List<String> ids) async {
    if (_token == null || ids.isEmpty) return false;
    try {
      final response = await http
          .delete(
            Uri.parse('${UrlHelper.getPosApiUrl()}/sync/push'),
            headers: _headers,
            body: jsonEncode({'ids': ids}),
          )
          .timeout(const Duration(seconds: 10));
      return response.statusCode == 200;
    } catch (e) {
      Log.e('RestaurantApi', 'clearSyncBuffer error: $e');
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
            Uri.parse('${UrlHelper.getPosApiUrl()}/sync/push'),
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

/// Runs in a background isolate through [compute] so selecting a large phone
/// image never freezes the cashier/admin interface.
Map<String, dynamic> _prepareCatalogImageForUpload(Map<String, dynamic> input) {
  final source = input['bytes'] as Uint8List;
  final originalName = input['fileName'] as String? ?? 'catalog-image.jpg';
  final decoded = image.decodeImage(source);
  if (decoded == null || source.length <= 300 * 1024) {
    return {'bytes': source, 'fileName': originalName};
  }

  const maxEdge = 900;
  final resized = decoded.width > maxEdge || decoded.height > maxEdge
      ? image.copyResize(
          decoded,
          width: decoded.width >= decoded.height ? maxEdge : null,
          height: decoded.height > decoded.width ? maxEdge : null,
          interpolation: image.Interpolation.average,
        )
      : decoded;
  final compressed = Uint8List.fromList(image.encodeJpg(resized, quality: 82));
  final dot = originalName.lastIndexOf('.');
  final baseName = dot > 0 ? originalName.substring(0, dot) : originalName;
  // Do not enlarge small/optimised input files merely to change their format.
  if (compressed.length >= source.length) {
    return {'bytes': source, 'fileName': originalName};
  }
  return {'bytes': compressed, 'fileName': '$baseName.jpg'};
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

import 'dart:convert';
import 'dart:developer' as dev;

import 'package:dio/dio.dart';
import 'package:http/http.dart' as http;
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/services/api_service.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import 'package:quickserve_shared/utils/log.dart';

class BranchSummary {
  final String id;
  final String name;
  final String? nameAr;
  final String? slug;
  final bool acceptingWebOrders;
  final bool isMain;

  const BranchSummary({
    required this.id,
    required this.name,
    this.nameAr,
    this.slug,
    this.acceptingWebOrders = false,
    this.isMain = false,
  });

  factory BranchSummary.fromJson(Map<String, dynamic> j) => BranchSummary(
        id: j['id'] ?? '',
        name: j['name'] ?? '',
        nameAr: j['nameAr'],
        slug: j['slug'],
        acceptingWebOrders: j['acceptingWebOrders'] ?? false,
        isMain: j['isMain'] ?? false,
      );

  String get displayName => nameAr?.isNotEmpty == true ? nameAr! : name;
}

class RestaurantDetail {
  final String id;
  final String name;
  final String? nameAr;
  final String slug;
  final bool isActive;
  final bool acceptingWebOrders;
  final List<BranchSummary> branches;
  final int branchCount;
  final String? logoUrl;
  final bool announcementEnabled;
  final String? announcementText;
  final String announcementDirection;

  const RestaurantDetail({
    required this.id,
    required this.name,
    this.nameAr,
    required this.slug,
    this.isActive = true,
    this.acceptingWebOrders = false,
    this.branches = const [],
    this.branchCount = 0,
    this.logoUrl,
    this.announcementEnabled = false,
    this.announcementText,
    this.announcementDirection = 'rtl',
  });

  factory RestaurantDetail.fromJson(Map<String, dynamic> j) => RestaurantDetail(
        id: j['id'] ?? '',
        name: j['name'] ?? '',
        nameAr: j['nameAr'],
        slug: j['slug'] ?? '',
        isActive: j['isActive'] ?? true,
        acceptingWebOrders: j['acceptingWebOrders'] ?? false,
        branches: (j['branches'] as List?)
                ?.map((b) => BranchSummary.fromJson(b))
                .toList() ??
            [],
        branchCount: j['branchCount'] ?? 0,
        logoUrl: j['logoUrl'],
        announcementEnabled: j['announcementEnabled'] == true,
        announcementText: j['announcementText'],
        announcementDirection:
            j['announcementDirection'] == 'ltr' ? 'ltr' : 'rtl',
      );

  String get displayName => nameAr?.isNotEmpty == true ? nameAr! : name;
  bool get isSingleBranch => branches.length == 1;
  bool get hasAnyAcceptingBranch => branches.any((b) => b.acceptingWebOrders);
}

class MenuData {
  final List<DisplayProduct> products;
  final List<Map<String, dynamic>> categories;
  final List<Map<String, dynamic>> branches;

  const MenuData({
    required this.products,
    required this.categories,
    required this.branches,
  });
}

class AreaInfo {
  final String id;
  final String name;
  final String nameAr;
  final double deliveryFee;
  final int? estimatedTime;
  final String branchId;
  final String branchName;
  final bool isMainBranch;
  final bool branchAcceptingWebOrders;

  const AreaInfo({
    required this.id,
    required this.name,
    required this.nameAr,
    this.deliveryFee = 0,
    this.estimatedTime,
    required this.branchId,
    required this.branchName,
    this.isMainBranch = false,
    this.branchAcceptingWebOrders = false,
  });

  factory AreaInfo.fromJson(Map<String, dynamic> j) {
    final branch = j['branch'] as Map<String, dynamic>? ?? {};
    return AreaInfo(
      id: j['id'] ?? '',
      name: j['name'] ?? '',
      nameAr: j['nameAr'] ?? j['name'] ?? '',
      deliveryFee: (j['deliveryFee'] ?? 0).toDouble(),
      estimatedTime: j['estimatedTime'] as int?,
      branchId: j['branchId'] ?? branch['id'] ?? '',
      branchName: (j['branchName'] as String?) ??
          branch['nameAr'] ??
          branch['name'] ??
          '',
      isMainBranch: (j['isMainBranch'] as bool?) ?? branch['isMain'] ?? false,
      branchAcceptingWebOrders: branch['acceptingWebOrders'] ?? false,
    );
  }

  String get displayName => nameAr.isNotEmpty ? nameAr : name;
  String get displayLabel =>
      branchName.isNotEmpty ? '$displayName - $branchName' : displayName;
}

class AvailabilityResult {
  final bool available;
  final String? message;
  final String? branchId;
  final String? branchName;
  final double deliveryFee;
  final int? estimatedTime;
  final List<Map<String, dynamic>> unavailableProducts;

  const AvailabilityResult({
    required this.available,
    this.message,
    this.branchId,
    this.branchName,
    this.deliveryFee = 0,
    this.estimatedTime,
    this.unavailableProducts = const [],
  });

  factory AvailabilityResult.fromJson(Map<String, dynamic> j) =>
      AvailabilityResult(
        available: j['available'] ?? false,
        message: j['message'],
        branchId: j['branchId'],
        branchName: j['branchName'],
        deliveryFee: (j['deliveryFee'] ?? 0).toDouble(),
        estimatedTime: j['estimatedTime'] as int?,
        unavailableProducts: (j['unavailableProducts'] as List?)
                ?.map((e) => Map<String, dynamic>.from(e))
                .toList() ??
            [],
      );
}

// ─── Service ──────────────────────────────────────────────────────────────────

class CustomerApiService implements ApiService {
  String? _token;

  final Dio _dio;

  @override
  String? get token => _token;

  CustomerApiService()
      : _dio = Dio(BaseOptions(
          baseUrl: UrlHelper.getApiUrl(),
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 15),
        )) {
    _dio.interceptors.add(InterceptorsWrapper(
      onError: (error, handler) {
        return handler.next(error);
      },
    ));
  }

  // ── helpers ──────────────────────────────────────────────────────────────

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  // ── Restaurant / branch info ──────────────────────────────────────────────

  Future<RestaurantDetail> getRestaurantDetail() async {
    final resp = await _dio.get('/customer/restaurant',
        options: Options(headers: _headers));
    return RestaurantDetail.fromJson(resp.data as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> getWebOrdersStatus(String branchId) async {
    final resp = await _dio.get('/customer/web-orders-status',
        queryParameters: {'branchId': branchId},
        options: Options(headers: _headers));
    return resp.data as Map<String, dynamic>;
  }

  Future<MenuData> getUnifiedMenu() async {
    final resp = await _dio.get('/customer/unified-menu',
        options: Options(headers: _headers));
    final data = resp.data as Map<String, dynamic>;
    final rawProducts = (data['products'] as List?) ?? [];
    final categoryImageById = <String, String>{
      for (final raw in (data['categories'] as List?) ?? [])
        if (raw is Map &&
            raw['id'] is String &&
            raw['imageUrl'] is String &&
            (raw['imageUrl'] as String).trim().isNotEmpty)
          raw['id'] as String: (raw['imageUrl'] as String).trim(),
    };

    // Normalise a string for grouping: trim, collapse whitespace, lowercase.
    String norm(String s) =>
        s.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

    // Build DisplayProduct objects from the (already-merged) API response.
    final parsed = rawProducts.map((p) {
      final productId = (p['id'] ?? '') as String;
      final branches = (p['branches'] as List?) ?? [];
      final productType = (p['type'] as String?)?.toUpperCase() ?? 'FIXED';

      // ── Sizes: prefer backend mergedSizes when available (already merged by
      //    name with minPrice/maxPrice).  Fall back to per-branch lists and
      //    merge client-side by normalised nameAr.
      final List<ProductSize> sizes;
      final rawMergedSizes = p['mergedSizes'] as List?;
      if (rawMergedSizes != null && rawMergedSizes.isNotEmpty) {
        // Backend already did the work — just parse.
        sizes = rawMergedSizes.map((s) {
          final m = s as Map<String, dynamic>;
          return ProductSize(
            id: '${productId}_size_${norm(m['nameAr'] as String? ?? m['name'] as String? ?? '')}',
            productId: productId,
            name: (m['name'] as String?) ?? '',
            nameAr: (m['nameAr'] as String?) ?? '',
            price: ((m['minPrice'] ?? m['price'] ?? 0) as num).toDouble(),
            maxPrice:
                ((m['maxPrice'] ?? m['minPrice'] ?? m['price'] ?? 0) as num)
                    .toDouble(),
            isAvailable: true,
          );
        }).toList();
      } else {
        // Client-side merge: group sizes from all branches by normalised nameAr.
        final sizeGroups = <String, _SizeMerge>{};
        for (final branch in branches) {
          for (final s in (branch['sizes'] as List?) ?? []) {
            final size = ProductSize.fromJson(s as Map<String, dynamic>);
            final key = norm(size.nameAr.isNotEmpty ? size.nameAr : size.name);
            final existing = sizeGroups[key];
            if (existing == null) {
              sizeGroups[key] = _SizeMerge(size);
            } else {
              existing.add(size.price);
            }
          }
        }
        sizes = sizeGroups.entries
            .map((e) => e.value.toMergedSize(productId))
            .toList();
      }

      // ── Extras: same pattern as sizes.
      final List<GlobalExtra> extras;
      final rawMergedExtras = p['mergedExtras'] as List?;
      if (rawMergedExtras != null && rawMergedExtras.isNotEmpty) {
        extras = rawMergedExtras.map((e) {
          final m = e as Map<String, dynamic>;
          return GlobalExtra(
            id: '${productId}_extra_${norm(m['nameAr'] as String? ?? m['name'] as String? ?? '')}',
            name: (m['name'] as String?) ?? '',
            nameAr: (m['nameAr'] as String?) ?? '',
            price: ((m['minPrice'] ?? m['price'] ?? 0) as num).toDouble(),
            maxPrice:
                ((m['maxPrice'] ?? m['minPrice'] ?? m['price'] ?? 0) as num)
                    .toDouble(),
            isActive: (m['isActive'] as bool?) ?? true,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          );
        }).toList();
      } else {
        final extraGroups = <String, _ExtraMerge>{};
        for (final branch in branches) {
          for (final e in (branch['extras'] as List?) ?? []) {
            final extra = GlobalExtra.fromJson(e as Map<String, dynamic>);
            final key =
                norm(extra.nameAr.isNotEmpty ? extra.nameAr : extra.name);
            final existing = extraGroups[key];
            if (existing == null) {
              extraGroups[key] = _ExtraMerge(extra);
            } else {
              existing.add(extra.price);
            }
          }
        }
        extras = extraGroups.entries
            .map((e) => e.value.toMergedExtra(productId))
            .toList();
      }

      return DisplayProduct(
        id: productId,
        name: p['name'] ?? '',
        nameAr: p['nameAr'] ?? '',
        description: p['description'] as String?,
        // A product's own photo always wins. Its category picture is only a
        // default and is resolved using that product's exact category id.
        imageUrl: ((p['imageUrl'] as String?)?.trim().isNotEmpty ?? false)
            ? (p['imageUrl'] as String).trim()
            : ((p['categoryImageUrl'] as String?)?.trim().isNotEmpty ?? false)
                ? (p['categoryImageUrl'] as String).trim()
                : categoryImageById[p['categoryId'] as String? ?? ''],
        categoryId: p['categoryId'] ?? '',
        categoryName: p['categoryName'] ?? '',
        // The backend keeps web-hidden products on the menu and flags them here,
        // so they render as "غير متاح حالياً" instead of disappearing.
        // Absent on older backends → treat as available.
        isAvailable: p['showOnWeb'] as bool? ?? true,
        productType: productType,
        sizes: sizes,
        extras: extras,
        branchPrices: branches
            .map((b) => BranchPrice(
                  branchId: b['branchId'] ?? '',
                  branchName: b['branchName'] ?? '',
                  price: (b['price'] ?? 0).toDouble(),
                  isAvailable: p['showOnWeb'] as bool? ?? true,
                ))
            .toList(),
        rawData: Map<String, dynamic>.from(p as Map),
      );
    }).toList();

    // ── Product-level dedup guard: merges products that survived backend
    //    normalisation with subtle Unicode differences in nameAr.
    //    The key includes categoryId to match the backend's own merge key
    //    (name__nameAr__categoryId); without it, two genuinely different
    //    products that happen to share a name — "سلطة" under Appetizers and
    //    under Main Dishes — collapsed into one entry on the site.
    final mergedMap = <String, DisplayProduct>{};
    for (final product in parsed) {
      final key = '${product.categoryId}__'
          '${norm(product.nameAr.isNotEmpty ? product.nameAr : product.name)}';
      final existing = mergedMap[key];
      if (existing == null) {
        mergedMap[key] = product;
      } else {
        final seenIds = existing.branchPrices.map((b) => b.branchId).toSet();
        final newBranches = product.branchPrices
            .where((b) => !seenIds.contains(b.branchId))
            .toList();
        if (newBranches.isNotEmpty) {
          mergedMap[key] = existing.copyWith(
            branchPrices: [...existing.branchPrices, ...newBranches],
          );
        }
      }
    }
    final products = mergedMap.values.toList();

    return MenuData(
      products: products,
      categories: (data['categories'] as List?)
              ?.map((c) => Map<String, dynamic>.from(c as Map))
              .toList() ??
          [],
      branches: (data['branches'] as List?)
              ?.map((b) => Map<String, dynamic>.from(b as Map))
              .toList() ??
          [],
    );
  }

  Future<List<AreaInfo>> getAllAreas() async {
    final resp = await _dio.get('/customer/areas/all',
        queryParameters: {
          '_t': DateTime.now().millisecondsSinceEpoch.toString(),
        },
        options: Options(headers: {
          ..._headers,
          'Cache-Control': 'no-cache',
        }));
    final list = resp.data as List? ?? [];
    dev.log('CustomerApiService: got ${list.length} areas');
    return list.map((e) => AreaInfo.fromJson(e)).toList();
  }

  Future<List<BranchSummary>> getAcceptingBranches() async {
    final resp = await _dio.get('/customer/branches/accepting',
        queryParameters: {
          '_t': DateTime.now().millisecondsSinceEpoch.toString(),
        },
        options: Options(headers: {
          ..._headers,
          'Cache-Control': 'no-cache',
        }));
    final list = resp.data as List? ?? [];
    dev.log('CustomerApiService: got ${list.length} branches');
    return list.map((e) => BranchSummary.fromJson(e)).toList();
  }

  Future<AvailabilityResult> checkAvailability(
      String areaId, List<String> productIds) async {
    final resp = await _dio.get('/customer/check-availability',
        queryParameters: {
          'areaId': areaId,
          'productIds': productIds.join(','),
        },
        options: Options(headers: _headers));
    return AvailabilityResult.fromJson(resp.data as Map<String, dynamic>);
  }

  Future<AvailabilityResult> checkBranchAvailability(
      String branchId, List<String> productIds) async {
    final resp = await _dio.get('/customer/check-availability',
        queryParameters: {
          'branchId': branchId,
          'productIds': productIds.join(','),
        },
        options: Options(headers: _headers));
    return AvailabilityResult.fromJson(resp.data as Map<String, dynamic>);
  }

  Future<WebOrder> createWebOrderFromData(Map<String, dynamic> data) async {
    final resp = await _dio.post('/web-orders',
        data: data, options: Options(headers: _headers));
    return WebOrder.fromJson(resp.data as Map<String, dynamic>);
  }

  Future<WebOrder?> getWebOrderStatus(String orderId) async {
    try {
      final resp = await _dio.get('/web-orders/$orderId',
          options: Options(headers: _headers));
      return WebOrder.fromJson(resp.data as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  // ── ApiService interface — auth / restaurant (minimal stubs) ─────────────

  @override
  Future<AuthResponse?> login(String pin,
          {String? username, String? appType}) =>
      throw UnsupportedError('Not supported in customer web');

  @override
  Future<RestaurantInfo?> getRestaurantInfo() => throw UnsupportedError('');

  @override
  Future<WebOrder> createWebOrder(Map<String, dynamic> data) =>
      createWebOrderFromData(data);

  @override
  void setToken(String token) => _token = token;

  @override
  void clearToken() => _token = null;

  @override
  Future<bool> updateRestaurantSettings({required bool acceptingWebOrders}) =>
      throw UnsupportedError('');

  @override
  Future<RestaurantInfo> getRestaurantSettings() async {
    final resp =
        await _dio.get('/public/settings', options: Options(headers: _headers));
    return RestaurantInfo.fromJson(resp.data as Map<String, dynamic>);
  }

  @override
  Future<UpdateWebOrdersResult> updateWebOrdersStatus(bool accepting) =>
      throw UnsupportedError('');

  @override
  Future<List<Map<String, dynamic>>> getBranches() async {
    final detail = await getRestaurantDetail();
    return detail.branches
        .map((b) => {
              'id': b.id,
              'name': b.name,
              'nameAr': b.nameAr,
              'slug': b.slug,
              'acceptingWebOrders': b.acceptingWebOrders,
            })
        .toList();
  }

  // ── Categories ─────────────────────────────────────────────────────────

  @override
  Future<List<Category>> getCategories() => throw UnsupportedError('');
  @override
  Future<Category> getCategory(String id) => throw UnsupportedError('');
  @override
  Future<Category> createCategory(Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<Category> updateCategory(String id, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<bool> deleteCategory(String id) => throw UnsupportedError('');
  @override
  Future<bool> reorderCategories(List<String> orderedIds) =>
      throw UnsupportedError('');

  // ── Products ───────────────────────────────────────────────────────────

  @override
  Future<List<Product>> getProducts() => throw UnsupportedError('');
  @override
  Future<Product> getProduct(String id) => throw UnsupportedError('');
  @override
  Future<bool> createProduct(Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<bool> updateProduct(String id, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<bool> deleteProduct(String id) => throw UnsupportedError('');

  // ── Areas ──────────────────────────────────────────────────────────────

  @override
  Future<List<Area>> getAreas() => throw UnsupportedError('');
  @override
  Future<Area> getArea(String id) => throw UnsupportedError('');
  @override
  Future<Area> createArea(Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<Area> updateArea(String id, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<bool> deleteArea(String id) => throw UnsupportedError('');

  // ── Customers ──────────────────────────────────────────────────────────

  @override
  Future<List<Customer>> getCustomers({String? search}) =>
      throw UnsupportedError('');
  @override
  Future<Customer?> getCustomerByPhone(String phone) =>
      throw UnsupportedError('');
  @override
  Future<Customer?> getCustomer(String id) => throw UnsupportedError('');
  @override
  Future<Customer> findOrCreateCustomer(String phone,
          {String? name, Map<String, dynamic>? address}) =>
      throw UnsupportedError('');
  @override
  Future<List<Order>> getCustomerOrders(String customerId) =>
      throw UnsupportedError('');
  @override
  Future<Customer> updateCustomer(String id, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<Customer> createCustomer(Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<bool> deleteCustomer(String id) => throw UnsupportedError('');
  @override
  Future<CustomerAddress> createCustomerAddress(
          String customerId, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<CustomerAddress> updateCustomerAddress(
          String addressId, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<bool> deleteCustomerAddress(String addressId) =>
      throw UnsupportedError('');
  @override
  Future<CustomerWithAddress?> getCustomerWithAddress(String phone) =>
      throw UnsupportedError('');

  // ── Orders ─────────────────────────────────────────────────────────────

  @override
  Future<Order?> createOrder(Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<Order?> updateOrderStatus(String orderId, String status) =>
      throw UnsupportedError('');
  @override
  Future<List<Order>> getOrders(
          {String? status,
          String? type,
          String? date,
          String? startDate,
          String? endDate,
          String? source,
          int limit = 500}) =>
      throw UnsupportedError('');
  @override
  Future<Order?> acceptOrder(String orderId) => throw UnsupportedError('');
  @override
  Future<Order?> rejectOrder(String orderId, {String? reason}) =>
      throw UnsupportedError('');
  @override
  Future<Order?> updateOrder(String orderId, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<bool> deleteOrder(String orderId) => throw UnsupportedError('');
  @override
  Future<Order?> payOrder(String orderId, String paymentMethod) =>
      throw UnsupportedError('');
  @override
  Future<Order?> markOrderPrinted(String orderId) => throw UnsupportedError('');

  // ── Sessions ───────────────────────────────────────────────────────────

  @override
  Future<CashierSession?> openSession(double openingBalance) =>
      throw UnsupportedError('');
  @override
  Future<CashierSession?> closeSession(String sessionId, double closingBalance,
          {String? notes}) =>
      throw UnsupportedError('');
  @override
  Future<CashierSession?> getCurrentSession() => throw UnsupportedError('');
  @override
  Future<List<CashierSession>> getSessionHistory() =>
      throw UnsupportedError('');

  // ── Users ──────────────────────────────────────────────────────────────

  @override
  Future<User?> createUser(Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<User?> updateUser(String id, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<bool> deleteUser(String id) => throw UnsupportedError('');
  @override
  Future<List<User>> getUsers() => throw UnsupportedError('');
  @override
  Future<List<Map<String, dynamic>>> getCashiersForOffline() =>
      throw UnsupportedError('');
  @override
  Future<bool> resetUserPin(String userId, String newPin) =>
      throw UnsupportedError('');

  // ── Extras ─────────────────────────────────────────────────────────────

  @override
  Future<List<GlobalExtra>> getGlobalExtras() => throw UnsupportedError('');
  @override
  Future<GlobalExtra> createGlobalExtra(
          {required String name,
          required String nameAr,
          required double price,
          String? description}) =>
      throw UnsupportedError('');
  @override
  Future<GlobalExtra> updateGlobalExtra(
          {required String id,
          String? name,
          String? nameAr,
          double? price,
          bool? isActive}) =>
      throw UnsupportedError('');
  @override
  Future<void> deleteGlobalExtra(String id) => throw UnsupportedError('');

  // ── Sync ───────────────────────────────────────────────────────────────

  @override
  Future<SyncResult> syncOfflineOrders(List<Map<String, dynamic>> orders) =>
      throw UnsupportedError('');

  // ── Drivers ────────────────────────────────────────────────────────────

  @override
  Future<List<Driver>> getDrivers({bool? isActive}) =>
      throw UnsupportedError('');
  @override
  Future<Driver> createDriver(String name, String phone) =>
      throw UnsupportedError('');
  @override
  Future<Driver> updateDriver(String id,
          {String? name, String? phone, bool? isActive}) =>
      throw UnsupportedError('');
  @override
  Future<bool> deleteDriver(String id) => throw UnsupportedError('');
  @override
  Future<List<DriverDelivery>> getDriverDeliveries(String driverId,
          {String? from, String? to}) =>
      throw UnsupportedError('');

  // ── Misc order ops ─────────────────────────────────────────────────────

  @override
  Future<Map<String, List<Order>>> getUnpaidOrders({String? type}) =>
      throw UnsupportedError('');
  @override
  Future<Order?> assignDriver(String orderId, String driverId) =>
      throw UnsupportedError('');
  @override
  Future<Order?> collectCash(String orderId) => throw UnsupportedError('');
  @override
  Future<bool> markCashCollected(String orderId) => throw UnsupportedError('');
  @override
  Future<Order?> markOrderPaid(String orderId, {String? paymentMethod}) =>
      throw UnsupportedError('');

  // ── Reports ────────────────────────────────────────────────────────────

  @override
  Future<Map<String, dynamic>> getDailyReport({String? date}) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>> getMonthlyReport({int? year, int? month}) =>
      throw UnsupportedError('');
  @override
  Future<List<Map<String, dynamic>>> getProductReport(
          {String? startDate, String? endDate}) =>
      throw UnsupportedError('');
  @override
  Future<List<Map<String, dynamic>>> getEmployeeReport(
          {String? startDate, String? endDate}) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>> getDashboardReport(
          {String? startDate, String? endDate}) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>> getCustomersReport(
          {String? startDate, String? endDate, int? limit}) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>> getAreasReport(
          {String? startDate, String? endDate}) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>> getExportReport(String type,
          {String? startDate, String? endDate, String? format}) =>
      throw UnsupportedError('');

  // ── Branch-scoped areas ────────────────────────────────────────────────

  @override
  Future<List<Area>> getBranchAreas(String branchId) =>
      throw UnsupportedError('');
  @override
  Future<Area> createBranchArea(String branchId, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<Area> updateBranchArea(
          String branchId, String areaId, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>> deleteBranchArea(
          String branchId, String areaId) =>
      throw UnsupportedError('');

  // ── Branch-scoped drivers ─────────────────────────────────────────────

  @override
  Future<List<Driver>> getBranchDrivers(String branchId, {bool? isActive}) =>
      throw UnsupportedError('');
  @override
  Future<Driver> createBranchDriver(
          String branchId, String name, String phone) =>
      throw UnsupportedError('');
  @override
  Future<Driver> updateBranchDriver(String branchId, String driverId,
          {String? name, String? phone, bool? isActive}) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>> deleteBranchDriver(
          String branchId, String driverId) =>
      throw UnsupportedError('');

  // ── Branch-scoped categories ──────────────────────────────────────────

  @override
  Future<List<Category>> getBranchCategories(String branchId) =>
      throw UnsupportedError('');
  @override
  Future<Category> createBranchCategory(
          String branchId, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<Category> updateBranchCategory(
          String branchId, String categoryId, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>> deleteBranchCategory(
          String branchId, String categoryId) =>
      throw UnsupportedError('');

  // ── Branch-scoped products ────────────────────────────────────────────

  @override
  Future<List<Product>> getBranchProducts(String branchId) =>
      throw UnsupportedError('');
  @override
  Future<bool> createBranchProduct(
          String branchId, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<bool> updateBranchProduct(
          String branchId, String productId, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>> deleteBranchProduct(
          String branchId, String productId) =>
      throw UnsupportedError('');

  // ── Branch-scoped customers ───────────────────────────────────────────

  @override
  Future<List<Customer>> getBranchCustomers(String branchId,
          {String? search}) =>
      throw UnsupportedError('');
  @override
  Future<Customer> createBranchCustomer(
          String branchId, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<Customer> updateBranchCustomer(
          String branchId, String customerId, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>> deleteBranchCustomer(
          String branchId, String customerId) =>
      throw UnsupportedError('');
  @override
  Future<List<Order>> getBranchCustomerOrders(
          String branchId, String customerId) =>
      throw UnsupportedError('');

  // ── Branch-scoped extras ─────────────────────────────────────────────

  @override
  Future<List<GlobalExtra>> getBranchExtras(String branchId) =>
      throw UnsupportedError('');
  @override
  Future<GlobalExtra> createBranchExtra(
          String branchId, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<GlobalExtra> updateBranchExtra(
          String branchId, String extraId, Map<String, dynamic> data) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>> deleteBranchExtra(
          String branchId, String extraId) =>
      throw UnsupportedError('');

  // ── Force delete stubs ────────────────────────────────────────────────

  @override
  Future<Map<String, dynamic>> forceDeleteBranchProduct(
          String branchId, String productId) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>> forceDeleteBranchCategory(
          String branchId, String categoryId) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>> forceDeleteBranchExtra(
          String branchId, String extraId) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>> forceDeleteBranchCustomer(
          String branchId, String customerId) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>> forceDeleteBranchDriver(
          String branchId, String driverId) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>> forceDeleteBranchArea(
          String branchId, String areaId) =>
      throw UnsupportedError('');

  // ── Logo ──────────────────────────────────────────────────────────────

  @override
  Future<bool> uploadLogo(String base64DataUri) => throw UnsupportedError('');
  @override
  Future<bool> uploadLogoUrl(String imageUrl) => throw UnsupportedError('');
  @override
  Future<bool> deleteLogo() => throw UnsupportedError('');
  @override
  Future<bool> updateRestaurantNameAndPhones(
          {String? nameAr,
          String? nameEn,
          String? phoneNumbers,
          String? slug,
          bool? announcementEnabled,
          String? announcementText,
          String? announcementDirection}) =>
      throw UnsupportedError('');
  @override
  Future<Map<String, dynamic>?> getTimeSettings() => throw UnsupportedError('');
  @override
  Future<bool> updateTimeSettings(Map<String, dynamic> data) =>
      throw UnsupportedError('');

  // ── Offers ──────────────────────────────────────────────────────────────

  @override
  Future<List<Offer>> getOffers() => throw UnsupportedError('');

  @override
  Future<Offer?> createOffer(Map<String, dynamic> offerData) =>
      throw UnsupportedError('');

  @override
  Future<Offer?> updateOffer(String id, Map<String, dynamic> offerData) =>
      throw UnsupportedError('');

  @override
  Future<bool> deleteOffer(String id) => throw UnsupportedError('');

  @override
  Future<Offer?> toggleOffer(String id) => throw UnsupportedError('');

  Future<List<Slide>> getSlides() async {
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getApiUrl()}/public/slides'),
      );
      if (response.statusCode == 200) {
        return (jsonDecode(response.body) as List)
            .map((s) => Slide.fromJson(s))
            .toList();
      }
    } catch (e) {
      Log.w('CustomerApi', 'toggleOffer failed', e);
    }
    return [];
  }

  @override
  Future<List<Offer>> getCustomerOffers() async {
    try {
      final response = await http.get(
        Uri.parse('${UrlHelper.getApiUrl()}/customer/offers'),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return (data['offers'] as List).map((o) => Offer.fromJson(o)).toList();
      }
    } catch (e) {
      Log.w('CustomerApi', 'toggleOffer failed', e);
    }
    return [];
  }
}

// ── Merge helpers (file-private) ─────────────────────────────────────────────

/// Accumulates prices for a single size name across multiple branches so we
/// can produce one [ProductSize] with [price] = min and [maxPrice] = max.
class _SizeMerge {
  final ProductSize _canonical;
  double _min;
  double _max;

  _SizeMerge(ProductSize size)
      : _canonical = size,
        _min = size.price,
        _max = size.price;

  void add(double price) {
    if (price < _min) _min = price;
    if (price > _max) _max = price;
  }

  ProductSize toMergedSize(String productId) {
    final normKey =
        _canonical.nameAr.isNotEmpty ? _canonical.nameAr : _canonical.name;
    return ProductSize(
      id: '${productId}_size_$normKey',
      productId: productId,
      name: _canonical.name,
      nameAr: _canonical.nameAr,
      price: _min,
      maxPrice: _max,
      isAvailable: _canonical.isAvailable,
    );
  }
}

/// Accumulates prices for a single extra name across multiple branches.
class _ExtraMerge {
  final GlobalExtra _canonical;
  double _min;
  double _max;

  _ExtraMerge(GlobalExtra extra)
      : _canonical = extra,
        _min = extra.price,
        _max = extra.price;

  void add(double price) {
    if (price < _min) _min = price;
    if (price > _max) _max = price;
  }

  GlobalExtra toMergedExtra(String productId) {
    final normKey =
        _canonical.nameAr.isNotEmpty ? _canonical.nameAr : _canonical.name;
    return GlobalExtra(
      id: '${productId}_extra_$normKey',
      name: _canonical.name,
      nameAr: _canonical.nameAr,
      price: _min,
      maxPrice: _max,
      isActive: _canonical.isActive,
      createdAt: _canonical.createdAt,
      updatedAt: _canonical.updatedAt,
    );
  }
}

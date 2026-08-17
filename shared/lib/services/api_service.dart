import 'package:quickserve_shared/models/driver_model.dart';
import 'package:quickserve_shared/models/models.dart';

class AuthResponse {
  final String token;
  final User user;
  final String? apiKey;

  AuthResponse({required this.token, required this.user, this.apiKey});

  factory AuthResponse.fromJson(Map<String, dynamic> json) {
    return AuthResponse(
      token: json['token'] ?? '',
      user: User.fromJson(json['user'] ?? {}),
      apiKey: (json['restaurant'] as Map<String, dynamic>?)
                  ?.containsKey('apiKey') ==
              true
          ? (json['restaurant'] as Map<String, dynamic>)['apiKey'] as String?
          : null,
    );
  }
}

class SyncResult {
  final int syncedCount;
  final int failedCount;
  final List<Map<String, dynamic>> results;

  SyncResult({
    required this.syncedCount,
    required this.failedCount,
    this.results = const [],
  });

  factory SyncResult.fromJson(Map<String, dynamic> json) {
    return SyncResult(
      syncedCount: json['syncedCount'] ?? 0,
      failedCount: json['failedCount'] ?? 0,
      results: (json['results'] as List?)
              ?.map((e) => Map<String, dynamic>.from(e))
              .toList() ??
          [],
    );
  }
}

class ReportData {
  final String type;
  final Map<String, dynamic> data;
  final DateTime generatedAt;

  ReportData({
    required this.type,
    required this.data,
    required this.generatedAt,
  });
}

class UpdateWebOrdersResult {
  final bool success;
  final bool acceptingWebOrders;
  final String? restaurantId;

  UpdateWebOrdersResult({
    required this.success,
    this.acceptingWebOrders = true,
    this.restaurantId,
  });

  factory UpdateWebOrdersResult.fromJson(Map<String, dynamic> json) {
    final awo = json['acceptingWebOrders'];
    return UpdateWebOrdersResult(
      success: awo != null,
      acceptingWebOrders: awo == true,
      restaurantId: json['restaurantId'],
    );
  }
}

class RestaurantInfo {
  final String id;
  final String name;
  final String? nameAr;
  final String? nameEn;
  final String? slug;
  final bool isActive;
  final bool acceptingWebOrders;
  final String? logoUrl;
  final String? phoneNumbers; // JSON array string e.g. '["010...","011..."]'
  final bool announcementEnabled;
  final String? announcementText;
  final String announcementDirection;

  RestaurantInfo({
    required this.id,
    required this.name,
    this.nameAr,
    this.nameEn,
    this.slug,
    this.isActive = true,
    this.acceptingWebOrders = true,
    this.logoUrl,
    this.phoneNumbers,
    this.announcementEnabled = false,
    this.announcementText,
    this.announcementDirection = 'rtl',
  });

  factory RestaurantInfo.fromJson(Map<String, dynamic> json) {
    return RestaurantInfo(
      id: json['id'] ?? '',
      name: json['name'] ?? '',
      nameAr: json['nameAr'],
      nameEn: json['nameEn'],
      slug: json['slug'],
      isActive: json['isActive'] ?? true,
      acceptingWebOrders: json['acceptingWebOrders'] ?? true,
      logoUrl: json['logoUrl'],
      phoneNumbers: json['phoneNumbers'],
      announcementEnabled: json['announcementEnabled'] == true,
      announcementText: json['announcementText'],
      announcementDirection:
          json['announcementDirection'] == 'ltr' ? 'ltr' : 'rtl',
    );
  }

  String get displayName => nameAr?.isNotEmpty == true
      ? nameAr!
      : (nameEn?.isNotEmpty == true ? nameEn! : name);
}

abstract class ApiService {
  Future<AuthResponse?> login(String pin, {String? username, String? appType});
  Future<RestaurantInfo?> getRestaurantInfo();
  Future<WebOrder> createWebOrder(Map<String, dynamic> data);
  Future<bool> updateRestaurantSettings({required bool acceptingWebOrders});
  Future<RestaurantInfo> getRestaurantSettings();
  Future<UpdateWebOrdersResult> updateWebOrdersStatus(bool accepting);
  Future<List<Map<String, dynamic>>> getBranches();
  Future<bool> uploadLogo(String base64DataUri);
  Future<bool> uploadLogoUrl(String imageUrl);
  Future<bool> deleteLogo();
  Future<bool> updateRestaurantNameAndPhones(
      {String? nameAr,
      String? nameEn,
      String? phoneNumbers,
      String? slug,
      bool? announcementEnabled,
      String? announcementText,
      String? announcementDirection});
  Future<Map<String, dynamic>?> getTimeSettings();
  Future<bool> updateTimeSettings(Map<String, dynamic> data);
  void setToken(String token);
  void clearToken();
  String? get token;

  Future<List<Category>> getCategories();
  Future<Category> getCategory(String id);
  Future<Category> createCategory(Map<String, dynamic> data);
  Future<Category> updateCategory(String id, Map<String, dynamic> data);
  Future<bool> deleteCategory(String id);
  Future<bool> reorderCategories(List<String> orderedIds);

  Future<List<Product>> getProducts();
  Future<Product> getProduct(String id);
  Future<bool> createProduct(Map<String, dynamic> data);
  Future<bool> updateProduct(String id, Map<String, dynamic> data);
  Future<bool> deleteProduct(String id);

  Future<List<Area>> getAreas();
  Future<Area> getArea(String id);
  Future<Area> createArea(Map<String, dynamic> data);
  Future<Area> updateArea(String id, Map<String, dynamic> data);
  Future<bool> deleteArea(String id);

  Future<List<Customer>> getCustomers({String? search});
  Future<Customer?> getCustomerByPhone(String phone);
  Future<Customer?> getCustomer(String id);
  Future<Customer> findOrCreateCustomer(String phone,
      {String? name, Map<String, dynamic>? address});
  Future<List<Order>> getCustomerOrders(String customerId);
  Future<Customer> updateCustomer(String id, Map<String, dynamic> data);
  Future<Customer> createCustomer(Map<String, dynamic> data);
  Future<bool> deleteCustomer(String id);

  Future<CustomerAddress> createCustomerAddress(
      String customerId, Map<String, dynamic> data);
  Future<CustomerAddress> updateCustomerAddress(
      String addressId, Map<String, dynamic> data);
  Future<bool> deleteCustomerAddress(String addressId);
  Future<CustomerWithAddress?> getCustomerWithAddress(String phone);

  Future<Order?> createOrder(Map<String, dynamic> data);
  Future<Order?> updateOrderStatus(String orderId, String status);
  Future<List<Order>> getOrders(
      {String? status,
      String? type,
      String? date,
      String? startDate,
      String? endDate,
      String? source,
      int limit = 500});
  Future<Order?> acceptOrder(String orderId);
  Future<Order?> rejectOrder(String orderId, {String? reason});
  Future<Order?> updateOrder(String orderId, Map<String, dynamic> data);
  Future<bool> deleteOrder(String orderId);
  Future<Order?> payOrder(String orderId, String paymentMethod);
  Future<Order?> markOrderPrinted(String orderId);

  Future<CashierSession?> openSession(double openingBalance);
  Future<CashierSession?> closeSession(String sessionId, double closingBalance,
      {String? notes});
  Future<CashierSession?> getCurrentSession();
  Future<List<CashierSession>> getSessionHistory();

  Future<User?> createUser(Map<String, dynamic> data);
  Future<User?> updateUser(String id, Map<String, dynamic> data);
  Future<bool> deleteUser(String id);
  Future<List<User>> getUsers();
  Future<List<Map<String, dynamic>>> getCashiersForOffline();
  Future<bool> resetUserPin(String userId, String newPin);

  Future<List<GlobalExtra>> getGlobalExtras();
  Future<GlobalExtra> createGlobalExtra(
      {required String name,
      required String nameAr,
      required double price,
      String? description});
  Future<GlobalExtra> updateGlobalExtra(
      {required String id,
      String? name,
      String? nameAr,
      double? price,
      bool? isActive});
  Future<void> deleteGlobalExtra(String id);

  Future<SyncResult> syncOfflineOrders(List<Map<String, dynamic>> orders);

  // Driver management
  Future<List<Driver>> getDrivers({bool? isActive});
  Future<Driver> createDriver(String name, String phone);
  Future<Driver> updateDriver(String id,
      {String? name, String? phone, bool? isActive});
  Future<bool> deleteDriver(String id);
  Future<List<DriverDelivery>> getDriverDeliveries(String driverId,
      {String? from, String? to});

  // Unpaid orders
  Future<Map<String, List<Order>>> getUnpaidOrders({String? type});
  Future<Order?> assignDriver(String orderId, String driverId);
  Future<Order?> collectCash(String orderId);
  Future<bool> markCashCollected(String orderId);
  Future<Order?> markOrderPaid(String orderId, {String? paymentMethod});

  Future<Map<String, dynamic>> getDailyReport({String? date});
  Future<Map<String, dynamic>> getMonthlyReport({int? year, int? month});
  Future<List<Map<String, dynamic>>> getProductReport(
      {String? startDate, String? endDate});
  Future<List<Map<String, dynamic>>> getEmployeeReport(
      {String? startDate, String? endDate});

  // Advanced reports
  Future<Map<String, dynamic>> getDashboardReport(
      {String? startDate, String? endDate});
  Future<Map<String, dynamic>> getCustomersReport(
      {String? startDate, String? endDate, int? limit});
  Future<Map<String, dynamic>> getAreasReport(
      {String? startDate, String? endDate});
  Future<Map<String, dynamic>> getExportReport(String type,
      {String? startDate, String? endDate, String? format});

  // Branch-scoped areas (URL: /api/branches/:branchId/areas)
  Future<List<Area>> getBranchAreas(String branchId);
  Future<Area> createBranchArea(String branchId, Map<String, dynamic> data);
  Future<Area> updateBranchArea(
      String branchId, String areaId, Map<String, dynamic> data);
  Future<Map<String, dynamic>> deleteBranchArea(String branchId, String areaId);

  // Branch-scoped drivers
  Future<List<Driver>> getBranchDrivers(String branchId, {bool? isActive});
  Future<Driver> createBranchDriver(String branchId, String name, String phone);
  Future<Driver> updateBranchDriver(String branchId, String driverId,
      {String? name, String? phone, bool? isActive});
  Future<Map<String, dynamic>> deleteBranchDriver(
      String branchId, String driverId);

  // Branch-scoped categories
  Future<List<Category>> getBranchCategories(String branchId);
  Future<Category> createBranchCategory(
      String branchId, Map<String, dynamic> data);
  Future<Category> updateBranchCategory(
      String branchId, String categoryId, Map<String, dynamic> data);
  Future<Map<String, dynamic>> deleteBranchCategory(
      String branchId, String categoryId);

  // Branch-scoped products
  Future<List<Product>> getBranchProducts(String branchId);
  Future<bool> createBranchProduct(String branchId, Map<String, dynamic> data);
  Future<bool> updateBranchProduct(
      String branchId, String productId, Map<String, dynamic> data);
  Future<Map<String, dynamic>> deleteBranchProduct(
      String branchId, String productId);

  // Branch-scoped customers
  Future<List<Customer>> getBranchCustomers(String branchId, {String? search});
  Future<Customer> createBranchCustomer(
      String branchId, Map<String, dynamic> data);
  Future<Customer> updateBranchCustomer(
      String branchId, String customerId, Map<String, dynamic> data);
  Future<Map<String, dynamic>> deleteBranchCustomer(
      String branchId, String customerId);
  Future<List<Order>> getBranchCustomerOrders(
      String branchId, String customerId);

  // Branch-scoped extras
  Future<List<GlobalExtra>> getBranchExtras(String branchId);
  Future<GlobalExtra> createBranchExtra(
      String branchId, Map<String, dynamic> data);
  Future<GlobalExtra> updateBranchExtra(
      String branchId, String extraId, Map<String, dynamic> data);
  Future<Map<String, dynamic>> deleteBranchExtra(
      String branchId, String extraId);

  // Force delete (permanent — clears FK refs, preserves denormalized order data)
  Future<Map<String, dynamic>> forceDeleteBranchProduct(
      String branchId, String productId);
  Future<Map<String, dynamic>> forceDeleteBranchCategory(
      String branchId, String categoryId);
  Future<Map<String, dynamic>> forceDeleteBranchExtra(
      String branchId, String extraId);
  Future<Map<String, dynamic>> forceDeleteBranchCustomer(
      String branchId, String customerId);
  Future<Map<String, dynamic>> forceDeleteBranchDriver(
      String branchId, String driverId);
  Future<Map<String, dynamic>> forceDeleteBranchArea(
      String branchId, String areaId);

  // Offers
  Future<List<Offer>> getOffers();
  Future<Offer?> createOffer(Map<String, dynamic> offerData);
  Future<Offer?> updateOffer(String id, Map<String, dynamic> offerData);
  Future<bool> deleteOffer(String id);
  Future<Offer?> toggleOffer(String id);
  Future<List<Offer>> getCustomerOffers();
}

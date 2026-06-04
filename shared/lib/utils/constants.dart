import 'url_helper.dart';

class ApiConstants {
  // Origin-aware: on the web these resolve to the page's own origin (the
  // backend serves the web build), so HTTP + Socket.IO are same-origin and
  // work on any host/port. On desktop they fall back to localhost:5000.
  static String get baseUrl => UrlHelper.getApiUrl();
  static String get socketUrl => UrlHelper.getBaseUrl();
  static String get posBaseUrl => UrlHelper.getPosApiUrl();
}

class AppConfig {
  // Each restaurant installation has its own ID
  // Get this from the developer dashboard after creating a restaurant
  static const String restaurantId = '';
}

class AppConstants {
  static const String appName = 'Restorant Smart';
  static const String currencySymbol = 'ج.م';
  static const double taxPercentage = 0.0;

  static const int defaultPrepTime = 15;
  static const int defaultDeliveryTime = 30;

  static const List<String> orderTypes = [
    'DELIVERY',
    'PICKUP_PAID',
    'PICKUP_UNPAID'
  ];
  static const List<String> orderStatuses = [
    'NEW',
    'ACCEPTED',
    'PREPARING',
    'READY',
    'COMPLETED',
    'CANCELLED'
  ];
  static const List<String> paymentMethods = ['CASH', 'CARD'];

  static const int maxExtraQuantity = 5;
  static const int maxOrderItemQuantity = 99;

  static const String hallOrderCustomerName = 'اوردر صاله';
}

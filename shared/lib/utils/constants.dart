class ApiConstants {
  static const String baseUrl = 'http://localhost:5000/api';
  static const String socketUrl = 'http://localhost:5000';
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

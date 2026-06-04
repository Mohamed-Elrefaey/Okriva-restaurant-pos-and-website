import 'package:flutter/foundation.dart';

class UrlHelper {
  static String _storedSlug = '';

  static String getRestaurantSlug() {
    if (_storedSlug.isNotEmpty) return _storedSlug;
    if (kIsWeb) {
      final uri = Uri.base;
      final pathSegments = uri.pathSegments;
      if (pathSegments.isNotEmpty) {
        return pathSegments.first;
      }
    }
    return 'quickserve-restaurant';
  }

  static void setRestaurantSlug(String slug) {
    _storedSlug = slug;
  }

  static String getBaseUrl() {
    return 'http://localhost:5000';
  }

  static String getApiUrl() {
    return '${getBaseUrl()}/api';
  }
}

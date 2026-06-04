class UrlHelper {
  static String getBaseUrl() {
    return 'http://localhost:5000';
  }

  static String getApiUrl() {
    return '${getBaseUrl()}/api';
  }
}

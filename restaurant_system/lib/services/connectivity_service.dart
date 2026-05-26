import 'package:http/http.dart' as http;
import 'package:quickserve_shared/utils/url_helper.dart';

class ConnectivityService {
  static Future<bool> isOnline() async {
    try {
      final response = await http
          .get(Uri.parse('${UrlHelper.getBaseUrl()}/health'))
          .timeout(const Duration(seconds: 3));
      return response.statusCode < 500;
    } catch (_) {
      return false;
    }
  }
}

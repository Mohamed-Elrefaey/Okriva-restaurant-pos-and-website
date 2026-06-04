import 'package:flutter/foundation.dart' show kIsWeb;

/// Resolves the backend base URL for HTTP + Socket.IO.
///
/// Resolution order:
///   1. `--dart-define=SERVER_URL=...` — explicit override, used when running
///      `flutter run` in dev (random port) against a backend on a fixed port.
///   2. Web (release): the origin the page was served from. The backend serves
///      the customer web build, so the API lives on the SAME origin — no CORS,
///      and it works on any host/port (localhost, LAN IP, domain) automatically.
///   3. Desktop POS / fallback: `http://localhost:5000`.
class UrlHelper {
  static const String _serverUrlEnv =
      String.fromEnvironment('SERVER_URL', defaultValue: '');

  static String getBaseUrl() {
    // 1. Explicit override (dev: flutter run on a random port).
    if (_serverUrlEnv.isNotEmpty) return _stripTrailingSlash(_serverUrlEnv);

    // 2. On the web the app is served by the backend itself, so use the origin
    //    the page was loaded from (same-origin → no CORS, any host/port).
    if (kIsWeb) {
      final origin = Uri.base.origin;
      if (origin.isNotEmpty && origin.startsWith('http')) return origin;
    }

    // 3. Desktop POS default.
    return 'http://localhost:5000';
  }

  static String getApiUrl() => '${getBaseUrl()}/api';

  static String getPosApiUrl() => '${getBaseUrl()}/api/pos';

  static String _stripTrailingSlash(String url) =>
      url.endsWith('/') ? url.substring(0, url.length - 1) : url;
}

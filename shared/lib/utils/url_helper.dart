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

  /// Backend port — kept in one place so the dev-mode redirect below can
  /// recognise it and route off-port pages back to it.
  static const int _backendPort = 5000;

  /// Runtime override set on app startup from the saved LAN server URL
  /// (entered by the operator on the Server Setup screen).
  static String? _override;

  /// Stores the LAN server URL chosen in the setup screen.
  /// Call this once at startup after reading from SQLite preferences.
  static void setOverride(String url) {
    _override = url.isNotEmpty ? _stripTrailingSlash(url) : null;
  }

  static String getBaseUrl() {
    // 0. Operator-configured LAN URL (persisted in SQLite preferences).
    if (_override != null && _override!.isNotEmpty) return _override!;

    // 1. Explicit override (dev: flutter run on a random port).
    if (_serverUrlEnv.isNotEmpty) return _stripTrailingSlash(_serverUrlEnv);

    // 2. On the web the app is normally served by the backend on the same
    //    origin. But when the developer runs `flutter run` (or `flutter run -d
    //    chrome`), Flutter binds a random dev port (52709, 65133, …) and the
    //    backend is still on :5000. Same-origin in that case would send API
    //    calls to the Flutter dev server which has no /api routes — every call
    //    fails and the menu shows "حدث خطأ في تحميل القائمة".
    //    Resolve: keep the page's host but rewrite the port to the backend's
    //    when they differ. CORS is open for all localhost/127.0.0.1 ports so
    //    the cross-origin call still succeeds.
    if (kIsWeb) {
      final base = Uri.base;
      if (base.scheme.startsWith('http')) {
        final host = base.host.isEmpty ? 'localhost' : base.host;
        final port = base.hasPort ? base.port : (base.scheme == 'https' ? 443 : 80);
        // If the page is already on the backend port (production: backend
        // serves the web build same-origin) just reuse the origin.
        if (port == _backendPort) return base.origin;
        // Otherwise route API calls to the backend on the same host.
        // Use http (not https) — the dev backend is plain HTTP.
        return 'http://$host:$_backendPort';
      }
    }

    // 3. Desktop POS default.
    return 'http://localhost:$_backendPort';
  }

  static String getApiUrl() => '${getBaseUrl()}/api';

  static String getPosApiUrl() => '${getBaseUrl()}/api/pos';

  static String getAdminApiUrl() => '${getBaseUrl()}/api/admin';

  /// Converts a stored image URL for local display on the desktop POS.
  ///
  /// The POS and the backend server run on the same machine, so any external
  /// or LAN IP address in a stored image URL (e.g. `http://12.226.1.29:5000/…`)
  /// is replaced with `localhost` to avoid network-routing timeouts / semaphore
  /// errors that occur when Windows tries to reach the public IP from the same
  /// host it is running on.
  ///
  /// On the web the URL is returned unchanged — the browser handles routing.
  static String toLocalImageUrl(String url) {
    if (url.isEmpty) return url;
    if (kIsWeb) return url; // web: let the browser resolve normally
    // Replace http://<any IPv4>:<port>/ with http://localhost:<port>/
    return url.replaceFirstMapped(
      RegExp(r'http://(\d+\.\d+\.\d+\.\d+):(\d+)/'),
      (m) => 'http://localhost:${m.group(2)}/',
    );
  }

  /// Returns an image URL that is loadable in the current context.
  ///
  /// • Web: replaces `localhost` / `127.0.0.1` with the server's LAN base URL
  ///   so mobile browsers (where localhost = the phone itself) can reach images.
  /// • Desktop POS: delegates to [toLocalImageUrl] (LAN IP → localhost).
  static String fixImageUrl(String? url) {
    if (url == null || url.isEmpty) return '';
    if (!kIsWeb) return toLocalImageUrl(url);
    if (url.contains('localhost') || url.contains('127.0.0.1')) {
      final base = getBaseUrl();
      return url.replaceFirstMapped(
        RegExp(r'https?://(localhost|127\.0\.0\.1)(:\d+)?'),
        (_) => base,
      );
    }
    return url;
  }

  static String _stripTrailingSlash(String url) =>
      url.endsWith('/') ? url.substring(0, url.length - 1) : url;
}

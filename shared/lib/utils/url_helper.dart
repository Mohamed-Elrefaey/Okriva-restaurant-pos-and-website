import 'package:flutter/foundation.dart' show kIsWeb;

/// Resolves the backend base URL for HTTP + Socket.IO.
///
/// Resolution order:
///   1. Operator-configured URL (persisted in SQLite preferences).
///   2. `--dart-define=SERVER_URL=...` — explicit override, used when running
///      `flutter run` in dev against a local backend.
///   3. Production: the backend is hosted on Railway. Both the customer web
///      build and the desktop POS talk to it over HTTPS.
class UrlHelper {
  static const String _serverUrlEnv =
      String.fromEnvironment('SERVER_URL', defaultValue: '');

  /// Production backend, deployed on Railway. Used as the default base URL for
  /// both the customer web build and the desktop POS unless overridden above.
  static const String _productionUrl = 'https://qasr-elsham.up.railway.app';

  /// Runtime override set on app startup from the saved LAN server URL
  /// (entered by the operator on the Server Setup screen).
  static String? _override;

  /// The hosted production backend URL — exposed for UI defaults.
  static String get productionUrl => _productionUrl;

  /// True if [url] points at localhost / 127.0.0.1 / a bare LAN IPv4 — i.e. an
  /// old local-network server that should no longer be used now that the
  /// backend is hosted remotely on Railway.
  static bool isLocalUrl(String url) {
    final u = url.toLowerCase();
    if (u.contains('localhost') || u.contains('127.0.0.1')) return true;
    return RegExp(r'^https?://(\d{1,3}\.){3}\d{1,3}').hasMatch(u);
  }

  /// Stores a custom server URL chosen in the setup screen.
  /// Call this once at startup after reading from SQLite preferences.
  ///
  /// Stale local URLs (localhost / LAN IP) are ignored so the app falls back to
  /// the hosted [productionUrl] — this auto-heals installs that previously saved
  /// a LAN address before the backend moved to Railway.
  static void setOverride(String url) {
    final clean = _stripTrailingSlash(url);
    _override = (clean.isNotEmpty && !isLocalUrl(clean)) ? clean : null;
  }

  static String getBaseUrl() {
    // 0. Operator-configured URL (persisted in SQLite preferences).
    if (_override != null && _override!.isNotEmpty) return _override!;

    // 1. Explicit override (dev: `flutter run` against a local backend).
    if (_serverUrlEnv.isNotEmpty) return _stripTrailingSlash(_serverUrlEnv);

    // 2. Production: backend hosted on Railway (web + desktop, over HTTPS).
    return _productionUrl;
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

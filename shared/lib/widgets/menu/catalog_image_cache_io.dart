import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../utils/log.dart';
import '../../utils/url_helper.dart';

/// On-disk store for catalog images, shared by the image widget and the
/// prefetch that runs after a catalog sync.
///
/// Images are addressed by a caller-supplied key (`product_<id>` or
/// `category_<id>`) rather than by URL, so a product that falls back to its
/// category's picture reuses the one copy instead of storing its own.
class CatalogImageCache {
  CatalogImageCache._();

  static Directory? _folder;

  static String _safeKey(String key) =>
      key.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

  static Future<Directory> _dir() async {
    final cached = _folder;
    if (cached != null) return cached;
    final base = await getApplicationSupportDirectory();
    final folder = Directory(p.join(base.path, 'catalog_images'));
    if (!await folder.exists()) await folder.create(recursive: true);
    _folder = folder;
    return folder;
  }

  /// The stored file for [key], downloading it if this machine does not have
  /// it yet. Returns null when there is nothing to show — no URL, no stored
  /// copy, and no way to fetch one.
  static Future<File?> fileFor(String key, String imageUrl) async {
    if (imageUrl.trim().isEmpty) return null;
    try {
      final folder = await _dir();
      final file = File(p.join(folder.path, '${_safeKey(key)}.img'));
      if (await file.exists() && await file.length() > 0) return file;
      // A miss is worth recording: it is the difference between "the image is
      // not on this machine" and "it is here but something failed to read it",
      // which is exactly what could not be told apart from the outside.
      Log.i('CatalogImages', 'cache miss for $key — fetching');
      return await _download(file, imageUrl);
    } catch (e) {
      Log.w('CatalogImages', 'fileFor($key) failed', e);
      return null;
    }
  }

  /// Fetch and store one image. Separate from [fileFor] so the prefetch can
  /// skip anything already on disk without touching the network at all.
  static Future<File?> _download(File file, String imageUrl) async {
    try {
      final request = await HttpClient()
          .getUrl(Uri.parse(UrlHelper.fixImageUrl(imageUrl)));
      final response = await request.close();
      if (response.statusCode != 200) {
        // Logged rather than swallowed: a silent catch here is why a missing
        // image looked identical to a product that simply has none.
        Log.w('CatalogImages',
            'download failed: HTTP ${response.statusCode} for $imageUrl');
        return null;
      }
      final bytes = await consolidateHttpClientResponseBytes(response);
      if (bytes.isEmpty) {
        Log.w('CatalogImages', 'download returned no bytes for $imageUrl');
        return null;
      }
      await file.writeAsBytes(bytes, flush: true);
      return file;
    } catch (e) {
      Log.w('CatalogImages', 'download error for $imageUrl', e);
      return null;
    }
  }

  /// Download every catalog image this machine is missing.
  ///
  /// Without this an image only ever arrived because someone scrolled its tile
  /// into view while online — so the first time the till was used offline, any
  /// product never looked at was blank. [entries] maps cache key to URL.
  static Future<int> prefetch(Map<String, String> entries) async {
    if (entries.isEmpty) return 0;
    var fetched = 0;
    try {
      final folder = await _dir();
      Log.i('CatalogImages',
          'prefetch: checking ${entries.length} image(s) in ${folder.path}');
      for (final entry in entries.entries) {
        final url = entry.value.trim();
        if (url.isEmpty) continue;
        final file = File(p.join(folder.path, '${_safeKey(entry.key)}.img'));
        if (await file.exists() && await file.length() > 0) continue;
        if (await _download(file, url) != null) fetched++;
        // Yield between downloads so a large catalog cannot hold the frame.
        await Future<void>.delayed(Duration.zero);
      }
    } catch (e) {
      Log.w('CatalogImages', 'prefetch failed', e);
    }
    if (fetched > 0) {
      Log.i('CatalogImages', 'prefetched $fetched image(s) for offline use');
    }
    return fetched;
  }
}

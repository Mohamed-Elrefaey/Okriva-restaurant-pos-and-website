import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import 'package:restaurant_system/services/local_database.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'package:quickserve_shared/utils/log.dart';

/// Summary of what a full local→server upload actually pushed.
class ServerUploadResult {
  int categories = 0;
  int products = 0;
  int extras = 0;
  int areas = 0;
  int images = 0;
  bool restaurantInfo = false;
  bool logo = false;
  final List<String> errors = [];

  bool get hasErrors => errors.isNotEmpty;

  /// Arabic, human-readable summary for the result dialog.
  String get summaryAr {
    final lines = <String>[
      if (restaurantInfo) '• بيانات المطعم: تم الرفع',
      if (logo) '• شعار المطعم: تم الرفع',
      '• التصنيفات: $categories',
      '• الإضافات: $extras',
      '• المنتجات: $products',
      '• مناطق التوصيل: $areas',
      if (images > 0) '• صور المنتجات: $images',
    ];
    return lines.join('\n');
  }
}

/// Pushes everything stored locally on this machine up to the currently
/// configured server: restaurant name/phones/logo, categories, global extras,
/// products (with sizes, extras and images) and delivery areas.
///
/// Written for the "moved to a fresh/empty server" case: the desktop app still
/// holds the full menu in its local SQLite cache, but the new server's database
/// starts empty, so the customer website shows nothing. This re-seeds the
/// server from the local cache.
///
/// It is deliberately **local-first and idempotent**: matching records are
/// updated from this device instead of being duplicated. It never deletes
/// server-only records, but this device is authoritative for every matching
/// category, product, extra and delivery area.
class ServerUploadService {
  ServerUploadService._();

  /// Normalised match key so "  بيتزا " and "بيتزا" are treated as the same
  /// record when deciding whether something already exists on the server.
  static String _key(String? primary, [String? fallback]) {
    final v = (primary?.trim().isNotEmpty == true
        ? primary!
        : (fallback ?? ''));
    return v.trim().toLowerCase();
  }

  static Future<ServerUploadResult> uploadAll({
    required RestaurantApiService api,
    required void Function(String message) onProgress,
  }) async {
    final result = ServerUploadResult();

    // NOTE: local rows are deliberately read WITHOUT filtering on
    // restaurant_id. Different sync paths historically wrote different values
    // into that column — ProductsProvider stores categories/products under
    // `currentUser.restaurantId`, which actually holds the *branch* id, while
    // areas/extras are stored under the real restaurant UUID. Filtering by any
    // single id therefore silently skipped whole tables (categories and
    // products came back empty). This is a single-restaurant desktop install,
    // so uploading every local row is correct; duplicates are still prevented
    // by the name matching below.
    final db = await OfflineDatabaseService.database;

    // ── 1. Restaurant name / phones / logo ────────────────────────────────
    onProgress('جارٍ رفع بيانات المطعم...');
    try {
      final profile = await LocalDatabase.getRestaurantProfile();
      if (profile != null) {
        final nameAr = profile['name_ar'] as String? ?? '';
        final nameEn = profile['name_en'] as String? ?? '';
        final phones = profile['phone_numbers'] as String?;
        if (nameAr.isNotEmpty) {
          result.restaurantInfo = await api.updateRestaurantNameAndPhones(
            nameAr: nameAr,
            nameEn: nameEn.isNotEmpty ? nameEn : null,
            phoneNumbers: phones,
          );
        }

        final logo = profile['logo_base64'] as String?;
        if (logo != null && logo.isNotEmpty) {
          onProgress('جارٍ رفع شعار المطعم...');
          // Locally the logo is kept as a base64 data URI; uploadLogo accepts
          // exactly that and stores it server-side as a real file.
          result.logo = logo.startsWith('http')
              ? await api.uploadLogoUrl(logo)
              : await api.uploadLogo(logo);
        }
      }
    } catch (e) {
      result.errors.add('بيانات المطعم: $e');
    }

    // ── 2. Categories ─────────────────────────────────────────────────────
    // Categories must exist before products, because each product references
    // its category by the SERVER's id (which differs from the local id).
    onProgress('جارٍ رفع التصنيفات...');
    final localCatIdToServerId = <String, String>{};
    try {
      final serverCats = await api.getCategories();
      final byName = {
        for (final category in serverCats)
          _key(category.nameAr, category.name): category,
      };

      final localCats = await db.query('category', orderBy: 'order_index ASC');

      for (final row in localCats) {
        final localId = row['id'] as String;
        final nameAr = row['name_ar'] as String? ?? '';
        final name = row['name'] as String? ?? '';
        final k = _key(nameAr, name);
        if (k.isEmpty) continue;

        final imageUrl = await _resolveLocalImageUrl(
          api,
          row['image_url'] as String?,
        );
        final payload = <String, dynamic>{
          'name': name.isNotEmpty ? name : nameAr,
          'nameAr': nameAr.isNotEmpty ? nameAr : name,
          'imageUrl': imageUrl,
          'orderIndex': (row['order_index'] as num?)?.toInt() ?? 0,
          'isActive': (row['is_active'] as int? ?? 1) == 1,
          'showOnWeb': (row['show_on_web'] as int? ?? 1) == 1,
        };
        final existing = byName[k];
        try {
          final saved = existing == null
              ? await api.createCategory(payload)
              : await api.updateCategory(existing.id, payload);
          if (saved.id.isNotEmpty) {
            localCatIdToServerId[localId] = saved.id;
            byName[k] = saved;
            result.categories++;
          }
        } catch (e) {
          result.errors.add('تصنيف "${nameAr.isNotEmpty ? nameAr : name}": $e');
        }
      }
    } catch (e) {
      result.errors.add('التصنيفات: $e');
    }

    // ── 3. Global extras ──────────────────────────────────────────────────
    onProgress('جارٍ رفع الإضافات...');
    final localExtraIdToServerId = <String, String>{};
    try {
      final serverExtras = await api.getGlobalExtras();
      final byName = {
        for (final extra in serverExtras) _key(extra.nameAr, extra.name): extra,
      };

      final localExtras = await db.query('global_extra');

      for (final row in localExtras) {
        final localId = row['id'] as String;
        final nameAr = row['name_ar'] as String? ?? '';
        final name = row['name'] as String? ?? '';
        final k = _key(nameAr, name);
        if (k.isEmpty) continue;

        final existing = byName[k];
        try {
          final saved = existing == null
              ? await api.createGlobalExtra(
                  name: name.isNotEmpty ? name : nameAr,
                  nameAr: nameAr.isNotEmpty ? nameAr : name,
                  price: (row['price'] as num?)?.toDouble() ?? 0,
                  description: row['description'] as String?,
                )
              : await api.updateGlobalExtra(
                  id: existing.id,
                  name: name.isNotEmpty ? name : nameAr,
                  nameAr: nameAr.isNotEmpty ? nameAr : name,
                  price: (row['price'] as num?)?.toDouble() ?? 0,
                  isActive: (row['is_active'] as int? ?? 1) == 1,
                  showOnWeb: (row['show_on_web'] as int? ?? 1) == 1,
                );
          if (saved.id.isNotEmpty) {
            localExtraIdToServerId[localId] = saved.id;
            byName[k] = saved;
            result.extras++;
          }
        } catch (e) {
          result.errors.add('إضافة "${nameAr.isNotEmpty ? nameAr : name}": $e');
        }
      }
    } catch (e) {
      result.errors.add('الإضافات: $e');
    }

    // ── 4. Products (with sizes, extras and images) ───────────────────────
    try {
      final serverProducts = await api.getAllProductsForServerUpload();
      final byName = {
        for (final product in serverProducts)
          _key(product.nameAr, product.name): product,
      };

      final localProducts = await db.query('product');

      var index = 0;
      for (final row in localProducts) {
        index++;
        final localId = row['id'] as String;
        final nameAr = row['name_ar'] as String? ?? '';
        final name = row['name'] as String? ?? '';
        final k = _key(nameAr, name);
        if (k.isEmpty) continue;

        onProgress('جارٍ رفع المنتجات... ($index/${localProducts.length})');

        final serverCatId =
            localCatIdToServerId[row['category_id'] as String? ?? ''];
        if (serverCatId == null) {
          result.errors.add(
            'منتج "${nameAr.isNotEmpty ? nameAr : name}": تصنيفه غير موجود على السيرفر',
          );
          continue;
        }

        // Sizes
        final sizeRows = await db.query(
          'product_size',
          where: 'product_id = ?',
          whereArgs: [localId],
        );
        final sizes = sizeRows
            .map(
              (s) => {
                'name': s['name'] ?? s['name_ar'] ?? '',
                'nameAr': s['name_ar'] ?? s['name'] ?? '',
                'price': (s['price'] as num?)?.toDouble() ?? 0,
                'sku': s['sku'],
                'prepTime': (s['prep_time'] as num?)?.toInt() ?? 15,
                'cost': 0,
                'isDefault': false,
                'showOnWeb': (s['show_on_web'] as int? ?? 1) == 1,
              },
            )
            .toList();

        // Extras (local extra ids → server extra ids)
        final relRows = await db.query(
          'product_extra_relation',
          where: 'product_id = ?',
          whereArgs: [localId],
        );
        final extraIds = relRows
            .map((r) => localExtraIdToServerId[r['extra_id'] as String? ?? ''])
            .whereType<String>()
            .toList();

        // Image — re-host it on the CURRENT server so the menu keeps working
        // even if the previous server is shut down.
        final originalImageUrl = row['image_url'] as String?;
        final imageUrl = await _resolveLocalImageUrl(api, originalImageUrl);
        if (imageUrl != null && imageUrl != originalImageUrl) result.images++;

        final basePrice = (row['price'] as num?)?.toDouble() ?? 0;
        final payload = <String, dynamic>{
          'name': name.isNotEmpty ? name : nameAr,
          'nameAr': nameAr.isNotEmpty ? nameAr : name,
          'description': row['description'],
          'imageUrl': imageUrl,
          'categoryId': serverCatId,
          'type': (row['type'] as String?)?.toUpperCase() == 'WEIGHT'
              ? 'WEIGHT'
              : 'FIXED',
          'isActive': (row['is_active'] as int? ?? 1) == 1,
          'isAvailable': (row['is_available'] as int? ?? 1) == 1,
          'showOnWeb': (row['show_on_web'] as int? ?? 1) == 1,
          'price': sizes.isNotEmpty
              ? (sizes.first['price'] as double?) ?? basePrice
              : basePrice,
          'sizes': sizes,
          'extraIds': extraIds,
        };
        try {
          final existing = byName[k];
          final ok = existing == null
              ? await api.createProduct(payload)
              : await api.updateProduct(existing.id, payload);
          if (ok) {
            result.products++;
          } else {
            result.errors.add(
              'منتج "${nameAr.isNotEmpty ? nameAr : name}": رفضه السيرفر',
            );
          }
        } catch (e) {
          result.errors.add('منتج "${nameAr.isNotEmpty ? nameAr : name}": $e');
        }
      }
    } catch (e) {
      result.errors.add('المنتجات: $e');
    }

    // ── 5. Delivery areas ─────────────────────────────────────────────────
    onProgress('جارٍ رفع مناطق التوصيل...');
    try {
      final serverAreas = await api.getAreas();
      final byName = {
        for (final area in serverAreas) _key(area.nameAr, area.name): area,
      };

      final localAreas = await db.query(
        'area',
        where: '(is_deleted IS NULL OR is_deleted = 0)',
      );

      for (final row in localAreas) {
        final nameAr = row['name_ar'] as String? ?? '';
        final name = row['name'] as String? ?? '';
        final k = _key(nameAr, name);
        if (k.isEmpty) continue;
        try {
          final payload = <String, dynamic>{
            'name': name.isNotEmpty ? name : nameAr,
            'nameAr': nameAr.isNotEmpty ? nameAr : name,
            'deliveryFee': (row['delivery_fee'] as num?)?.toDouble() ?? 0,
            'minOrder': (row['min_order'] as num?)?.toDouble() ?? 0,
            'estimatedTime': (row['estimated_time'] as num?)?.toInt() ?? 30,
            'isActive': (row['is_active'] as int? ?? 1) == 1,
          };
          final existing = byName[k];
          final saved = existing == null
              ? await api.createArea(payload)
              : await api.updateArea(existing.id, payload);
          byName[k] = saved;
          result.areas++;
        } catch (e) {
          result.errors.add('منطقة "${nameAr.isNotEmpty ? nameAr : name}": $e');
        }
      }
    } catch (e) {
      result.errors.add('مناطق التوصيل: $e');
    }

    onProgress('تم');
    return result;
  }

  /// Converts image bytes stored locally as a data URI into a server file.
  /// A normal HTTP URL is preserved/re-hosted when it belongs to another
  /// server. A URL alone cannot recreate a file that was already deleted from
  /// its source server, so it is retained and reported through the normal
  /// product/category result instead of silently fabricating an image.
  static Future<String?> _resolveLocalImageUrl(
    RestaurantApiService api,
    String? value,
  ) async {
    final url = value?.trim();
    if (url == null || url.isEmpty) return null;
    if (url.startsWith('data:image/')) {
      try {
        final bytes = base64Decode(url.split(',').last);
        final mime = url.substring(5, url.indexOf(';')).toLowerCase();
        final extension = mime.contains('png')
            ? 'png'
            : mime.contains('webp')
            ? 'webp'
            : mime.contains('gif')
            ? 'gif'
            : 'jpg';
        return await _uploadImageBytes(api, bytes, 'local-image.$extension');
      } catch (e) {
        Log.w('ServerUpload', 'Could not decode local image data', e);
        return null;
      }
    }
    if (url.startsWith('http://') || url.startsWith('https://')) {
      return await _rehostImage(api, url) ?? url;
    }
    return url;
  }

  /// Downloads an image that lives on some other host (typically the previous
  /// server) and re-uploads it to the current one, returning the new URL.
  ///
  /// Returns the original URL unchanged when it already points at the current
  /// server, and null when it can't be fetched — in both cases the caller just
  /// keeps whatever it had, so a dead image never blocks the product upload.
  static Future<String?> _rehostImage(
    RestaurantApiService api,
    String url,
  ) async {
    try {
      final base = UrlHelper.getBaseUrl();
      if (!url.startsWith('http')) return null; // relative/base64 — leave as-is
      if (url.startsWith(base)) return url; // already on this server

      final resp = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return null;

      final filename = Uri.parse(url).pathSegments.isNotEmpty
          ? Uri.parse(url).pathSegments.last
          : 'image.jpg';
      return await _uploadImageBytes(api, resp.bodyBytes, filename);
    } catch (e) {
      Log.d(
        'ServerUpload',
        'ServerUploadService: could not re-host "$url": $e',
      );
      return null;
    }
  }

  /// Uploads raw bytes to the shared /api/uploads/image endpoint.
  static Future<String?> _uploadImageBytes(
    RestaurantApiService api,
    Uint8List bytes,
    String filename,
  ) async {
    try {
      final uri = Uri.parse('${UrlHelper.getBaseUrl()}/api/uploads/image');
      final request = http.MultipartRequest('POST', uri)
        ..headers.addAll(api.uploadHeaders)
        ..files.add(
          http.MultipartFile.fromBytes(
            'image',
            bytes,
            filename: filename,
            contentType: MediaType.parse(_mimeFromFilename(filename)),
          ),
        );
      final streamed = await request.send().timeout(
        const Duration(seconds: 30),
      );
      final body = await streamed.stream.bytesToString();
      if (streamed.statusCode == 200 || streamed.statusCode == 201) {
        return jsonDecode(body)['url'] as String?;
      }
      Log.d(
        'ServerUpload',
        'ServerUploadService: image upload HTTP ${streamed.statusCode}: $body',
      );
    } catch (e) {
      Log.e('ServerUpload', 'ServerUploadService: image upload failed: $e');
    }
    return null;
  }

  static String _mimeFromFilename(String filename) {
    final f = filename.toLowerCase();
    if (f.endsWith('.png')) return 'image/png';
    if (f.endsWith('.webp')) return 'image/webp';
    if (f.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }
}

import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:quickserve_shared/utils/url_helper.dart';

class BranchInfo {
  final String id;
  final String name;
  final String? nameAr;
  final String slug;
  final bool isMain;

  const BranchInfo({
    required this.id,
    required this.name,
    this.nameAr,
    required this.slug,
    this.isMain = false,
  });

  factory BranchInfo.fromJson(Map<String, dynamic> json) => BranchInfo(
    id: json['id'] as String,
    name: json['name'] as String,
    nameAr: json['nameAr'] as String?,
    slug: json['slug'] as String,
    isMain: json['isMain'] as bool? ?? false,
  );

  String get displayName => nameAr ?? name;
}

class BranchService {
  BranchService._();
  static final BranchService instance = BranchService._();

  final Map<String, List<BranchInfo>> _cache = {};

  /// Fetch branches for a restaurant slug. Results cached in-memory.
  Future<List<BranchInfo>> getBranchesForRestaurant(String restaurantSlug) async {
    if (_cache.containsKey(restaurantSlug)) return _cache[restaurantSlug]!;
    try {
      final uri = Uri.parse('${UrlHelper.getApiUrl()}/dev/restaurants/$restaurantSlug/branches');
      final response = await http.get(uri, headers: {'Content-Type': 'application/json'})
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(response.body);
        final branches = data.map((e) => BranchInfo.fromJson(e as Map<String, dynamic>)).toList();
        _cache[restaurantSlug] = branches;
        return branches;
      }
    } catch (_) {}
    return [];
  }

  void clearCache() => _cache.clear();
}

/// Web build: the browser keeps its own HTTP cache and there is no filesystem
/// to write to, so there is nothing for this to do.
class CatalogImageCache {
  CatalogImageCache._();

  static Future<int> prefetch(Map<String, String> entries) async => 0;
}

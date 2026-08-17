import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../utils/url_helper.dart';

class CachedCatalogImage extends StatefulWidget {
  final String imageUrl;
  final String cacheKey;
  final double width;
  final double height;
  final BoxFit fit;
  final Widget errorWidget;
  const CachedCatalogImage(
      {super.key,
      required this.imageUrl,
      required this.cacheKey,
      required this.width,
      required this.height,
      required this.errorWidget,
      this.fit = BoxFit.cover});
  @override
  State<CachedCatalogImage> createState() => _CachedCatalogImageState();
}

class _CachedCatalogImageState extends State<CachedCatalogImage> {
  File? _file;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant CachedCatalogImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl ||
        oldWidget.cacheKey != widget.cacheKey) _load();
  }

  String _safeKey() =>
      widget.cacheKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  Future<void> _load() async {
    final dir = await getApplicationSupportDirectory();
    final folder = Directory(p.join(dir.path, 'catalog_images'));
    final file = File(p.join(folder.path, '${_safeKey()}.img'));
    if (await file.exists() && await file.length() > 0) {
      if (mounted) setState(() => _file = file);
      return;
    }
    try {
      await folder.create(recursive: true);
      final request = await HttpClient()
          .getUrl(Uri.parse(UrlHelper.fixImageUrl(widget.imageUrl)));
      final response = await request.close();
      if (response.statusCode != 200) return;
      final bytes = await consolidateHttpClientResponseBytes(response);
      if (bytes.isEmpty) return;
      await file.writeAsBytes(bytes, flush: true);
      if (mounted) setState(() => _file = file);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_file != null)
      return Image.file(_file!,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
          errorBuilder: (_, __, ___) => widget.errorWidget);
    return Image.network(UrlHelper.fixImageUrl(widget.imageUrl),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        errorBuilder: (_, __, ___) => widget.errorWidget);
  }
}

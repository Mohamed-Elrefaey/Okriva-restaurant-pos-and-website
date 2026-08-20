import 'dart:io';
import 'package:flutter/material.dart';
import '../../utils/url_helper.dart';
import 'catalog_image_cache_io.dart';

/// A catalog image backed by an on-disk copy, so it survives going offline.
///
/// The disk is consulted before the network, not after. The previous version
/// rendered `Image.network` on the first frame and only swapped to the file
/// once an async lookup finished — so with no connection every tile flashed
/// its fallback icon, and any tile scrolled away before the lookup returned
/// (`mounted` false, `setState` dropped) simply kept the icon. The bytes were
/// on the machine the whole time; nothing ever got round to reading them.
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

  /// True until the disk has been checked. Keeps the widget from reaching for
  /// the network before it knows whether it needs to.
  bool _resolving = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant CachedCatalogImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl ||
        oldWidget.cacheKey != widget.cacheKey) {
      _file = null;
      _resolving = true;
      _load();
    }
  }

  Future<void> _load() async {
    final file = await CatalogImageCache.fileFor(
      widget.cacheKey,
      widget.imageUrl,
    );
    if (!mounted) return;
    setState(() {
      _file = file;
      _resolving = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_file != null) {
      return Image.file(_file!,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
          errorBuilder: (_, __, ___) => widget.errorWidget);
    }
    // Nothing to show yet, and no reason to guess: a blank box for the instant
    // the lookup takes beats a failed request and a flash of the fallback.
    if (_resolving) {
      return SizedBox(width: widget.width, height: widget.height);
    }
    return Image.network(UrlHelper.fixImageUrl(widget.imageUrl),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        errorBuilder: (_, __, ___) => widget.errorWidget);
  }
}

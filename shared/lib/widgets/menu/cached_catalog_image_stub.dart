import 'package:flutter/material.dart';
import '../../utils/url_helper.dart';

class CachedCatalogImage extends StatelessWidget {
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
  Widget build(BuildContext context) =>
      Image.network(UrlHelper.fixImageUrl(imageUrl),
          width: width,
          height: height,
          fit: fit,
          errorBuilder: (_, __, ___) => errorWidget);
}

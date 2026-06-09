import 'package:flutter/material.dart';

class HeroImageWithMargin extends StatelessWidget {
  final String imageUrl;
  final double height;
  final double width;
  final double marginTop;
  final double borderRadius;
  final bool isAsset;
  final Color? fallbackColor;
  final Widget? fallbackIcon;

  const HeroImageWithMargin({
    super.key,
    required this.imageUrl,
    this.height = 200,
    this.width = double.infinity,
    this.marginTop = -40,
    this.borderRadius = 30,
    this.isAsset = false,
    this.fallbackColor,
    this.fallbackIcon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: EdgeInsets.only(top: marginTop),
      height: height,
      width: width,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(borderRadius),
          topRight: Radius.circular(borderRadius),
        ),
        boxShadow: const [
          BoxShadow(
            color: Colors.black26,
            blurRadius: 25,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(borderRadius),
          topRight: Radius.circular(borderRadius),
        ),
        child: _buildImage(),
      ),
    );
  }

  Widget _buildImage() {
    if (isAsset) {
      return Image.asset(
        imageUrl,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _buildFallback(),
      );
    }
    return Image.network(
      imageUrl,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => _buildFallback(),
    );
  }

  Widget _buildFallback() {
    return Container(
      color: fallbackColor ?? Colors.orange.shade100,
      child: Center(
        child: fallbackIcon ??
            Icon(Icons.restaurant, size: 60, color: Colors.orange.shade300),
      ),
    );
  }
}

import 'package:flutter/material.dart';

class GlassmorphicImage extends StatefulWidget {
  final String imageUrl;
  final double size;
  final bool isAsset;
  final bool animate;
  final Color? fallbackColor;
  final Widget? fallbackIcon;

  const GlassmorphicImage({
    super.key,
    required this.imageUrl,
    this.size = 100,
    this.isAsset = false,
    this.animate = true,
    this.fallbackColor,
    this.fallbackIcon,
  });

  @override
  State<GlassmorphicImage> createState() => _GlassmorphicImageState();
}

class _GlassmorphicImageState extends State<GlassmorphicImage>
    with SingleTickerProviderStateMixin {
  AnimationController? _pulseController;
  Animation<double>? _pulseAnimation;

  @override
  void initState() {
    super.initState();
    if (widget.animate) {
      _pulseController = AnimationController(
        duration: const Duration(seconds: 4),
        vsync: this,
      )..repeat(reverse: true);
      _pulseAnimation = Tween<double>(begin: 1.0, end: 1.03).animate(
        CurvedAnimation(
          parent: _pulseController!,
          curve: Curves.easeInOutSine,
        ),
      );
    }
  }

  @override
  void dispose() {
    _pulseController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inner = Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.size / 2),
        boxShadow: [
          BoxShadow(
            color: Colors.white.withValues(alpha: 0.3),
            blurRadius: 20,
            spreadRadius: 5,
          ),
          const BoxShadow(
            color: Colors.black12,
            blurRadius: 15,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(widget.size / 2),
            child: _buildImage(),
          ),
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.size / 2),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withValues(alpha: 0.2),
                  Colors.white.withValues(alpha: 0.05),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    if (_pulseAnimation != null) {
      return AnimatedBuilder(
        animation: _pulseAnimation!,
        builder: (context, child) => Transform.scale(
          scale: _pulseAnimation!.value,
          child: child,
        ),
        child: inner,
      );
    }

    return inner;
  }

  Widget _buildImage() {
    if (widget.isAsset) {
      return Image.asset(
        widget.imageUrl,
        fit: BoxFit.cover,
        width: widget.size,
        height: widget.size,
        errorBuilder: (_, __, ___) => _buildFallback(),
      );
    }
    return Image.network(
      widget.imageUrl,
      fit: BoxFit.cover,
      width: widget.size,
      height: widget.size,
      errorBuilder: (_, __, ___) => _buildFallback(),
    );
  }

  Widget _buildFallback() {
    return Container(
      color: widget.fallbackColor ??
          Theme.of(context).colorScheme.surfaceContainerHigh,
      child: Center(
        child: widget.fallbackIcon ??
            Icon(
              Icons.restaurant,
              size: widget.size * 0.4,
              color: Theme.of(context).colorScheme.onSurface.withAlpha(100),
            ),
      ),
    );
  }
}

import 'dart:math' as math;
import 'package:flutter/material.dart';

class FloatingImage extends StatefulWidget {
  final String imageUrl;
  final double width;
  final double height;
  final double rotation;
  final double borderRadius;
  final double shadowBlur;
  final Offset shadowOffset;
  final Color shadowColor;
  final Duration floatDuration;
  final Duration wobbleDuration;
  final double floatDistance;
  final double wobbleAngle;
  final Alignment alignment;
  final bool isAsset;
  final Color? fallbackColor;
  final Widget? fallbackIcon;

  const FloatingImage({
    super.key,
    required this.imageUrl,
    this.width = 120,
    this.height = 120,
    this.rotation = -3.0,
    this.borderRadius = 24.0,
    this.shadowBlur = 30.0,
    this.shadowOffset = const Offset(0, 10),
    this.shadowColor = Colors.black26,
    this.floatDuration = const Duration(seconds: 3),
    this.wobbleDuration = const Duration(seconds: 5),
    this.floatDistance = 15.0,
    this.wobbleAngle = 2.0,
    this.alignment = Alignment.topRight,
    this.isAsset = false,
    this.fallbackColor,
    this.fallbackIcon,
  });

  @override
  State<FloatingImage> createState() => _FloatingImageState();
}

class _FloatingImageState extends State<FloatingImage>
    with SingleTickerProviderStateMixin {
  late AnimationController _floatController;
  late AnimationController _wobbleController;
  late Animation<double> _floatAnimation;
  late Animation<double> _wobbleAnimation;

  @override
  void initState() {
    super.initState();
    _floatController = AnimationController(
      duration: widget.floatDuration,
      vsync: this,
    )..repeat(reverse: true);

    _wobbleController = AnimationController(
      duration: widget.wobbleDuration,
      vsync: this,
    )..repeat(reverse: true);

    _floatAnimation = Tween<double>(
      begin: -widget.floatDistance / 2,
      end: widget.floatDistance / 2,
    ).animate(CurvedAnimation(
      parent: _floatController,
      curve: Curves.easeInOutSine,
    ));

    _wobbleAnimation = Tween<double>(
      begin: -widget.wobbleAngle * (math.pi / 180),
      end: widget.wobbleAngle * (math.pi / 180),
    ).animate(CurvedAnimation(
      parent: _wobbleController,
      curve: Curves.easeInOutSine,
    ));
  }

  @override
  void dispose() {
    _floatController.dispose();
    _wobbleController.dispose();
    super.dispose();
  }

  Widget _buildImage() {
    if (widget.isAsset) {
      return Image.asset(
        widget.imageUrl,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _buildFallback(),
      );
    }
    return Image.network(
      widget.imageUrl,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => _buildFallback(),
    );
  }

  Widget _buildFallback() {
    return Container(
      color: widget.fallbackColor ??
          Theme.of(context).colorScheme.surfaceContainerHigh,
      child: widget.fallbackIcon ??
          Icon(
            Icons.restaurant,
            size: 50,
            color: Theme.of(context).colorScheme.onSurface.withAlpha(100),
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_floatAnimation, _wobbleAnimation]),
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(0, _floatAnimation.value),
          child: Transform.rotate(
            angle: _wobbleAnimation.value + (widget.rotation * (math.pi / 180)),
            child: child,
          ),
        );
      },
      child: Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.borderRadius),
          boxShadow: [
            BoxShadow(
              color: widget.shadowColor,
              blurRadius: widget.shadowBlur,
              offset: widget.shadowOffset,
              spreadRadius: 2,
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(widget.borderRadius),
          child: _buildImage(),
        ),
      ),
    );
  }
}

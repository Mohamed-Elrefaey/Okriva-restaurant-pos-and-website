import 'dart:math' as math;
import 'package:flutter/material.dart';

class DecorativeBlob extends StatefulWidget {
  final double size;
  final Color color;
  final Offset position;
  final double opacity;
  final double blurRadius;
  final double spreadRadius;
  final Duration rotationDuration;

  const DecorativeBlob({
    super.key,
    this.size = 200,
    required this.color,
    required this.position,
    this.opacity = 0.3,
    this.blurRadius = 50,
    this.spreadRadius = 20,
    this.rotationDuration = const Duration(seconds: 30),
  });

  @override
  State<DecorativeBlob> createState() => _DecorativeBlobState();
}

class _DecorativeBlobState extends State<DecorativeBlob>
    with SingleTickerProviderStateMixin {
  late AnimationController _rotationController;
  late Animation<double> _rotationAnimation;

  @override
  void initState() {
    super.initState();
    _rotationController = AnimationController(
      duration: widget.rotationDuration,
      vsync: this,
    )..repeat();
    _rotationAnimation = Tween<double>(begin: 0, end: 2 * math.pi).animate(
      CurvedAnimation(
        parent: _rotationController,
        curve: Curves.linear,
      ),
    );
  }

  @override
  void dispose() {
    _rotationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: widget.position.dx,
      top: widget.position.dy,
      child: AnimatedBuilder(
        animation: _rotationAnimation,
        builder: (context, child) => Transform.rotate(
          angle: _rotationAnimation.value,
          child: child,
        ),
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: widget.color.withValues(alpha: widget.opacity),
            borderRadius: BorderRadius.circular(widget.size / 2),
            boxShadow: [
              BoxShadow(
                color: widget.color.withValues(alpha: widget.opacity * 0.6),
                blurRadius: widget.blurRadius,
                spreadRadius: widget.spreadRadius,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

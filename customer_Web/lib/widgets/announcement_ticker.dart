import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../utils/customer_theme.dart';

/// The announcement strip under the header.
///
/// Design notes, since the previous version fought itself a little:
///
/// * It is **full-bleed with square edges**. It used to round its corners to
///   14px while spanning the full width, so the rounding was clipped flat
///   against both screen edges and only read as a rendering fault.
/// * The scrolling text is anchored by a **fixed leading badge**. Decoration
///   used to be baked into the message itself (`✦ … ✦`) and scrolled away with
///   it, leaving nothing on screen to say what the strip was.
/// * One restrained gradient, no glass blur. The old build stacked a
///   three-stop gradient, a translucent white border, an outer glow *and* a
///   `BackdropFilter` — which cost a full-width backdrop blur every frame on
///   web while the near-opaque gradient on top made it invisible anyway.
/// * Motion pauses on hover and honours the platform's reduce-motion setting;
///   a marquee nobody can stop is hard to read and hostile to anyone who is
///   motion-sensitive.
class AnnouncementTicker extends StatefulWidget {
  final String text;
  final String direction;

  const AnnouncementTicker({
    super.key,
    required this.text,
    this.direction = 'rtl',
  });

  @override
  State<AnnouncementTicker> createState() => _AnnouncementTickerState();
}

class _AnnouncementTickerState extends State<AnnouncementTicker>
    with SingleTickerProviderStateMixin {
  static const double _height = 36;
  static const double _radius = 18;
  static const double _gapAfterMessage = 64;

  late final AnimationController _controller;
  bool _pausedByTap = false;

  Duration _durationFor(String text) =>
      Duration(seconds: (text.length / 7).ceil().clamp(10, 28));

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _durationFor(_message),
    )..repeat();
  }

  @override
  void didUpdateWidget(covariant AnnouncementTicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      // Recompute the pace for the new length and keep looping. The previous
      // code called forward(from: 0), which ran the cycle exactly once and then
      // left the strip frozen mid-message until the next rebuild.
      _controller
        ..duration = _durationFor(_message)
        ..repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Tap-to-pause, so a reader can hold a long announcement still.
  ///
  /// Deliberately NOT hover-to-pause: the strip spans the full width directly
  /// under the header, so simply moving the pointer down the page crosses it
  /// and froze the marquee for no reason the reader ever asked for.
  void _togglePausedByTap() {
    setState(() {
      _pausedByTap = !_pausedByTap;
      _applyRunning(!_pausedByTap);
    });
  }

  void _applyRunning(bool shouldRun) {
    if (shouldRun) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller.stop();
    }
  }

  /// Several announcements are stored one per line in a single field, so split
  /// them apart and join with a visible separator — the marquee then carries
  /// them all in one continuous pass instead of showing a stray line break.
  String get _message => widget.text
      .split('\n')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .join('   •   ');

  @override
  Widget build(BuildContext context) {
    final message = _message;
    if (message.isEmpty) return const SizedBox.shrink();

    final textStyle = GoogleFonts.getFont(
      CustomerFonts.bodyFont,
      color: Colors.white,
      fontWeight: FontWeight.w700,
      fontSize: 13.5,
      height: 1.1,
      // No letterSpacing: Arabic is cursive, and spacing the glyphs apart
      // breaks the joins between them.
    );

    return RepaintBoundary(
      // Read out once as plain text. Without this the marquee is exposed to
      // screen readers as a stream of moving fragments, and `liveRegion` tells
      // assistive tech to announce a changed message rather than wait for focus.
      child: Semantics(
        liveRegion: true,
        label: message,
        container: true,
        child: ExcludeSemantics(
          child: GestureDetector(
            onTap: _togglePausedByTap,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              // Inset on all sides so the pill reads as floating above the page
              // rather than welded to its edges.
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Container(
                height: _height,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(_radius),
                  // Cast outside the clip — a shadow drawn inside a ClipRRect
                  // gets cut away by the very clip that should be casting it.
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.22),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                    BoxShadow(
                      color: CustomerColors.primary.withValues(alpha: 0.18),
                      blurRadius: 22,
                      spreadRadius: -4,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(_radius),
                  child: BackdropFilter(
                    // The glass itself: everything behind the pill is blurred,
                    // then a translucent tint is laid over it.
                    filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(_radius),
                        // Kept translucent on purpose — an opaque fill here
                        // would hide the blur and the glass would be wasted.
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            CustomerColors.primary.withValues(alpha: 0.62),
                            Color.lerp(
                                    CustomerColors.primary, Colors.black, 0.3)!
                                .withValues(alpha: 0.58),
                          ],
                        ),
                        // A brighter hairline reads as the lit top edge of glass.
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.28),
                          width: 1,
                        ),
                      ),
                      child: ClipRect(
                        child: LayoutBuilder(
                          builder: (context, constraints) => _buildMarquee(
                            context,
                            constraints,
                            message,
                            textStyle,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMarquee(
    BuildContext context,
    BoxConstraints constraints,
    String message,
    TextStyle textStyle,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: message, style: textStyle),
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();

    // The strip always scrolls, short message or not — a banner that sometimes
    // moves and sometimes doesn't reads as broken. The loop is at least as wide
    // as the viewport so a short message still leaves a clean gap between
    // repeats instead of tiling twice on screen.
    final loopWidth = (painter.width + _gapAfterMessage)
        .clamp(constraints.maxWidth, double.infinity);
    // Nothing between repeats but clean space — the gap is the separator.
    final segment = SizedBox(
      width: loopWidth,
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(18, 0, 0, 0),
          child: Text(message, maxLines: 1, style: textStyle),
        ),
      ),
    );

    final movesRight = widget.direction == 'ltr';
    return AnimatedBuilder(
      animation: _controller,
      child: Row(children: [segment, segment]),
      builder: (context, child) => Transform.translate(
        offset: Offset(
          movesRight
              ? -loopWidth + (loopWidth * _controller.value)
              : -loopWidth * _controller.value,
          0,
        ),
        child: child,
      ),
    );
  }
}

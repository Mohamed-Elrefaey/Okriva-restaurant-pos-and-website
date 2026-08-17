import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/slide_model.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import '../services/customer_api_service.dart';
import 'package:quickserve_shared/utils/log.dart';

class ImageCarousel extends StatefulWidget {
  const ImageCarousel({super.key});

  @override
  State<ImageCarousel> createState() => _ImageCarouselState();
}

class _ImageCarouselState extends State<ImageCarousel>
    with SingleTickerProviderStateMixin {
  List<Slide> _slides = [];
  late PageController _pageController;
  Timer? _autoSlideTimer;
  int _currentPage = 0;
  late AnimationController _breatheController;
  late Animation<double> _breatheAnimation;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _breatheController = AnimationController(
      duration: const Duration(seconds: 6),
      vsync: this,
    )..repeat(reverse: true);
    _breatheAnimation = Tween<double>(begin: 1.0, end: 1.06).animate(
      CurvedAnimation(
        parent: _breatheController,
        curve: Curves.easeInOutSine,
      ),
    );
    _loadSlides();
    _startAutoSlide();
  }

  @override
  void dispose() {
    _autoSlideTimer?.cancel();
    _pageController.dispose();
    _breatheController.dispose();
    super.dispose();
  }

  void _startAutoSlide() {
    _autoSlideTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (_slides.length < 2) return;
      final next = (_currentPage + 1) % _slides.length;
      _pageController.animateToPage(
        next,
        duration: const Duration(milliseconds: 1000),
        curve: Curves.easeOutCubic,
      );
    });
  }

  Future<void> _loadSlides() async {
    try {
      final api = context.read<CustomerApiService>();
      final slides = await api.getSlides();
      if (mounted) setState(() => _slides = slides);
    } catch (e) {
      Log.w('ImageCarousel', '_loadSlides failed', e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_slides.isEmpty) return const SizedBox.shrink();

    // Responsive banner: roughly a third of the screen width, capped so it
    // never dominates the viewport (was a fixed 280px ≈ half a phone screen).
    final screenWidth = MediaQuery.of(context).size.width;
    final slideHeight = (screenWidth * 0.38).clamp(120.0, 190.0);
    final dotsHeight = _slides.length > 1 ? 24.0 : 0.0;

    return SizedBox(
      height: slideHeight + dotsHeight,
      child: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _pageController,
              onPageChanged: (i) => setState(() => _currentPage = i),
              itemCount: _slides.length,
              itemBuilder: (context, index) =>
                  _buildSlide(_slides[index], index == _currentPage),
            ),
          ),
          if (_slides.length > 1)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(
                  _slides.length,
                  (i) => AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOutCubic,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: _currentPage == i ? 28 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: _currentPage == i
                          ? const Color(0xFFd32f2f)
                          : Colors.grey.withAlpha(80),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSlide(Slide slide, bool isActive) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(isActive ? 25 : 10),
            blurRadius: isActive ? 12 : 6,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(
          children: [
            AnimatedBuilder(
              animation: _breatheAnimation,
              builder: (context, child) => Transform.scale(
                scale: isActive ? _breatheAnimation.value : 1.0,
                child: child,
              ),
              child: _buildSlideImage(slide.imageUrl),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlaceholder() {
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: Center(
        child: Icon(
          Icons.broken_image,
          size: 48,
          color: Theme.of(context).colorScheme.onSurface.withAlpha(100),
        ),
      ),
    );
  }

  /// Slides now store a real URL, so loading one is a normal cheap network
  /// image fetch instead of downloading+decoding a multi-MB base64 blob per
  /// slide. Any row not yet touched by the server's one-time migration still
  /// holds raw base64 — fall back to decoding it so nothing breaks mid-migration.
  Widget _buildSlideImage(String imageUrl) {
    if (imageUrl.startsWith('http')) {
      return Image.network(
        UrlHelper.fixImageUrl(imageUrl),
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.high,
        loadingBuilder: (context, child, progress) =>
            progress == null ? child : _buildPlaceholder(),
        errorBuilder: (_, __, ___) => _buildPlaceholder(),
      );
    }
    try {
      return Image.memory(
        base64Decode(imageUrl),
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _buildPlaceholder(),
        filterQuality: FilterQuality.high,
      );
    } catch (_) {
      return _buildPlaceholder();
    }
  }
}

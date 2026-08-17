import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import '../services/customer_api_service.dart';
import 'package:quickserve_shared/utils/log.dart';

class OfferCarousel extends StatefulWidget {
  const OfferCarousel({super.key});

  @override
  State<OfferCarousel> createState() => _OfferCarouselState();
}

class _OfferCarouselState extends State<OfferCarousel>
    with SingleTickerProviderStateMixin {
  List<Offer> _offers = [];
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
    _breatheAnimation = Tween<double>(begin: 1.0, end: 1.05).animate(
      CurvedAnimation(
        parent: _breatheController,
        curve: Curves.easeInOutSine,
      ),
    );
    _loadOffers();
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
    _autoSlideTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_offers.length < 2) return;
      final next = (_currentPage + 1) % _offers.length;
      _pageController.animateToPage(
        next,
        duration: const Duration(seconds: 3),
        curve: Curves.easeOutCubic,
      );
    });
  }

  Future<void> _loadOffers() async {
    try {
      final api = context.read<CustomerApiService>();
      final offers = await api.getCustomerOffers();
      if (mounted) setState(() => _offers = offers);
    } catch (e) {
      Log.w('OfferCarousel', '_loadOffers failed', e);
    }
  }

  void _addOfferToCart(Offer offer) {
    final cart = context.read<CartProvider>();
    final ratio =
        offer.normalPrice > 0 ? offer.offerPrice / offer.normalPrice : 1.0;

    for (final item in offer.items) {
      final adjustedPrice = (item.unitPrice ?? 0) * ratio;
      for (int i = 0; i < item.quantity; i++) {
        final offerSize = ProductSize(
          id: item.sizeId ?? '${item.productId}_offer',
          productId: item.productId,
          name: item.sizeName ?? '',
          nameAr: item.sizeName ?? '',
          price: adjustedPrice,
        );
        cart.addItemDirect(
          productId: item.productId,
          productName: item.productName ?? '',
          size: offerSize,
          quantity: 1,
          branchId: offer.branchId,
        );
      }
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم إضافة "${offer.nameAr}" إلى السلة'),
          backgroundColor: Colors.green,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_offers.isEmpty) return const SizedBox.shrink();

    return SizedBox(
      height: 190,
      child: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _pageController,
              onPageChanged: (i) => setState(() => _currentPage = i),
              itemCount: _offers.length,
              itemBuilder: (context, index) =>
                  _buildOfferCard(_offers[index], index == _currentPage),
            ),
          ),
          if (_offers.length > 1)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(
                  _offers.length,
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

  Widget _buildOfferCard(Offer offer, bool isActive) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF1a1a1a), Color(0xFF252525)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isActive
              ? const Color(0xFFd32f2f).withAlpha(100)
              : const Color(0xFFd32f2f).withAlpha(40),
        ),
      ),
      child: Row(
        children: [
          if (offer.imageUrl != null && offer.imageUrl!.isNotEmpty)
            ClipRRect(
              borderRadius:
                  const BorderRadius.horizontal(left: Radius.circular(14)),
              child: isActive
                  ? AnimatedBuilder(
                      animation: _breatheAnimation,
                      builder: (context, child) => Transform.scale(
                        scale: _breatheAnimation.value,
                        child: child,
                      ),
                      child: Image.network(
                        UrlHelper.fixImageUrl(offer.imageUrl),
                        width: 120,
                        height: 166,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) =>
                            _buildPlaceholderImage(offer),
                        loadingBuilder: (_, child, progress) => progress == null
                            ? child
                            : _buildPlaceholderImage(offer),
                      ),
                    )
                  : Image.network(
                      UrlHelper.fixImageUrl(offer.imageUrl),
                      width: 120,
                      height: 166,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          _buildPlaceholderImage(offer),
                      loadingBuilder: (_, child, progress) => progress == null
                          ? child
                          : _buildPlaceholderImage(offer),
                    ),
            )
          else
            _buildPlaceholderImage(offer),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      offer.nameAr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.cairo(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    ...offer.items.take(3).map(
                          (item) => Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              '${item.productName} ×${item.quantity}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.cairo(
                                fontSize: 11,
                                color: Colors.grey[400],
                              ),
                            ),
                          ),
                        ),
                    if (offer.items.length > 3)
                      Text(
                        '+${offer.items.length - 3} منتجات أخرى',
                        style: GoogleFonts.cairo(
                          fontSize: 11,
                          color: const Color(0xFFe9c349),
                        ),
                      ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text(
                          '${offer.offerPrice.toStringAsFixed(0)} ج.م',
                          style: GoogleFonts.cairo(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: const Color(0xFFe9c349),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${offer.normalPrice.toStringAsFixed(0)} ج.م',
                          style: GoogleFonts.cairo(
                            fontSize: 13,
                            color: Colors.grey[500],
                            decoration: TextDecoration.lineThrough,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'توفير ${offer.discountAmount.toStringAsFixed(0)} ج.م${offer.discountPercent != null ? ' (${offer.discountPercent}%)' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.cairo(
                        fontSize: 11,
                        color: const Color(0xFF88d982),
                      ),
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFd32f2f),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onPressed: () => _addOfferToCart(offer),
                        child: Text(
                          'أضف العرض',
                          style: GoogleFonts.cairo(
                              fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  Widget _buildPlaceholderImage(Offer offer) {
    return Container(
      width: 120,
      height: 166,
      decoration: const BoxDecoration(
        color: Color(0xFF0e0e0e),
        borderRadius: BorderRadius.horizontal(left: Radius.circular(12)),
      ),
      child: Center(
        child: Icon(Icons.local_offer,
            size: 40, color: const Color(0xFFd32f2f).withAlpha(100)),
      ),
    );
  }
}

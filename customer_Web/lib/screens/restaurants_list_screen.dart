import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import '../providers/restaurants_provider.dart';
import '../utils/customer_theme.dart';
import '../widgets/restaurant_card.dart';

class RestaurantsListScreen extends StatefulWidget {
  const RestaurantsListScreen({super.key});

  @override
  State<RestaurantsListScreen> createState() => _RestaurantsListScreenState();
}

class _RestaurantsListScreenState extends State<RestaurantsListScreen> {
  bool _showOnlyAccepting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final provider = context.read<RestaurantsProvider>();
      await provider.loadRestaurants();
      if (!mounted) return;
      final list = provider.restaurants;
      if (list.isNotEmpty) {
        final slug = list.first.slug;
        if (slug.isNotEmpty) {
          context.go('/restaurant/$slug');
          return;
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CustomerColors.bg,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(),
            Expanded(
              child: Consumer<RestaurantsProvider>(
                builder: (context, provider, _) {
                  if (provider.isLoading) {
                    return _buildLoadingGrid();
                  }
                  if (provider.error != null) {
                    return _buildError(provider);
                  }
                  final restaurants = _showOnlyAccepting
                      ? provider.acceptingRestaurants
                      : provider.restaurants;
                  if (restaurants.isEmpty) {
                    return _buildEmpty();
                  }
                  return _buildGrid(restaurants);
                },
              ),
            ),
            _buildFilterBar(),

          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: EdgeInsets.fromLTRB(
        CustomerSpacing.gutter,
        CustomerSpacing.gutter,
        CustomerSpacing.gutter,
        8,
      ),
      decoration: BoxDecoration(
        color: CustomerColors.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(
            color: CustomerColors.outlineVariant.withAlpha(30),
            width: 0.5,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: CustomerColors.primary.withAlpha(30),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.restaurant_menu_rounded,
                  color: CustomerColors.primary,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                'QuickServe',
                style: GoogleFonts.getFont(
                  CustomerFonts.displayFont,
                  fontSize: CustomerFonts.titleLg,
                  fontWeight: FontWeight.w700,
                  color: CustomerColors.onSurface,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'اطلب طعامك المفضل أونلاين',
            style: GoogleFonts.getFont(
              CustomerFonts.bodyFont,
              fontSize: CustomerFonts.bodyMd,
              fontWeight: FontWeight.w400,
              color: CustomerColors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: CustomerColors.surfaceContainerLow,
        border: Border(
          top: BorderSide(
            color: CustomerColors.outlineVariant.withAlpha(20),
            width: 0.5,
          ),
        ),
      ),
      child: Row(
        children: [
          Consumer<RestaurantsProvider>(
            builder: (_, provider, __) => Text(
              '${provider.restaurants.length} مطعم',
              style: GoogleFonts.getFont(
                CustomerFonts.bodyFont,
                fontSize: CustomerFonts.bodySm,
                fontWeight: FontWeight.w400,
                color: CustomerColors.onSurfaceVariant.withAlpha(150),
              ),
            ),
          ),
          const Spacer(),
          FilterChip(
            label: Text(
              'يستقبل طلبات فقط',
              style: GoogleFonts.getFont(
                CustomerFonts.bodyFont,
                fontSize: CustomerFonts.labelSm,
                fontWeight:
                    _showOnlyAccepting ? FontWeight.w600 : FontWeight.w500,
                color: _showOnlyAccepting
                    ? CustomerColors.onPrimary
                    : CustomerColors.onSurfaceVariant,
              ),
            ),
            selected: _showOnlyAccepting,
            onSelected: (v) => setState(() => _showOnlyAccepting = v),
            selectedColor: CustomerColors.primary,
            checkmarkColor: CustomerColors.onPrimary,
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ],
      ),
    );
  }

  Widget _buildGrid(List restaurants) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount = constraints.maxWidth > 900
            ? 4
            : constraints.maxWidth > 600
                ? 3
                : 2;
        return GridView.builder(
          padding: const EdgeInsets.all(16),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            childAspectRatio: 0.80,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
          ),
          itemCount: restaurants.length,
          itemBuilder: (context, index) {
            final r = restaurants[index];
            return RestaurantCard(
              restaurant: r,
              onTap: () => context.go('/restaurant/${r.slug}'),
            );
          },
        );
      },
    );
  }

  Widget _buildLoadingGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount = constraints.maxWidth > 900
            ? 4
            : constraints.maxWidth > 600
                ? 3
                : 2;
        return GridView.builder(
          padding: const EdgeInsets.all(16),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            childAspectRatio: 0.80,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
          ),
          itemCount: 6,
          itemBuilder: (_, __) => Container(
            decoration: BoxDecoration(
              color: CustomerColors.surfaceContainer,
              borderRadius:
                  BorderRadius.circular(CustomerSpacing.radiusMd),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: CustomerColors.shimmerBase,
                      borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(CustomerSpacing.radiusMd)),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        height: 12,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: CustomerColors.shimmerBase,
                          borderRadius:
                              BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        height: 10,
                        width: 80,
                        decoration: BoxDecoration(
                          color: CustomerColors.shimmerBase,
                          borderRadius:
                              BorderRadius.circular(4),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildError(RestaurantsProvider provider) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: CustomerColors.error.withAlpha(20),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.wifi_off_rounded,
                  size: 48, color: CustomerColors.error.withAlpha(180)),
            ),
            const SizedBox(height: 16),
            Text(
              'حدث خطأ في تحميل المطاعم',
              style: GoogleFonts.getFont(
                CustomerFonts.bodyFont,
                fontSize: CustomerFonts.titleSm,
                fontWeight: FontWeight.w600,
                color: CustomerColors.onSurface,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('إعادة المحاولة'),
              onPressed: () => provider.loadRestaurants(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmpty() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: CustomerColors.outlineVariant.withAlpha(30),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.restaurant_menu_rounded,
                size: 64,
                color: CustomerColors.onSurfaceVariant.withAlpha(100),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'لا توجد مطاعم متاحة',
              style: GoogleFonts.getFont(
                CustomerFonts.bodyFont,
                fontSize: CustomerFonts.titleSm,
                fontWeight: FontWeight.w600,
                color: CustomerColors.onSurface,
              ),
            ),
            if (_showOnlyAccepting) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => setState(() => _showOnlyAccepting = false),
                child: const Text('عرض جميع المطاعم'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

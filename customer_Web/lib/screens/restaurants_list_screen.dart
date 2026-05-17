import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<RestaurantsProvider>().loadRestaurants();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final themeProvider = context.watch<CustomerThemeProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('المطاعم'),
        centerTitle: false,
        actions: [
          IconButton(
            icon: Icon(
              themeProvider.isDark ? Icons.light_mode : Icons.dark_mode,
            ),
            onPressed: themeProvider.toggleTheme,
            tooltip: 'تغيير المظهر',
          ),
        ],
      ),
      body: Consumer<RestaurantsProvider>(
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

          return Column(
            children: [
              _buildFilterBar(context, theme, provider),
              Expanded(
                child: restaurants.isEmpty
                    ? _buildEmpty()
                    : _buildGrid(restaurants),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildFilterBar(
      BuildContext context, ThemeData theme, RestaurantsProvider provider) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: theme.scaffoldBackgroundColor,
      child: Row(
        children: [
          Text(
            '${provider.restaurants.length} مطعم',
            style: TextStyle(color: Colors.grey[600], fontSize: 13),
          ),
          const Spacer(),
          FilterChip(
            label: const Text('يستقبل طلبات فقط'),
            selected: _showOnlyAccepting,
            onSelected: (v) => setState(() => _showOnlyAccepting = v),
            selectedColor: theme.colorScheme.primary,
            checkmarkColor: Colors.white,
            labelStyle: TextStyle(
              color: _showOnlyAccepting ? Colors.white : null,
              fontSize: 12,
            ),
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
            childAspectRatio: 0.85,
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
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        childAspectRatio: 0.85,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      itemCount: 6,
      itemBuilder: (_, __) => Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            Expanded(child: Container(color: Colors.grey[200])),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Container(
                    height: 14,
                    color: Colors.grey[200],
                    margin: const EdgeInsets.only(bottom: 8),
                  ),
                  Container(height: 10, color: Colors.grey[200], width: 80),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildError(RestaurantsProvider provider) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.wifi_off, size: 64, color: Colors.grey),
            const SizedBox(height: 16),
            Text(
              'حدث خطأ في تحميل المطاعم',
              style: TextStyle(fontSize: 16, color: Colors.grey[600]),
            ),
            const SizedBox(height: 8),
            Text(
              provider.error ?? '',
              style: TextStyle(fontSize: 12, color: Colors.grey[400]),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              icon: const Icon(Icons.refresh),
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
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.restaurant_menu, size: 80, color: Colors.grey[300]),
          const SizedBox(height: 16),
          Text(
            'لا توجد مطاعم متاحة',
            style: TextStyle(fontSize: 18, color: Colors.grey[500]),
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
    );
  }
}

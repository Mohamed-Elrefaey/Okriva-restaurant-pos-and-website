import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'screens/restaurants_list_screen.dart';
import 'screens/restaurant_menu_screen.dart';
import 'screens/checkout_screen.dart';
import 'screens/order_confirmation_screen.dart';

final GoRouter goRouter = GoRouter(
  navigatorKey: null,
  initialLocation: '/',
  routes: [
    GoRoute(
      path: '/',
      pageBuilder: (context, state) => NoTransitionPage(
        key: state.pageKey,
        child: const RestaurantsListScreen(),
      ),
    ),
    GoRoute(
      path: '/restaurant/:slug',
      pageBuilder: (context, state) {
        final slug = state.pathParameters['slug']!;
        return NoTransitionPage(
          key: state.pageKey,
          child: RestaurantMenuScreen(slug: slug),
        );
      },
    ),
    GoRoute(
      path: '/restaurant/:slug/checkout',
      pageBuilder: (context, state) {
        final slug = state.pathParameters['slug']!;
        return MaterialPage(
          key: state.pageKey,
          child: CheckoutScreen(restaurantSlug: slug),
        );
      },
    ),
    GoRoute(
      path: '/order/:orderId',
      pageBuilder: (context, state) {
        final orderId = state.pathParameters['orderId']!;
        final restaurantSlug = state.uri.queryParameters['slug'] ?? '';
        return MaterialPage(
          key: state.pageKey,
          child: OrderConfirmationScreen(
            orderId: orderId,
            restaurantSlug: restaurantSlug,
          ),
        );
      },
    ),
  ],
  errorBuilder: (context, state) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, size: 64, color: Colors.red),
            const SizedBox(height: 16),
            Text('الصفحة غير موجودة: ${state.uri}'),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => context.go('/'),
              child: const Text('العودة للرئيسية'),
            ),
          ],
        ),
      ),
    ),
  ),
);

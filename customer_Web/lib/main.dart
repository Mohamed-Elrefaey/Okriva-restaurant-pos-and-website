import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';

import 'providers/checkout_provider.dart';
import 'providers/restaurant_menu_provider.dart';
import 'providers/restaurants_provider.dart';
import 'providers/web_orders_status_provider.dart';
import 'router.dart';
import 'services/customer_api_service.dart';
import 'utils/customer_theme.dart';

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<RestaurantsProvider>(
          create: (_) => RestaurantsProvider(CustomerApiService()),
        ),
        ChangeNotifierProvider<CartProvider>(
          create: (_) => CartProvider(),
        ),
        ChangeNotifierProvider<RestaurantMenuProvider>(
          create: (_) => RestaurantMenuProvider(CustomerApiService()),
        ),
        ChangeNotifierProxyProvider<CartProvider, CheckoutProvider>(
          create: (context) => CheckoutProvider(
            CustomerApiService(),
            context.read<CartProvider>(),
          ),
          update: (context, cart, previous) =>
              previous ?? CheckoutProvider(CustomerApiService(), cart),
        ),
        ChangeNotifierProvider<WebOrdersStatusNotifier>(
          create: (_) => WebOrdersStatusNotifier(),
        ),
      ],
      child: const QuickServeApp(),
    ),
  );
}

class QuickServeApp extends StatelessWidget {
  const QuickServeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'QuickServe',
      debugShowCheckedModeBanner: false,
      theme: CustomerTheme.getDarkTheme(),
      darkTheme: CustomerTheme.getDarkTheme(),
      themeMode: ThemeMode.dark,
      routerConfig: goRouter,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('ar'), Locale('en')],
      locale: const Locale('ar'),
    );
  }
}

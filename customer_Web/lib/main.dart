import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';

import 'providers/checkout_provider.dart';
import 'providers/restaurant_menu_provider.dart';

import 'providers/web_orders_status_provider.dart';
import 'router.dart';
import 'services/customer_api_service.dart';
import 'utils/customer_theme.dart';

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Share one CustomerApiService instance — OfferCarousel and other widgets
  // read it via Provider.of; the old main.dart didn't expose it, so reads
  // were throwing ProviderNotFoundException (silently swallowed → empty
  // carousel + console noise).
  final api = CustomerApiService();

  runApp(
    MultiProvider(
      providers: [
        Provider<CustomerApiService>.value(value: api),
        ChangeNotifierProvider<CartProvider>(
          create: (_) => CartProvider(),
        ),
        ChangeNotifierProvider<RestaurantMenuProvider>(
          create: (_) => RestaurantMenuProvider(api),
        ),
        ChangeNotifierProxyProvider<CartProvider, CheckoutProvider>(
          create: (context) => CheckoutProvider(
            api,
            context.read<CartProvider>(),
          ),
          update: (context, cart, previous) =>
              previous ?? CheckoutProvider(api, cart),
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

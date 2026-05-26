// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/providers/customers_provider.dart';
import 'package:quickserve_shared/providers/global_extras_provider.dart';
import 'package:quickserve_shared/providers/orders_provider.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/providers/settings_provider.dart';

import 'package:restaurant_system/main.dart';
import 'package:restaurant_system/providers/users_provider.dart';
import 'package:restaurant_system/providers/pos_provider.dart';
import 'package:restaurant_system/providers/session_provider.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';

void main() {
  testWidgets('QuickServe app smoke test', (WidgetTester tester) async {
    final apiService = RestaurantApiService();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => AuthProvider(apiService)),
          ChangeNotifierProvider(create: (_) => CartProvider()),
          ChangeNotifierProvider(create: (_) => OrdersProvider(apiService)),
          ChangeNotifierProvider(create: (ctx) => ProductsProvider(apiService, ctx.read<AuthProvider>())),
          ChangeNotifierProvider(create: (_) => CustomersProvider(apiService)),
          ChangeNotifierProvider(create: (_) => SettingsProvider()),
          ChangeNotifierProvider(create: (_) => GlobalExtrasProvider(apiService)),
          ChangeNotifierProvider(create: (_) => UsersProvider(apiService)),
          ChangeNotifierProvider(create: (_) => PosProvider(apiService)),
          ChangeNotifierProvider(create: (_) => SessionProvider(apiService)),
        ],
        child: const QuickServeApp(
          setupDone:      false,
          restaurantName: '',
          branchName:     '',
        ),
      ),
    );
    expect(find.text('QuickServe'), findsOneWidget);
  });
}

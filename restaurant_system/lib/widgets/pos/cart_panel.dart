import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/area_model.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/models/customer_model.dart';
import 'package:quickserve_shared/widgets/cart/unified_cart.dart';
import 'package:restaurant_system/providers/pos_provider.dart';
import 'package:restaurant_system/services/print_service.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';

class CartPanel extends StatefulWidget {
  const CartPanel({super.key});

  @override
  State<CartPanel> createState() => _CartPanelState();
}

class _CartPanelState extends State<CartPanel> {
  List<Area> _areas = [];
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAreas());
  }

  Future<void> _loadAreas() async {
    try {
      final pos = context.read<PosProvider>();
      if (mounted) setState(() => _areas = pos.areas);
    } catch (e) {
      debugPrint('CartPanel: area load error: $e');
    }
  }

  Future<Customer?> _searchCustomer(String phone) async {
    try {
      final api = context.read<RestaurantApiService>();
      return await api.getCustomerByPhone(phone);
    } catch (_) {
      return null;
    }
  }

  String? _getAreaName(String areaId) {
    try {
      return _areas.firstWhere((a) => a.id == areaId).nameAr;
    } catch (_) {
      return null;
    }
  }

  Future<void> _confirmOrder(Map<String, dynamic> payload) async {
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);

    try {
      final api = context.read<RestaurantApiService>();
      final auth = context.read<AuthProvider>();
      final cart = context.read<CartProvider>();
      final userId = auth.currentUser?.id ?? '';
      final restaurantId = auth.currentUser?.restaurantId ?? '';

      final orderData = {
        ...payload,
        'createdById': userId,
        if (restaurantId.isNotEmpty) 'restaurantId': restaurantId,
      };

      final order = await api.createOrder(orderData);

      if (!mounted) return;

      if (order != null) {
        // Persist customer if phone was entered but no linked customer
        if (cart.customerPhone.isNotEmpty && cart.customer == null) {
          try {
            await api.findOrCreateCustomer(
              cart.customerPhone,
              name: cart.customerName.isNotEmpty ? cart.customerName : null,
            );
          } catch (_) {}
        }

        // ── Print receipts based on order type ──────────────────────
        try {
          final printService = context.read<PrintService>();

          // All POS orders get a kitchen receipt
          await printService.printKitchenReceiptFromOrder(order);

          // Pickup orders also get a customer receipt (immediate payment assumed)
          if (order.type == 'PICKUP') {
            await printService.printPickupInvoice(order);
            await printService.openCashDrawer();
          }
        } catch (e) {
          debugPrint('⚠️ Print error after order creation: $e');
          if (mounted) {
            final msg = e.toString().replaceFirst('Exception: ', '');
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Row(
                  children: [
                    const Icon(Icons.print_disabled, color: Colors.white, size: 18),
                    const SizedBox(width: 8),
                    Expanded(child: Text('تم الطلب ولكن فشلت الطباعة:\n$msg')),
                  ],
                ),
                backgroundColor: Colors.orange,
                duration: const Duration(seconds: 5),
              ),
            );
          }
        }

        cart.clearCart();

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.check_circle, color: Colors.white, size: 18),
                const SizedBox(width: 8),
                Text(
                  'تم تأكيد الطلب #${order.serialNumber > 0 ? order.serialNumber : ''}',
                ),
              ],
            ),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 2),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('فشل إرسال الطلب، حاول مجدداً'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final restaurantId = auth.currentUser?.restaurantId ?? '';

    return Container(
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: Theme.of(context).dividerColor, width: 1),
        ),
      ),
      child: UnifiedCart(
        restaurantId: restaurantId,
        areas: _areas.isEmpty ? null : _areas,
        isLoading: _isSubmitting,
        onConfirmOrder: _confirmOrder,
        onSearchCustomer: _searchCustomer,
        onGetAreaName: _getAreaName,
        showDineIn: true,
      ),
    );
  }
}

// ignore: unused_element
void unawaited(Future<void> future) {}

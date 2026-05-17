import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/web_order_model.dart';
import '../providers/checkout_provider.dart';
import '../services/customer_socket_service.dart';

class OrderConfirmationScreen extends StatefulWidget {
  final String orderId;
  final String restaurantSlug;

  const OrderConfirmationScreen({
    super.key,
    required this.orderId,
    required this.restaurantSlug,
  });

  @override
  State<OrderConfirmationScreen> createState() =>
      _OrderConfirmationScreenState();
}

class _OrderConfirmationScreenState extends State<OrderConfirmationScreen> {
  Timer? _pollTimer;
  int _pollCount = 0;
  static const _maxPolls = 48;
  StreamSubscription<WebOrder>? _socketSub;

  @override
  void initState() {
    super.initState();
    _connectSocket();
    _startPolling();
  }

  void _connectSocket() {
    CustomerSocketService.connect(
      widget.orderId,
      restaurantSlug: widget.restaurantSlug,
    );
    _socketSub = CustomerSocketService.onOrderStatus.listen((updated) {
      if (!mounted) return;
      final checkout = context.read<CheckoutProvider>();
      if (checkout.placedOrder != null) {
        checkout.placedOrder = updated;
      }
      if (updated.isAccepted || updated.isRejected || updated.isCompleted) {
        _pollTimer?.cancel();
      }
    });
  }

  void _startPolling() {
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (_pollCount >= _maxPolls) {
        _pollTimer?.cancel();
        return;
      }
      _pollCount++;
      if (!mounted) return;
      final checkout = context.read<CheckoutProvider>();
      await checkout.pollOrderStatus(widget.orderId);

      final order = checkout.placedOrder;
      if (order != null &&
          (order.isAccepted || order.isRejected || order.isCompleted)) {
        _pollTimer?.cancel();
      }
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _socketSub?.cancel();
    CustomerSocketService.disconnect();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('تأكيد الطلب'),
        automaticallyImplyLeading: false,
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.home_outlined, color: Colors.white),
            label:
                const Text('الرئيسية', style: TextStyle(color: Colors.white)),
            onPressed: () {
              context.read<CheckoutProvider>().reset();
              context.go('/');
            },
          ),
        ],
      ),
      body: Consumer<CheckoutProvider>(
        builder: (context, checkout, _) {
          final order = checkout.placedOrder;
          if (order == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: Column(
                  children: [
                    _buildStatusCard(order, theme),
                    const SizedBox(height: 16),
                    _buildOrderDetails(order, theme),
                    const SizedBox(height: 16),
                    _buildItemsCard(order, theme),
                    const SizedBox(height: 24),
                    if (!order.isRejected) ...[
                      OutlinedButton.icon(
                        icon: const Icon(Icons.restaurant_menu),
                        label: const Text('طلب مرة أخرى'),
                        onPressed: () {
                          context.read<CheckoutProvider>().reset();
                          if (widget.restaurantSlug.isNotEmpty) {
                            context.go('/restaurant/${widget.restaurantSlug}');
                          } else {
                            context.go('/');
                          }
                        },
                      ),
                    ] else ...[
                      FilledButton.icon(
                        icon: const Icon(Icons.refresh),
                        label: const Text('طلب جديد'),
                        onPressed: () {
                          context.read<CheckoutProvider>().reset();
                          if (widget.restaurantSlug.isNotEmpty) {
                            context.go('/restaurant/${widget.restaurantSlug}');
                          } else {
                            context.go('/');
                          }
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildStatusCard(WebOrder order, ThemeData theme) {
    final (icon, color, title, subtitle) = _statusInfo(order);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: color.withAlpha(20),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 56, color: color),
            ),
            const SizedBox(height: 16),
            Text(title,
                style: theme.textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.bold, color: color)),
            const SizedBox(height: 8),
            Text(subtitle,
                style: TextStyle(color: Colors.grey[600]),
                textAlign: TextAlign.center),
            if (order.isPending) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Text('جار انتظار موافقة المطعم...',
                  style: TextStyle(color: Colors.grey[500], fontSize: 12)),
            ],
          ],
        ),
      ),
    );
  }

  (IconData, Color, String, String) _statusInfo(WebOrder order) {
    if (order.isPending) {
      return (
        Icons.hourglass_top,
        Colors.orange,
        'في انتظار التأكيد',
        'سيتم تأكيد طلبك من قِبل المطعم قريباً',
      );
    }
    if (order.isAccepted) {
      return (
        Icons.check_circle,
        Colors.green,
        'تم قبول طلبك!',
        'جار تجهيز طلبك وإرساله',
      );
    }
    if (order.isRejected) {
      return (
        Icons.cancel,
        Colors.red,
        'تم رفض الطلب',
        order.rejectionReason ?? 'عذراً، لم يتمكن المطعم من قبول طلبك',
      );
    }
    return (
      Icons.done_all,
      Colors.teal,
      'تم استلام الطلب',
      'شكراً لطلبك',
    );
  }

  Widget _buildOrderDetails(WebOrder order, ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('تفاصيل الطلب',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const Divider(),
            if (order.orderNumber.isNotEmpty)
              _detailRow('رقم الطلب', '#${order.orderNumber}', theme),
            _detailRow('الاسم', order.customerName, theme),
            _detailRow('الهاتف', order.customerPhone, theme),
            if (order.deliveryAddress != null &&
                order.deliveryAddress!.isNotEmpty)
              _detailRow('العنوان', order.deliveryAddress!, theme),
            if (order.deliveryFee > 0)
              _detailRow('رسوم التوصيل',
                  '${order.deliveryFee.toStringAsFixed(0)} ج.م', theme),
            _detailRow(
                'المجموع', '${order.total.toStringAsFixed(0)} ج.م', theme,
                bold: true, color: theme.colorScheme.primary),
          ],
        ),
      ),
    );
  }

  Widget _detailRow(String label, String value, ThemeData theme,
      {bool bold = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Text(label, style: TextStyle(color: Colors.grey[600], fontSize: 13)),
          const Spacer(),
          Text(
            value,
            style: TextStyle(
              fontWeight: bold ? FontWeight.bold : FontWeight.w500,
              fontSize: 13,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildItemsCard(WebOrder order, ThemeData theme) {
    if (order.items.isEmpty) return const SizedBox.shrink();
    return Card(
        child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('الأصناف',
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold)),
          const Divider(),
          ...order.items.map((item) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary,
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: Text(
                          '${item.quantity}',
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.productName,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w500)),
                          if (item.sizeName != null)
                            Text(item.sizeName!,
                                style: TextStyle(
                                    fontSize: 11, color: Colors.grey[500])),
                          if (item.extras.isNotEmpty)
                            Text(
                              item.extras.map((e) => e.extraName).join(', '),
                              style: TextStyle(
                                  fontSize: 11, color: Colors.grey[400]),
                            ),
                        ],
                      ),
                    ),
                    Text(
                      '${item.totalPrice.toStringAsFixed(0)} ج.م',
                      style: TextStyle(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.bold,
                          fontSize: 13),
                    ),
                  ],
                ),
              )),
        ],
      ),
    ));
  }
}

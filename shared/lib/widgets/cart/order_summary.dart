import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/cart_item_model.dart';
import 'package:quickserve_shared/widgets/cart/cart_item_row.dart';

class OrderSummary extends StatelessWidget {
  final List<CartItem> items;
  final double subtotal;
  final double discount;
  final double deliveryFee;
  final double total;
  final bool showDeliveryFee;
  final bool compact;

  const OrderSummary({
    super.key,
    required this.items,
    required this.subtotal,
    this.discount = 0,
    required this.deliveryFee,
    required this.total,
    this.showDeliveryFee = false,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ...items.asMap().entries.map((entry) {
          final item = entry.value;
          if (compact) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(
                        child: Text('${item.productName} x${item.quantity}')),
                    Text('${item.totalPrice.toStringAsFixed(0)} ج.م'),
                  ]),
                  ...item.extras.map((extra) => Padding(
                        padding: const EdgeInsets.only(top: 2, right: 8),
                        child: Row(children: [
                          Expanded(
                            child: Text(
                              '+ ${extra.extraName}'
                              '${extra.quantity > 1 ? ' ×${extra.quantity}' : ''}',
                              style: TextStyle(
                                  fontSize: 11, color: Colors.orange[700]),
                            ),
                          ),
                          Text(
                            // The line's own total, so two helpings do not read
                            // as the price of one.
                            '+${extra.totalPrice.toStringAsFixed(0)} ج.م',
                            style: TextStyle(
                                fontSize: 11, color: Colors.orange[700]),
                          ),
                        ]),
                      )),
                ],
              ),
            );
          }
          return CartItemRow(
              item: entry.value, index: entry.key, compact: true);
        }),
        const Divider(),
        _row('المجموع الفرعي', subtotal),
        if (discount > 0) ...[
          const SizedBox(height: 2),
          _row('الخصم', -discount),
        ],
        if (showDeliveryFee && deliveryFee > 0) ...[
          const SizedBox(height: 2),
          _row('التوصيل', deliveryFee),
        ],
        const Divider(),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const Text('الإجمالي',
              style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: Colors.black87)),
          Text('${total.toStringAsFixed(0)} ج.م',
              style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: Colors.green)),
        ]),
      ],
    );
  }

  Widget _row(String label, double amount) {
    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Text(label, style: TextStyle(color: Colors.grey[600])),
      Text('${amount.toStringAsFixed(0)} ج.م'),
    ]);
  }
}

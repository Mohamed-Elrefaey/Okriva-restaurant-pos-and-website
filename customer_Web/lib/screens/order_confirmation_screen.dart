import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:quickserve_shared/models/web_order_model.dart';
import '../providers/checkout_provider.dart';
import '../services/customer_socket_service.dart';
import '../utils/customer_theme.dart';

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

class _OrderConfirmationScreenState extends State<OrderConfirmationScreen>
    with TickerProviderStateMixin {
  Timer? _pollTimer;
  int _pollCount = 0;
  static const _maxPolls = 48;
  StreamSubscription<WebOrder>? _socketSub;

  late AnimationController _steamController;
  late List<Animation<double>> _steamAnimations;

  @override
  void initState() {
    super.initState();
    _initSteamAnimation();
    _connectSocket();
    _startPolling();
  }

  void _initSteamAnimation() {
    _steamController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat();
    _steamAnimations = List.generate(5, (i) {
      return Tween<double>(begin: 0, end: 1).animate(
        CurvedAnimation(
          parent: _steamController,
          curve: Interval(i * 0.15, 1.0, curve: Curves.easeOut),
        ),
      );
    });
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
    _steamController.dispose();
    _pollTimer?.cancel();
    _socketSub?.cancel();
    CustomerSocketService.disconnect();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CustomerColors.bg,
      body: SafeArea(
        child: Consumer<CheckoutProvider>(
          builder: (context, checkout, _) {
            final order = checkout.placedOrder;
            if (order == null) {
              return const Center(
                child: CircularProgressIndicator(
                    color: CustomerColors.primary),
              );
            }
            return SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 600),
                  child: Column(
                    children: [
                      _buildHeader(order),
                      const SizedBox(height: 24),
                      _buildStatusTracker(order),
                      const SizedBox(height: 24),
                      _buildOrderDetails(order),
                      const SizedBox(height: 16),
                      _buildItemsCard(order),
                      const SizedBox(height: 24),
                      _buildActions(order),
                      const SizedBox(height: 32),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildHeader(WebOrder order) {
    final isConfirmed =
        order.isAccepted || order.isCompleted;
    return Column(
      children: [
        SizedBox(
          height: 100,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (order.isPending)
                ..._buildSteamParticles(),
              Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: isConfirmed
                      ? CustomerColors.secondary.withAlpha(25)
                      : order.isRejected
                          ? CustomerColors.error.withAlpha(25)
                          : CustomerColors.primary.withAlpha(25),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isConfirmed
                        ? CustomerColors.secondary.withAlpha(80)
                        : order.isRejected
                            ? CustomerColors.error.withAlpha(80)
                            : CustomerColors.primary.withAlpha(80),
                    width: 2,
                  ),
                ),
                child: isConfirmed
                    ? Icon(Icons.check_circle_rounded,
                        size: 44, color: CustomerColors.secondary)
                    : order.isRejected
                        ? Icon(Icons.cancel_rounded,
                            size: 44, color: CustomerColors.error)
                        : Icon(Icons.hourglass_top_rounded,
                            size: 44, color: CustomerColors.primary),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          isConfirmed
              ? 'تم تأكيد الطلب!'
              : order.isRejected
                  ? 'تم رفض الطلب'
                  : 'في انتظار التأكيد',
          style: GoogleFonts.getFont(
            CustomerFonts.displayFont,
            fontSize: CustomerFonts.headlineSm,
            fontWeight: FontWeight.w700,
            color: isConfirmed
                ? CustomerColors.secondary
                : order.isRejected
                    ? CustomerColors.error
                    : CustomerColors.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          order.isRejected
              ? (order.rejectionReason ??
                  'عذراً، لم يتمكن المطعم من قبول طلبك')
              : isConfirmed
                  ? 'سيتم تجهيز طلبك وإرساله'
                  : 'سيتم تأكيد طلبك من قِبل المطعم قريباً',
          style: GoogleFonts.getFont(
            CustomerFonts.bodyFont,
            fontSize: CustomerFonts.bodyLg,
            color: CustomerColors.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  List<Widget> _buildSteamParticles() {
    return List.generate(5, (i) {
      return AnimatedBuilder(
        animation: _steamAnimations[i],
        builder: (context, child) {
          final progress = _steamAnimations[i].value;
          final randomOffset = math.sin(i * 1.5 + progress * 4) * 15;
          return Positioned(
            top: 80 - (progress * 60),
            left: 40 + randomOffset,
            child: Opacity(
              opacity: (1 - progress) * 0.4,
              child: Container(
                width: 4 + (i % 3) * 2,
                height: 4 + (i % 3) * 2,
                decoration: BoxDecoration(
                  color: CustomerColors.primary.withAlpha(60),
                  shape: BoxShape.circle,
                ),
              ),
            ),
          );
        },
      );
    });
  }

  Widget _buildStatusTracker(WebOrder order) {
    final steps = [
      _StepData('تم الاستلام', Icons.receipt_rounded, true),
      _StepData(
        'قيد المراجعة',
        Icons.rate_review_outlined,
        !order.isPending,
      ),
      _StepData(
        'تم التأكيد',
        Icons.check_circle_rounded,
        order.isAccepted || order.isCompleted,
      ),
    ];

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: CustomerColors.surfaceContainer,
        borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd),
        border: Border.all(
          color: CustomerColors.outline.withAlpha(30),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              for (int i = 0; i < steps.length; i++) ...[
                if (i > 0)
                  Expanded(
                    child: Container(
                      height: 2,
                      color: steps[i].isDone
                          ? CustomerColors.secondary
                          : CustomerColors.outlineVariant.withAlpha(60),
                    ),
                  ),
                _StepCircle(data: steps[i]),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: steps.map((s) {
              return Expanded(
                child: Text(
                  s.label,
                  style: GoogleFonts.getFont(
                    CustomerFonts.bodyFont,
                    fontSize: CustomerFonts.labelSm,
                    fontWeight:
                        s.isDone ? FontWeight.w600 : FontWeight.w500,
                    color: s.isDone
                        ? CustomerColors.secondary
                        : CustomerColors.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderDetails(WebOrder order) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: CustomerColors.surfaceContainer,
        borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd),
        border: Border.all(
          color: CustomerColors.outline.withAlpha(30),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.article_outlined,
                  size: 16, color: CustomerColors.primary),
              const SizedBox(width: 8),
              Text(
                'تفاصيل الطلب',
                style: GoogleFonts.getFont(
                  CustomerFonts.bodyFont,
                  fontSize: CustomerFonts.bodyLg,
                  fontWeight: FontWeight.w600,
                  color: CustomerColors.onSurface,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(
              color: CustomerColors.outlineVariant.withAlpha(40)),
          const SizedBox(height: 4),
          if (order.orderNumber.isNotEmpty)
            _detailRow('رقم الطلب', '#${order.orderNumber}'),
          _detailRow('الاسم', order.customerName),
          _detailRow('الهاتف', order.customerPhone),
          if (order.deliveryAddress != null &&
              order.deliveryAddress!.isNotEmpty)
            _detailRow('العنوان', order.deliveryAddress!),
          if (order.deliveryFee > 0)
            _detailRow('رسوم التوصيل',
                '${order.deliveryFee.toStringAsFixed(0)} ج.م'),
          const SizedBox(height: 4),
          Divider(
              color: CustomerColors.outlineVariant.withAlpha(40)),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'المجموع',
                  style: GoogleFonts.getFont(
                    CustomerFonts.bodyFont,
                    fontSize: CustomerFonts.titleSm,
                    fontWeight: FontWeight.w700,
                    color: CustomerColors.onSurface,
                  ),
                ),
                Text(
                  '${order.total.toStringAsFixed(0)} ج.م',
                  style: GoogleFonts.getFont(
                    CustomerFonts.displayFont,
                    fontSize: CustomerFonts.titleMd,
                    fontWeight: FontWeight.w700,
                    color: CustomerColors.tertiary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Text(
            label,
            style: GoogleFonts.getFont(
              CustomerFonts.bodyFont,
              fontSize: CustomerFonts.bodyMd,
              color: CustomerColors.onSurfaceVariant,
            ),
          ),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              style: GoogleFonts.getFont(
                CustomerFonts.bodyFont,
                fontSize: CustomerFonts.bodyMd,
                fontWeight: FontWeight.w600,
                color: CustomerColors.onSurface,
              ),
              textAlign: TextAlign.left,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildItemsCard(WebOrder order) {
    if (order.items.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: CustomerColors.surfaceContainer,
        borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd),
        border: Border.all(
          color: CustomerColors.outline.withAlpha(30),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.receipt_long_rounded,
                  size: 16, color: CustomerColors.primary),
              const SizedBox(width: 8),
              Text(
                'الأصناف',
                style: GoogleFonts.getFont(
                  CustomerFonts.bodyFont,
                  fontSize: CustomerFonts.bodyLg,
                  fontWeight: FontWeight.w600,
                  color: CustomerColors.onSurface,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(
              color: CustomerColors.outlineVariant.withAlpha(40)),
          ...order.items.map((item) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: CustomerColors.primary.withAlpha(25),
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: Text(
                          '${item.quantity}',
                          style: GoogleFonts.getFont(
                            CustomerFonts.bodyFont,
                            fontSize: CustomerFonts.labelSm,
                            fontWeight: FontWeight.w700,
                            color: CustomerColors.primary,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.productName,
                            style: GoogleFonts.getFont(
                              CustomerFonts.bodyFont,
                              fontSize: CustomerFonts.bodyMd,
                              fontWeight: FontWeight.w600,
                              color: CustomerColors.onSurface,
                            ),
                          ),
                          if (item.sizeName != null)
                            Text(
                              item.sizeName!,
                              style: GoogleFonts.getFont(
                                CustomerFonts.bodyFont,
                                fontSize: CustomerFonts.bodySm,
                                color: CustomerColors.onSurfaceVariant,
                              ),
                            ),
                          if (item.extras.isNotEmpty)
                            Text(
                              item.extras
                                  .map((e) => e.extraName)
                                  .join(', '),
                              style: GoogleFonts.getFont(
                                CustomerFonts.bodyFont,
                                fontSize: CustomerFonts.bodySm,
                                color:
                                    CustomerColors.tertiary.withAlpha(180),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                    Text(
                      '${item.totalPrice.toStringAsFixed(0)} ج.م',
                      style: GoogleFonts.getFont(
                        CustomerFonts.displayFont,
                        fontSize: CustomerFonts.bodyMd,
                        fontWeight: FontWeight.w700,
                        color: CustomerColors.tertiary,
                      ),
                    ),
                  ],
                ),
              )),
        ],
      ),
    );
  }

  Widget _buildActions(WebOrder order) {
    return Column(
      children: [
        Row(
          children: [
            if (!order.isRejected) ...[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    context.read<CheckoutProvider>().reset();
                    context.go('/');
                  },
                  icon: const Icon(Icons.home_rounded, size: 18),
                  label: Text(
                    'الرئيسية',
                    style: GoogleFonts.getFont(
                      CustomerFonts.bodyFont,
                      fontSize: CustomerFonts.bodyMd,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    context.read<CheckoutProvider>().reset();
                    if (widget.restaurantSlug.isNotEmpty) {
                      context.go('/restaurant/${widget.restaurantSlug}');
                    } else {
                      context.go('/');
                    }
                  },
                  icon: const Icon(Icons.restaurant_menu_rounded, size: 18),
                  label: Text(
                    'طلب مرة أخرى',
                    style: GoogleFonts.getFont(
                      CustomerFonts.bodyFont,
                      fontSize: CustomerFonts.bodyMd,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ] else ...[
              Expanded(
                child: FilledButton.icon(
                  onPressed: () {
                    context.read<CheckoutProvider>().reset();
                    if (widget.restaurantSlug.isNotEmpty) {
                      context.go('/restaurant/${widget.restaurantSlug}');
                    } else {
                      context.go('/');
                    }
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                  label: Text(
                    'طلب جديد',
                    style: GoogleFonts.getFont(
                      CustomerFonts.bodyFont,
                      fontSize: CustomerFonts.bodyMd,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        TextButton.icon(
          onPressed: () {
            // Contact support - could open phone or chat
          },
          icon: Icon(Icons.headset_mic_outlined,
              size: 18, color: CustomerColors.onSurfaceVariant),
          label: Text(
            'تواصل مع الدعم',
            style: GoogleFonts.getFont(
              CustomerFonts.bodyFont,
              fontSize: CustomerFonts.bodyMd,
              fontWeight: FontWeight.w500,
              color: CustomerColors.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

class _StepData {
  final String label;
  final IconData icon;
  final bool isDone;

  const _StepData(this.label, this.icon, this.isDone);
}

class _StepCircle extends StatelessWidget {
  final _StepData data;

  const _StepCircle({required this.data});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: data.isDone
            ? CustomerColors.secondary.withAlpha(25)
            : CustomerColors.surfaceContainerHigh,
        shape: BoxShape.circle,
        border: Border.all(
          color: data.isDone
              ? CustomerColors.secondary
              : CustomerColors.outlineVariant.withAlpha(80),
          width: 2,
        ),
      ),
      child: data.isDone
          ? Icon(Icons.check_rounded,
              size: 18, color: CustomerColors.secondary)
          : Icon(data.icon,
              size: 16,
              color: CustomerColors.onSurfaceVariant.withAlpha(150)),
    );
  }
}

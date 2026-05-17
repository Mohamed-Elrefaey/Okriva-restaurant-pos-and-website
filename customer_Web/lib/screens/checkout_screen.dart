import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/display_product.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/widgets/cart/cart_item_row.dart';
import '../providers/checkout_provider.dart';
import '../providers/restaurant_menu_provider.dart';
import '../services/customer_api_service.dart';

// Egyptian mobile numbers: 01 followed by 9 digits (carriers 0,1,2,5)
final _egyptPhoneRegex = RegExp(r'^01[0125][0-9]{8}$');

class CheckoutScreen extends StatefulWidget {
  final String restaurantSlug;

  const CheckoutScreen({super.key, required this.restaurantSlug});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _addressController = TextEditingController();
  final _notesController = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final cart = context.read<CartProvider>();
      _nameController.text = cart.customerName;
      _phoneController.text = cart.customerPhone;

      final checkout = context.read<CheckoutProvider>();
      checkout.loadAvailableAreas(widget.restaurantSlug);
      checkout.loadAcceptingBranches(widget.restaurantSlug);
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _addressController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  // ── Order submission ────────────────────────────────────────────────────────

  Future<void> _placeOrder() async {
    if (!_formKey.currentState!.validate()) return;

    final checkout = context.read<CheckoutProvider>();

    if (checkout.isDelivery && checkout.selectedArea == null) {
      _showSnack('يرجى اختيار منطقة التوصيل');
      return;
    }
    if (!checkout.isDelivery && checkout.selectedBranch == null) {
      _showSnack('يرجى اختيار الفرع');
      return;
    }
    if (checkout.isDelivery && _addressController.text.trim().isEmpty) {
      _showSnack('يرجى إدخال العنوان المفصل');
      return;
    }

    final availability = await checkout.validateCart();
    if (!mounted) return;
    if (availability == null) {
      _showSnack(checkout.error ?? 'تعذر التحقق من الطلب');
      return;
    }

    if (!availability.available) {
      if (availability.unavailableProducts.isNotEmpty) {
        await _showUnavailableDialog(availability, checkout);
        return;
      }
      _showSnack(availability.message ?? 'بعض المنتجات غير متوفرة');
      return;
    }

    final order = await checkout.placeOrder(
      restaurantSlug: widget.restaurantSlug,
      customerName: _nameController.text.trim(),
      customerPhone: _phoneController.text.trim(),
      deliveryAddress: checkout.isDelivery ? _addressController.text.trim() : null,
      notes: _notesController.text.trim(),
    );

    if (!mounted) return;

    if (order != null) {
      context.read<CartProvider>().clearCart();
      context.go('/order/${order.id}?slug=${widget.restaurantSlug}');
    } else {
      final err = checkout.error ?? 'حدث خطأ في تقديم الطلب';
      debugPrint('❌ Order failed: $err');
      _showSnack(err);
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _showUnavailableDialog(
      AvailabilityResult availability, CheckoutProvider checkout) async {
    final names =
        availability.unavailableProducts.map((p) => p['name'] ?? '').toList();
    final isDelivery = checkout.isDelivery;

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('منتجات غير متوفرة'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isDelivery
                    ? 'المنتجات التالية غير متوفرة في منطقة التوصيل المختارة:'
                    : 'المنتجات التالية غير متوفرة في الفرع المختار:',
              ),
              const SizedBox(height: 8),
              ...names.map((n) => Padding(
                    padding: const EdgeInsets.only(right: 8, bottom: 4),
                    child: Row(
                      children: [
                        const Icon(Icons.remove_circle,
                            size: 14, color: Colors.red),
                        const SizedBox(width: 6),
                        Expanded(child: Text(n)),
                      ],
                    ),
                  )),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'cancel'),
              child: const Text('إلغاء'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'change'),
              child: Text(isDelivery ? 'تغيير المنطقة' : 'تغيير الفرع'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'remove'),
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              child: const Text('إزالة المنتجات'),
            ),
          ],
        ),
      ),
    );

    if (!mounted) return;
    if (action == 'remove') {
      final cart = context.read<CartProvider>();
      final ids = availability.unavailableProducts
          .map((p) => p['id']?.toString() ?? '')
          .toSet();
      cart.removeItemsByProductId(ids);
      if (cart.isEmpty) {
        context.go('/restaurant/${widget.restaurantSlug}');
      }
    } else if (action == 'change') {
      if (isDelivery) {
        checkout.selectArea(null);
      } else {
        checkout.selectBranch(null);
      }
    }
  }

  // ── Build ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('إتمام الطلب'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.go('/restaurant/${widget.restaurantSlug}'),
        ),
      ),
      body: Consumer2<CartProvider, CheckoutProvider>(
        builder: (context, cart, checkout, _) {
          if (cart.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.shopping_cart_outlined,
                      size: 64, color: Colors.grey[300]),
                  const SizedBox(height: 16),
                  Text('السلة فارغة',
                      style:
                          TextStyle(color: Colors.grey[500], fontSize: 18)),
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: () =>
                        context.go('/restaurant/${widget.restaurantSlug}'),
                    child: const Text('تصفح القائمة'),
                  ),
                ],
              ),
            );
          }

          return LayoutBuilder(builder: (context, constraints) {
            if (constraints.maxWidth > 800) {
              return _buildWideLayout(context, theme, cart, checkout);
            }
            return _buildNarrowLayout(context, theme, cart, checkout);
          });
        },
      ),
    );
  }

  Widget _buildWideLayout(BuildContext context, ThemeData theme,
      CartProvider cart, CheckoutProvider checkout) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 5,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: _buildForm(context, theme, checkout),
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          flex: 3,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: _buildCartSummary(context, theme, cart, checkout),
          ),
        ),
      ],
    );
  }

  Widget _buildNarrowLayout(BuildContext context, ThemeData theme,
      CartProvider cart, CheckoutProvider checkout) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          _buildCartSummary(context, theme, cart, checkout),
          const SizedBox(height: 16),
          _buildForm(context, theme, checkout),
        ],
      ),
    );
  }

  // ── Cart summary ────────────────────────────────────────────────────────────

  Widget _buildCartSummary(BuildContext context, ThemeData theme,
      CartProvider cart, CheckoutProvider checkout) {
    final menuProvider = context.read<RestaurantMenuProvider>();
    final productMap = <String, DisplayProduct>{
      for (final p in menuProvider.products) p.id: p,
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('ملخص الطلب',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            ...cart.items.asMap().entries.map((entry) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: CartItemRow(
                    item: entry.value,
                    index: entry.key,
                    displayProduct: productMap[entry.value.productId],
                  ),
                )),
            const Divider(),
            _buildPriceLine('الإجمالي الفرعي', cart.subtotal, theme),
            if (checkout.isDelivery && checkout.selectedArea != null)
              _buildPriceLine(
                  'رسوم التوصيل', checkout.selectedArea!.deliveryFee, theme),
            if (!checkout.isDelivery)
              _buildPriceLine('رسوم التوصيل', 0, theme, note: 'مجاناً'),
            const Divider(),
            _buildPriceLine('الإجمالي', cart.total, theme, bold: true),
          ],
        ),
      ),
    );
  }

  Widget _buildPriceLine(String label, double amount, ThemeData theme,
      {bool bold = false, String? note}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Text(label,
              style: TextStyle(
                  fontWeight: bold ? FontWeight.bold : FontWeight.normal,
                  fontSize: bold ? 15 : 13)),
          const Spacer(),
          if (note != null)
            Text(note,
                style: TextStyle(
                    color: Colors.green[600],
                    fontSize: 12,
                    fontWeight: FontWeight.w500))
          else
            Text(
              '${amount.toStringAsFixed(0)} ج.م',
              style: TextStyle(
                fontWeight: bold ? FontWeight.bold : FontWeight.normal,
                fontSize: bold ? 15 : 13,
                color: bold ? theme.colorScheme.primary : null,
              ),
            ),
        ],
      ),
    );
  }

  // ── Form ────────────────────────────────────────────────────────────────────

  Widget _buildForm(
      BuildContext context, ThemeData theme, CheckoutProvider checkout) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildOrderTypeSelector(theme, checkout),
          const SizedBox(height: 12),
          _buildCustomerInfoCard(theme),
          const SizedBox(height: 12),
          if (checkout.isDelivery)
            _buildDeliveryCard(theme, checkout)
          else
            _buildPickupCard(theme, checkout),
          const SizedBox(height: 12),
          _buildNotesCard(theme),
          const SizedBox(height: 24),
          _buildSubmitButton(checkout),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  // ── Order type selector ─────────────────────────────────────────────────────

  Widget _buildOrderTypeSelector(ThemeData theme, CheckoutProvider checkout) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('طريقة الطلب',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _OrderTypeButton(
                    icon: Icons.delivery_dining,
                    label: 'توصيل',
                    selected: checkout.isDelivery,
                    onTap: () => checkout.setOrderType(OrderType.delivery),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _OrderTypeButton(
                    icon: Icons.storefront_outlined,
                    label: 'استلام',
                    selected: !checkout.isDelivery,
                    onTap: () {
                      checkout.setOrderType(OrderType.pickup);
                      checkout.loadAcceptingBranches(widget.restaurantSlug);
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ── Customer info (always visible) ─────────────────────────────────────────

  Widget _buildCustomerInfoCard(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('بيانات العميل',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            TextFormField(
              controller: _nameController,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'الاسم *',
                prefixIcon: Icon(Icons.person_outline),
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'الاسم مطلوب' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _phoneController,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'رقم الهاتف *',
                prefixIcon: Icon(Icons.phone_outlined),
                hintText: '01XXXXXXXXX',
              ),
              validator: (v) {
                if (v == null || v.trim().isEmpty) return 'رقم الهاتف مطلوب';
                if (!_egyptPhoneRegex.hasMatch(v.trim())) {
                  return 'رقم هاتف مصري غير صحيح (مثال: 01012345678)';
                }
                return null;
              },
            ),
          ],
        ),
      ),
    );
  }

  // ── Delivery-specific card ──────────────────────────────────────────────────

  Widget _buildDeliveryCard(ThemeData theme, CheckoutProvider checkout) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.delivery_dining,
                    color: theme.colorScheme.primary, size: 20),
                const SizedBox(width: 8),
                Text('بيانات التوصيل',
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold)),
              ],
            ),
            const SizedBox(height: 16),

            // Area dropdown
            if (checkout.isLoadingAreas)
              const Center(child: CircularProgressIndicator())
            else if (checkout.availableAreas.isEmpty)
              _buildNoAreasWarning()
            else
              _buildAreaDropdown(checkout, theme),

            const SizedBox(height: 12),

            // Detailed address — always visible for delivery
            TextFormField(
              controller: _addressController,
              maxLines: 2,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'العنوان المفصل *',
                prefixIcon: Padding(
                  padding: EdgeInsets.only(bottom: 20),
                  child: Icon(Icons.location_on_outlined),
                ),
                hintText: 'الشارع، العمارة، الدور، الشقة، أقرب معلم...',
                alignLabelWithHint: true,
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'العنوان المفصل مطلوب' : null,
            ),

            // Delivery fee + time hint
            if (checkout.selectedArea != null) ...[
              const SizedBox(height: 10),
              _buildAreaInfoChip(checkout.selectedArea!, theme),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildNoAreasWarning() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.orange.withAlpha(20),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.orange.withAlpha(60)),
      ),
      child: const Row(
        children: [
          Icon(Icons.warning_amber, color: Colors.orange, size: 20),
          SizedBox(width: 8),
          Expanded(
            child: Text('لا توجد مناطق توصيل متاحة حالياً'),
          ),
        ],
      ),
    );
  }

  Widget _buildAreaDropdown(CheckoutProvider checkout, ThemeData theme) {
    return DropdownButtonFormField<AreaInfo>(
      value: checkout.selectedArea,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'المنطقة *',
        prefixIcon: Icon(Icons.map_outlined),
      ),
      items: checkout.availableAreas.map((area) {
        return DropdownMenuItem<AreaInfo>(
          value: area,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(area.displayName, overflow: TextOverflow.ellipsis),
                    Text(
                      area.branchName,
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.grey[500],
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                area.deliveryFee > 0
                    ? '${area.deliveryFee.toStringAsFixed(0)} ج.م'
                    : 'مجاناً',
                style: TextStyle(
                  color: area.deliveryFee > 0
                      ? theme.colorScheme.primary
                      : Colors.green,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        );
      }).toList(),
      onChanged: (area) => checkout.selectArea(area),
      validator: (v) => v == null ? 'يرجى اختيار المنطقة' : null,
    );
  }

  Widget _buildAreaInfoChip(AreaInfo area, ThemeData theme) {
    return Wrap(
      spacing: 8,
      children: [
        Chip(
          avatar: Icon(Icons.store,
              size: 14, color: theme.colorScheme.secondary),
          label: Text(area.branchName,
              style: const TextStyle(fontSize: 12)),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
        ),
        Chip(
          avatar: Icon(Icons.local_shipping_outlined,
              size: 14, color: theme.colorScheme.primary),
          label: Text(
            area.deliveryFee > 0
                ? 'التوصيل: ${area.deliveryFee.toStringAsFixed(0)} ج.م'
                : 'توصيل مجاني',
            style: const TextStyle(fontSize: 12),
          ),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
        ),
        if (area.estimatedTime != null)
          Chip(
            avatar: Icon(Icons.schedule,
                size: 14, color: theme.colorScheme.secondary),
            label: Text('~${area.estimatedTime} دقيقة',
                style: const TextStyle(fontSize: 12)),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
          ),
      ],
    );
  }

  // ── Pickup-specific card ────────────────────────────────────────────────────

  Widget _buildPickupCard(ThemeData theme, CheckoutProvider checkout) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.storefront_outlined,
                    color: theme.colorScheme.primary, size: 20),
                const SizedBox(width: 8),
                Text('اختر الفرع',
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold)),
              ],
            ),
            const SizedBox(height: 16),

            if (checkout.isLoadingBranches)
              const Center(child: CircularProgressIndicator())
            else if (checkout.acceptingBranches.isEmpty)
              _buildNoBranchesWarning()
            else
              _buildBranchDropdown(checkout, theme),

            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer.withAlpha(60),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline,
                      size: 16, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'سيتم إرسال موقع الفرع إليك بعد تأكيد الطلب',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNoBranchesWarning() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.orange.withAlpha(20),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.orange.withAlpha(60)),
      ),
      child: const Row(
        children: [
          Icon(Icons.warning_amber, color: Colors.orange, size: 20),
          SizedBox(width: 8),
          Expanded(
            child: Text('لا توجد فروع تستقبل طلبات حالياً'),
          ),
        ],
      ),
    );
  }

  Widget _buildBranchDropdown(CheckoutProvider checkout, ThemeData theme) {
    return DropdownButtonFormField<BranchSummary>(
      value: checkout.selectedBranch,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'الفرع *',
        prefixIcon: Icon(Icons.storefront_outlined),
      ),
      items: checkout.acceptingBranches.map((branch) {
        return DropdownMenuItem<BranchSummary>(
          value: branch,
          child: Row(
            children: [
              if (branch.isMain)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Icon(Icons.star, size: 14,
                      color: theme.colorScheme.primary),
                ),
              Expanded(
                  child: Text(branch.displayName,
                      overflow: TextOverflow.ellipsis)),
            ],
          ),
        );
      }).toList(),
      onChanged: (branch) => checkout.selectBranch(branch),
      validator: (v) => v == null ? 'يرجى اختيار الفرع' : null,
    );
  }

  // ── Notes ───────────────────────────────────────────────────────────────────

  Widget _buildNotesCard(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('ملاحظات (اختياري)',
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            TextFormField(
              controller: _notesController,
              maxLines: 2,
              decoration: const InputDecoration(
                hintText: 'ملاحظات على الطلب...',
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Submit button ───────────────────────────────────────────────────────────

  Widget _buildSubmitButton(CheckoutProvider checkout) {
    final busy = checkout.isPlacingOrder || checkout.isValidating;
    return SizedBox(
      height: 54,
      child: FilledButton.icon(
        onPressed: busy ? null : _placeOrder,
        icon: busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    color: Colors.white, strokeWidth: 2),
              )
            : const Icon(Icons.check_circle_outline),
        label: Text(
          checkout.isPlacingOrder
              ? 'جار تقديم الطلب...'
              : checkout.isValidating
                  ? 'جار التحقق...'
                  : 'تأكيد الطلب',
          style: const TextStyle(fontSize: 16),
        ),
      ),
    );
  }
}

// ── Order type toggle button ────────────────────────────────────────────────

class _OrderTypeButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _OrderTypeButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: selected
            ? theme.colorScheme.primary
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: selected
              ? theme.colorScheme.primary
              : theme.colorScheme.outlineVariant,
          width: selected ? 2 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 20,
                color: selected ? Colors.white : theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  color: selected
                      ? Colors.white
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

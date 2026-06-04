import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import '../providers/checkout_provider.dart';
import '../services/customer_api_service.dart';
import '../utils/customer_theme.dart';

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
      debugPrint('CheckoutScreen: loading data for slug=${widget.restaurantSlug}');
      checkout.loadAvailableAreas(widget.restaurantSlug, forceRefresh: true);
      checkout.loadAcceptingBranches(widget.restaurantSlug, forceRefresh: true);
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
      deliveryAddress:
          checkout.isDelivery ? _addressController.text.trim() : null,
      notes: _notesController.text.trim(),
    );
    if (!mounted) return;
    if (order != null) {
      context.read<CartProvider>().clearCart();
      context.go('/order/${order.id}?slug=${widget.restaurantSlug}');
    } else {
      _showSnack(checkout.error ?? 'حدث خطأ في تقديم الطلب');
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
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
          backgroundColor: CustomerColors.surfaceContainer,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd),
          ),
          title: Text(
            'منتجات غير متوفرة',
            style: GoogleFonts.getFont(
              CustomerFonts.displayFont,
              fontSize: CustomerFonts.titleMd,
              fontWeight: FontWeight.w700,
              color: CustomerColors.onSurface,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isDelivery
                    ? 'المنتجات التالية غير متوفرة في منطقة التوصيل المختارة:'
                    : 'المنتجات التالية غير متوفرة في الفرع المختار:',
                style: GoogleFonts.getFont(
                  CustomerFonts.bodyFont,
                  fontSize: CustomerFonts.bodyMd,
                  color: CustomerColors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              ...names.map((n) => Padding(
                    padding: const EdgeInsets.only(right: 8, bottom: 4),
                    child: Row(
                      children: [
                        Icon(Icons.remove_circle_rounded,
                            size: 14, color: CustomerColors.error),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            n,
                            style: GoogleFonts.getFont(
                              CustomerFonts.bodyFont,
                              fontSize: CustomerFonts.bodyMd,
                              color: CustomerColors.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'cancel'),
              child: Text(
                'إلغاء',
                style: GoogleFonts.getFont(
                  CustomerFonts.bodyFont,
                  fontSize: CustomerFonts.bodyMd,
                  fontWeight: FontWeight.w600,
                  color: CustomerColors.onSurfaceVariant,
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'change'),
              child: Text(
                isDelivery ? 'تغيير المنطقة' : 'تغيير الفرع',
                style: GoogleFonts.getFont(
                  CustomerFonts.bodyFont,
                  fontSize: CustomerFonts.bodyMd,
                  fontWeight: FontWeight.w600,
                  color: CustomerColors.primary,
                ),
              ),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'remove'),
              style: FilledButton.styleFrom(
                backgroundColor: CustomerColors.primary,
              ),
              child: Text(
                'إزالة المنتجات',
                style: GoogleFonts.getFont(
                  CustomerFonts.bodyFont,
                  fontSize: CustomerFonts.bodyMd,
                  fontWeight: FontWeight.w600,
                  color: CustomerColors.onPrimary,
                ),
              ),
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CustomerColors.bg,
      appBar: AppBar(
        backgroundColor: CustomerColors.surfaceContainerLow,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: Icon(
            Icons.arrow_back_rounded,
            color: CustomerColors.onSurface,
          ),
          onPressed: () => context.go('/restaurant/${widget.restaurantSlug}'),
        ),
        title: Text(
          'إتمام الطلب',
          style: GoogleFonts.getFont(
            CustomerFonts.displayFont,
            fontSize: CustomerFonts.titleMd,
            fontWeight: FontWeight.w700,
            color: CustomerColors.onSurface,
          ),
        ),
        centerTitle: true,
      ),
      body: Consumer2<CartProvider, CheckoutProvider>(
        builder: (context, cart, checkout, _) {
          if (cart.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: CustomerColors.outlineVariant.withAlpha(30),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.shopping_cart_outlined,
                        size: 64,
                        color:
                            CustomerColors.onSurfaceVariant.withAlpha(100),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'السلة فارغة',
                      style: GoogleFonts.getFont(
                        CustomerFonts.bodyFont,
                        fontSize: CustomerFonts.titleSm,
                        fontWeight: FontWeight.w600,
                        color: CustomerColors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 16),
                    OutlinedButton(
                      onPressed: () =>
                          context.go('/restaurant/${widget.restaurantSlug}'),
                      child: const Text('تصفح القائمة'),
                    ),
                  ],
                ),
              ),
            );
          }
          return LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth > 800) {
                return _buildWideLayout(context, cart, checkout);
              }
              return _buildNarrowLayout(context, cart, checkout);
            },
          );
        },
      ),
    );
  }

  Widget _buildWideLayout(
      BuildContext context, CartProvider cart, CheckoutProvider checkout) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 5,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: _buildCartSummary(context, cart, checkout),
          ),
        ),
        Container(
          width: 1,
          color: CustomerColors.outlineVariant.withAlpha(40),
        ),
        Expanded(
          flex: 5,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: _buildForm(context, checkout),
          ),
        ),
      ],
    );
  }

  Widget _buildNarrowLayout(
      BuildContext context, CartProvider cart, CheckoutProvider checkout) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          _buildForm(context, checkout),
          const SizedBox(height: 16),
          _buildCartSummary(context, cart, checkout),
        ],
      ),
    );
  }

  Widget _buildCartSummary(
      BuildContext context, CartProvider cart, CheckoutProvider checkout) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('أصناف الطلب', Icons.receipt_long_rounded),
        const SizedBox(height: 12),
        ...List.generate(cart.items.length, (index) {
          final item = cart.items[index];
          return _CheckoutCartItem(
            index: index,
            item: item,
          );
        }),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: CustomerColors.surfaceContainer,
            borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd),
            border: Border.all(
              color: CustomerColors.outline.withAlpha(30),
            ),
          ),
          child: Column(
            children: [
              _priceLine('الإجمالي الفرعي', cart.subtotal),
              if (checkout.isDelivery && checkout.selectedArea != null)
                _priceLine(
                    'رسوم التوصيل', checkout.selectedArea!.deliveryFee),
              if (!checkout.isDelivery)
                _priceLine('رسوم التوصيل', 0, note: 'مجاناً'),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Divider(
                  color: CustomerColors.outlineVariant.withAlpha(60),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'الإجمالي',
                    style: GoogleFonts.getFont(
                      CustomerFonts.bodyFont,
                      fontSize: CustomerFonts.titleSm,
                      fontWeight: FontWeight.w700,
                      color: CustomerColors.onSurface,
                    ),
                  ),
                  Text(
                    '${cart.total.toStringAsFixed(0)} ج.م',
                    style: GoogleFonts.getFont(
                      CustomerFonts.displayFont,
                      fontSize: CustomerFonts.titleMd,
                      fontWeight: FontWeight.w700,
                      color: CustomerColors.tertiary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _priceLine(String label, double amount, {String? note}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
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
          if (note != null)
            Text(
              note,
              style: GoogleFonts.getFont(
                CustomerFonts.bodyFont,
                fontSize: CustomerFonts.bodySm,
                fontWeight: FontWeight.w600,
                color: CustomerColors.secondary,
              ),
            )
          else
            Text(
              '${amount.toStringAsFixed(0)} ج.م',
              style: GoogleFonts.getFont(
                CustomerFonts.bodyFont,
                fontSize: CustomerFonts.bodyMd,
                fontWeight: FontWeight.w600,
                color: CustomerColors.onSurface,
              ),
            ),
        ],
      ),
    );
  }

  Widget _sectionHeader(String title, IconData icon) {
    return Row(
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: CustomerColors.primary.withAlpha(25),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 16, color: CustomerColors.primary),
        ),
        const SizedBox(width: 10),
        Text(
          title,
          style: GoogleFonts.getFont(
            CustomerFonts.displayFont,
            fontSize: CustomerFonts.titleSm,
            fontWeight: FontWeight.w700,
            color: CustomerColors.onSurface,
          ),
        ),
      ],
    );
  }

  Widget _buildForm(BuildContext context, CheckoutProvider checkout) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionHeader('بيانات الطلب', Icons.article_outlined),
          const SizedBox(height: 12),
          _buildOrderTypeSelector(context, checkout),
          const SizedBox(height: 12),
          _buildCustomerInfoSection(),
          const SizedBox(height: 12),
          if (checkout.isDelivery)
            _buildDeliverySection(checkout)
          else
            _buildPickupSection(checkout),
          const SizedBox(height: 12),
          _buildNotesField(),
          const SizedBox(height: 24),
          _buildSubmitButton(checkout),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _buildOrderTypeSelector(
      BuildContext context, CheckoutProvider checkout) {
    return Container(
      decoration: BoxDecoration(
        color: CustomerColors.surfaceContainer,
        borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd),
        border: Border.all(
          color: CustomerColors.outline.withAlpha(30),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            Expanded(
              child: _OrderTypeButton(
                icon: Icons.delivery_dining_rounded,
                label: 'توصيل',
                selected: checkout.isDelivery,
                onTap: () => checkout.setOrderType(OrderType.delivery),
              ),
            ),
            const SizedBox(width: 4),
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
      ),
    );
  }

  Widget _buildCustomerInfoSection() {
    return Container(
      decoration: BoxDecoration(
        color: CustomerColors.surfaceContainer,
        borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd),
        border: Border.all(
          color: CustomerColors.outline.withAlpha(30),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.person_outline,
                    size: 16, color: CustomerColors.primary),
                const SizedBox(width: 8),
                Text(
                  'بيانات العميل',
                  style: GoogleFonts.getFont(
                    CustomerFonts.bodyFont,
                    fontSize: CustomerFonts.bodyMd,
                    fontWeight: FontWeight.w600,
                    color: CustomerColors.onSurface,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildTextField(
              controller: _nameController,
              label: 'الاسم *',
              hint: 'الاسم بالكامل',
              icon: Icons.person_outline,
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'الاسم مطلوب' : null,
            ),
            const SizedBox(height: 12),
            _buildTextField(
              controller: _phoneController,
              label: 'رقم الهاتف *',
              hint: '01XXXXXXXXX',
              icon: Icons.phone_outlined,
              keyboardType: TextInputType.phone,
              validator: (v) {
                if (v == null || v.trim().isEmpty) return 'رقم الهاتف مطلوب';
                if (!_egyptPhoneRegex.hasMatch(v.trim())) {
                  return 'رقم هاتف مصري غير صحيح';
                }
                return null;
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeliverySection(CheckoutProvider checkout) {
    return Container(
      decoration: BoxDecoration(
        color: CustomerColors.surfaceContainer,
        borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd),
        border: Border.all(
          color: CustomerColors.outline.withAlpha(30),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.delivery_dining_rounded,
                    size: 16, color: CustomerColors.primary),
                const SizedBox(width: 8),
                Text(
                  'بيانات التوصيل',
                  style: GoogleFonts.getFont(
                    CustomerFonts.bodyFont,
                    fontSize: CustomerFonts.bodyMd,
                    fontWeight: FontWeight.w600,
                    color: CustomerColors.onSurface,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (checkout.isLoadingAreas)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: CircularProgressIndicator(
                      color: CustomerColors.primary),
                ),
              )
            else if (checkout.availableAreas.isEmpty)
              _buildWarningBox('لا توجد مناطق توصيل متاحة حالياً')
            else
              _buildAreaDropdown(checkout),
            const SizedBox(height: 12),
            _buildTextField(
              controller: _addressController,
              label: 'العنوان المفصل *',
              hint: 'الشارع، العمارة، الدور، الشقة...',
              icon: Icons.location_on_outlined,
              maxLines: 2,
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'العنوان مطلوب' : null,
            ),
            if (checkout.selectedArea != null) ...[
              const SizedBox(height: 10),
              _buildAreaInfoRow(checkout.selectedArea!),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPickupSection(CheckoutProvider checkout) {
    return Container(
      decoration: BoxDecoration(
        color: CustomerColors.surfaceContainer,
        borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd),
        border: Border.all(
          color: CustomerColors.outline.withAlpha(30),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.storefront_outlined,
                    size: 16, color: CustomerColors.primary),
                const SizedBox(width: 8),
                Text(
                  'اختر الفرع',
                  style: GoogleFonts.getFont(
                    CustomerFonts.bodyFont,
                    fontSize: CustomerFonts.bodyMd,
                    fontWeight: FontWeight.w600,
                    color: CustomerColors.onSurface,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (checkout.isLoadingBranches)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: CircularProgressIndicator(
                      color: CustomerColors.primary),
                ),
              )
            else if (checkout.acceptingBranches.isEmpty)
              _buildWarningBox('لا توجد فروع تستقبل طلبات حالياً')
            else
              _buildBranchDropdown(checkout),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: CustomerColors.tertiary.withAlpha(15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded,
                      size: 14, color: CustomerColors.tertiary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'سيتم إرسال موقع الفرع إليك بعد تأكيد الطلب',
                      style: GoogleFonts.getFont(
                        CustomerFonts.bodyFont,
                        fontSize: CustomerFonts.bodySm,
                        color: CustomerColors.tertiary.withAlpha(200),
                      ),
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

  Widget _buildWarningBox(String message) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: CustomerColors.tertiary.withAlpha(15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: CustomerColors.tertiary.withAlpha(40),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded,
              size: 18, color: CustomerColors.tertiary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.getFont(
                CustomerFonts.bodyFont,
                fontSize: CustomerFonts.bodySm,
                color: CustomerColors.tertiary.withAlpha(200),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAreaDropdown(CheckoutProvider checkout) {
    return DropdownButtonFormField<AreaInfo>(
      value: checkout.selectedArea,
      isExpanded: true,
      dropdownColor: CustomerColors.surfaceContainerHigh,
      decoration: InputDecoration(
        labelText: 'المنطقة *',
        labelStyle: GoogleFonts.getFont(
          CustomerFonts.bodyFont,
          fontSize: CustomerFonts.bodyMd,
          color: CustomerColors.onSurfaceVariant,
        ),
        prefixIcon: Icon(Icons.map_outlined,
            color: CustomerColors.onSurfaceVariant),
        filled: true,
        fillColor: CustomerColors.surfaceContainerHigh,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
          borderSide: BorderSide(color: CustomerColors.outline.withAlpha(60)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
          borderSide: BorderSide(color: CustomerColors.outline.withAlpha(60)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
          borderSide:
              BorderSide(color: CustomerColors.primary, width: 1.5),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      style: GoogleFonts.getFont(
        CustomerFonts.bodyFont,
        fontSize: CustomerFonts.bodyMd,
        color: CustomerColors.onSurface,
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
                    Text(area.displayName,
                        overflow: TextOverflow.ellipsis),
                    Text(
                      area.branchName,
                      style: GoogleFonts.getFont(
                        CustomerFonts.bodyFont,
                        fontSize: CustomerFonts.bodySm,
                        color: CustomerColors.onSurfaceVariant,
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
                style: GoogleFonts.getFont(
                  CustomerFonts.bodyFont,
                  fontSize: CustomerFonts.bodySm,
                  fontWeight: FontWeight.w600,
                  color: area.deliveryFee > 0
                      ? CustomerColors.primary
                      : CustomerColors.secondary,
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

  Widget _buildAreaInfoRow(AreaInfo area) {
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        _infoChip(
          icon: Icons.store_rounded,
          label: area.branchName,
          color: CustomerColors.secondary,
        ),
        _infoChip(
          icon: Icons.local_shipping_outlined,
          label: area.deliveryFee > 0
              ? 'التوصيل: ${area.deliveryFee.toStringAsFixed(0)} ج.م'
              : 'توصيل مجاني',
          color: CustomerColors.primary,
        ),
        if (area.estimatedTime != null)
          _infoChip(
            icon: Icons.schedule_rounded,
            label: '~${area.estimatedTime} دقيقة',
            color: CustomerColors.tertiary,
          ),
      ],
    );
  }

  Widget _infoChip({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withAlpha(20),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withAlpha(60), width: 0.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: GoogleFonts.getFont(
              CustomerFonts.bodyFont,
              fontSize: CustomerFonts.bodySm,
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBranchDropdown(CheckoutProvider checkout) {
    return DropdownButtonFormField<BranchSummary>(
      value: checkout.selectedBranch,
      isExpanded: true,
      dropdownColor: CustomerColors.surfaceContainerHigh,
      decoration: InputDecoration(
        labelText: 'الفرع *',
        labelStyle: GoogleFonts.getFont(
          CustomerFonts.bodyFont,
          fontSize: CustomerFonts.bodyMd,
          color: CustomerColors.onSurfaceVariant,
        ),
        prefixIcon: Icon(Icons.storefront_outlined,
            color: CustomerColors.onSurfaceVariant),
        filled: true,
        fillColor: CustomerColors.surfaceContainerHigh,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
          borderSide: BorderSide(color: CustomerColors.outline.withAlpha(60)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
          borderSide: BorderSide(color: CustomerColors.outline.withAlpha(60)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
          borderSide:
              BorderSide(color: CustomerColors.primary, width: 1.5),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      style: GoogleFonts.getFont(
        CustomerFonts.bodyFont,
        fontSize: CustomerFonts.bodyMd,
        color: CustomerColors.onSurface,
      ),
      items: checkout.acceptingBranches.map((branch) {
        return DropdownMenuItem<BranchSummary>(
          value: branch,
          child: Row(
            children: [
              if (branch.isMain)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Icon(Icons.star_rounded,
                      size: 14, color: CustomerColors.tertiary),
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

  Widget _buildNotesField() {
    return Container(
      decoration: BoxDecoration(
        color: CustomerColors.surfaceContainer,
        borderRadius: BorderRadius.circular(CustomerSpacing.radiusMd),
        border: Border.all(
          color: CustomerColors.outline.withAlpha(30),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.notes_rounded,
                    size: 16, color: CustomerColors.onSurfaceVariant),
                const SizedBox(width: 8),
                Text(
                  'ملاحظات (اختياري)',
                  style: GoogleFonts.getFont(
                    CustomerFonts.bodyFont,
                    fontSize: CustomerFonts.bodyMd,
                    fontWeight: FontWeight.w600,
                    color: CustomerColors.onSurface,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _buildTextField(
              controller: _notesController,
              label: '',
              hint: 'ملاحظات على الطلب...',
              icon: null,
              maxLines: 2,
              validator: null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData? icon,
    int maxLines = 1,
    TextInputType? keyboardType,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      maxLines: maxLines,
      keyboardType: keyboardType,
      textInputAction: maxLines > 1 ? TextInputAction.newline : TextInputAction.next,
      style: GoogleFonts.getFont(
        CustomerFonts.bodyFont,
        fontSize: CustomerFonts.bodyMd,
        color: CustomerColors.onSurface,
      ),
      decoration: InputDecoration(
        labelText: label.isNotEmpty ? label : null,
        hintText: hint.isNotEmpty ? hint : null,
        hintStyle: GoogleFonts.getFont(
          CustomerFonts.bodyFont,
          fontSize: CustomerFonts.bodyMd,
          color: CustomerColors.onSurfaceVariant.withAlpha(140),
        ),
        prefixIcon: icon != null
            ? Icon(icon,
                size: 18, color: CustomerColors.onSurfaceVariant)
            : null,
        filled: true,
        fillColor: CustomerColors.surfaceContainerHigh,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
          borderSide: BorderSide(color: CustomerColors.outline.withAlpha(60)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
          borderSide: BorderSide(color: CustomerColors.outline.withAlpha(60)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
          borderSide:
              BorderSide(color: CustomerColors.primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
          borderSide: BorderSide(color: CustomerColors.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
          borderSide: BorderSide(color: CustomerColors.error, width: 1.5),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      validator: validator,
    );
  }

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
            : const Icon(Icons.check_circle_rounded),
        label: Text(
          checkout.isPlacingOrder
              ? 'جار تقديم الطلب...'
              : checkout.isValidating
                  ? 'جار التحقق...'
                  : 'تأكيد الطلب',
          style: GoogleFonts.getFont(
            CustomerFonts.bodyFont,
            fontSize: CustomerFonts.bodyLg,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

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
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
        decoration: BoxDecoration(
          color: selected
              ? CustomerColors.primary
              : CustomerColors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 20,
              color: selected
                  ? CustomerColors.onPrimary
                  : CustomerColors.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: GoogleFonts.getFont(
                CustomerFonts.bodyFont,
                fontSize: CustomerFonts.bodyMd,
                fontWeight: FontWeight.w600,
                color: selected
                    ? CustomerColors.onPrimary
                    : CustomerColors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CheckoutCartItem extends StatelessWidget {
  final int index;
  final dynamic item;

  const _CheckoutCartItem({
    required this.index,
    required this.item,
  });

  @override
  Widget build(BuildContext context) {
    final cart = context.read<CartProvider>();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: CustomerColors.surfaceContainer,
        borderRadius: BorderRadius.circular(CustomerSpacing.radiusSm),
        border: Border.all(
          color: CustomerColors.outline.withAlpha(20),
        ),
      ),
      child: Row(
        children: [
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
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (item.sizeNameAr != null && item.sizeNameAr!.isNotEmpty)
                  Text(
                    item.sizeNameAr!,
                    style: GoogleFonts.getFont(
                      CustomerFonts.bodyFont,
                      fontSize: CustomerFonts.bodySm,
                      color: CustomerColors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          Row(
            children: [
              GestureDetector(
                onTap: () => cart.updateQuantity(index, item.quantity - 1),
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: CustomerColors.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: CustomerColors.outline.withAlpha(60),
                    ),
                  ),
                  child: Icon(Icons.remove_rounded,
                      size: 16, color: CustomerColors.onSurfaceVariant),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  '${item.quantity}',
                  style: GoogleFonts.getFont(
                    CustomerFonts.bodyFont,
                    fontSize: CustomerFonts.bodyMd,
                    fontWeight: FontWeight.w700,
                    color: CustomerColors.onSurface,
                  ),
                ),
              ),
              GestureDetector(
                onTap: () => cart.updateQuantity(index, item.quantity + 1),
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: CustomerColors.primary.withAlpha(30),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Icon(Icons.add_rounded,
                      size: 16, color: CustomerColors.primary),
                ),
              ),
            ],
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 64,
            child: Text(
              '${(item.unitPrice * item.quantity).toStringAsFixed(0)} ج.م',
              style: GoogleFonts.getFont(
                CustomerFonts.displayFont,
                fontSize: CustomerFonts.bodyMd,
                fontWeight: FontWeight.w700,
                color: CustomerColors.tertiary,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          GestureDetector(
            onTap: () => cart.removeItem(index),
            child: Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Icon(Icons.delete_outline_rounded,
                  size: 18, color: CustomerColors.error.withAlpha(180)),
            ),
          ),
        ],
      ),
    );
  }
}

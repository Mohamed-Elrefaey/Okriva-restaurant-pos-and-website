import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/area_model.dart';
import 'package:quickserve_shared/models/customer_model.dart';
import 'package:quickserve_shared/models/global_extra_model.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/providers/time_settings_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/widgets/cart/cart_item_row.dart';
import 'package:quickserve_shared/widgets/cart/order_summary.dart';
import '../../utils/log.dart';

typedef OnConfirmOrder = Future<void> Function(Map<String, dynamic> payload);
typedef OnSearchCustomer = Future<Customer?> Function(String phone);
typedef OnAddAddress = Future<void> Function(Customer customer);
typedef OnEditAddress = Future<void> Function(CustomerAddress address);
typedef OnDeleteAddress = Future<void> Function(CustomerAddress address);

class UnifiedCart extends StatefulWidget {
  final String restaurantId;
  final OnConfirmOrder onConfirmOrder;
  final List<Area>? areas;
  final bool isLoading;
  final OnSearchCustomer? onSearchCustomer;
  final OnAddAddress? onAddAddress;
  final OnEditAddress? onEditAddress;
  final OnDeleteAddress? onDeleteAddress;
  final String? Function(String areaId)? onGetAreaName;
  final Future<List<Area>> Function()? onLoadDeliveryAreas;
  final bool showDineIn;
  final bool isShiftActive;

  /// Global extras shown on every cart item's "إضافة +" button.
  /// When non-empty, an extras button appears on each item row.
  final List<GlobalExtra> globalExtras;

  const UnifiedCart({
    super.key,
    required this.restaurantId,
    required this.onConfirmOrder,
    this.areas,
    this.isLoading = false,
    this.onSearchCustomer,
    this.onAddAddress,
    this.onEditAddress,
    this.onDeleteAddress,
    this.onGetAreaName,
    this.onLoadDeliveryAreas,
    this.showDineIn = true,
    this.isShiftActive = true,
    this.globalExtras = const [],
  });

  @override
  State<UnifiedCart> createState() => UnifiedCartState();
}

/// Dropdown value standing for "an address outside every zone we have".
/// Never stored: it is swapped for a null areaId plus a hand-typed fee.
const String _customAreaId = '__custom_area__';

class UnifiedCartState extends State<UnifiedCart> {
  final _notesController = TextEditingController();
  final _addressFieldController = TextEditingController();
  final _phoneController = TextEditingController();
  final _nameController = TextEditingController();
  final _tableNumberController = TextEditingController();
  Timer? _searchDebounce;
  bool _isSearching = false;
  bool _isUserEditing = false;
  bool _customerNotPresent = false;
  CartProvider? _cart;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _cart = context.read<CartProvider>();
      _cart!.addListener(_onCartChanged);
      _syncFromCart(_cart!);
    });
  }

  @override
  void dispose() {
    _cart?.removeListener(_onCartChanged);
    _notesController.dispose();
    _addressFieldController.dispose();
    _phoneController.dispose();
    _nameController.dispose();
    _tableNumberController.dispose();
    _searchDebounce?.cancel();
    super.dispose();
  }

  void _onCartChanged() {
    if (_isUserEditing) return;
    final cart = context.read<CartProvider>();
    // "Customer not present" only applies to takeaway/pickup. Reset it for
    // any other order type (delivery or dine-in) so a value toggled in
    // pickup mode can't leak into a delivery/dine-in order's validation
    // after the user switches type.
    if (!cart.isTakeaway && _customerNotPresent) {
      setState(() => _customerNotPresent = false);
    }
    _syncFromCart(cart);
  }

  void _syncFromCart(CartProvider cart) {
    if (_phoneController.text != cart.customerPhone) {
      _phoneController.text = cart.customerPhone;
    }
    if (_nameController.text != cart.customerName) {
      _nameController.text = cart.customerName;
    }
    if (_notesController.text != (cart.notes ?? '')) {
      _notesController.text = cart.notes ?? '';
    }
    if (cart.selectedAddress != null &&
        _addressFieldController.text != cart.selectedAddress!.address) {
      _addressFieldController.text = cart.selectedAddress!.address;
    }
    if (_tableNumberController.text != (cart.tableNumber ?? '')) {
      _tableNumberController.text = cart.tableNumber ?? '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final cart = context.watch<CartProvider>();
    if (cart.items.isEmpty) return _buildEmptyState(cart);
    return _buildContent(cart);
  }

  Future<void> triggerConfirm() async {
    if (!mounted) return;
    final cart = context.read<CartProvider>();
    await _handleConfirm(cart);
  }

  Widget _buildContent(CartProvider cart) {
    if (!widget.showDineIn && cart.isDineIn) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => cart.setOrderType('TAKEAWAY'));
    }
    return Column(children: [
      if (cart.webOrderId != null)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          color: Colors.blue.shade50,
          child: Row(
            children: [
              Icon(Icons.language, size: 16, color: Colors.blue),
              const SizedBox(width: 8),
              Text('طلب من الويب - قيد المراجعة',
                  style: TextStyle(color: Colors.blue, fontSize: 12)),
            ],
          ),
        ),
      Expanded(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildOrderTypeSelector(cart),
              const SizedBox(height: 16),
              if (widget.showDineIn && cart.isDineIn) ...[
                _buildTableNumberField(cart),
              ] else if (cart.isTakeaway) ...[
                _buildPhoneField(cart, required: true),
                const SizedBox(height: 6),
                _buildNameField(cart, required: true),
                if (cart.customer != null) ...[
                  const SizedBox(height: 6),
                  _buildExistingCustomerBadge(cart),
                ],
                if (cart.customer == null &&
                    cart.customerPhone.length >= 10 &&
                    widget.onSearchCustomer != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: _buildNewCustomerBadge(),
                  ),
                const SizedBox(height: 8),
                _buildCustomerNotPresentCheckbox(),
              ] else ...[
                _buildPhoneField(cart, required: false),
                const SizedBox(height: 6),
                _buildNameField(cart, required: false),
                if (cart.customer != null) ...[
                  const SizedBox(height: 6),
                  _buildExistingCustomerBadge(cart),
                ],
                if (cart.customer == null &&
                    cart.customerPhone.length >= 10 &&
                    widget.onSearchCustomer != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: _buildNewCustomerBadge(),
                  ),
                const SizedBox(height: 6),
                if (cart.customer != null)
                  _buildAddressSection(cart)
                else
                  _buildNewCustomerAddressAction(cart),
                // No "العميل غير متواجد" checkbox for delivery — name/phone
                // are always optional here; only the address is required.
                // The checkbox lives in the takeaway/pickup branch above.
              ],
              const SizedBox(height: 16),
              const Divider(thickness: 2),
              const SizedBox(height: 8),
              ...cart.items.asMap().entries.map((e) => CartItemRow(
                    item: e.value,
                    index: e.key,
                    globalExtras: widget.globalExtras,
                  )),
              const SizedBox(height: 12),
              OrderSummary(
                items: cart.items,
                subtotal: cart.subtotal,
                deliveryFee: cart.deliveryFee,
                total: cart.total,
                showDeliveryFee: cart.isDelivery && cart.deliveryFee > 0,
                compact: true,
              ),
              const SizedBox(height: 12),
              _buildNotesField(cart),
            ],
          ),
        ),
      ),
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!widget.isShiftActive)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding:
                      const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
                  decoration: BoxDecoration(
                    color: Colors.orange.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.orange.shade200),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.warning_amber, size: 16, color: Colors.orange),
                      SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'ابدأ شيفت أولاً لتفعيل الطلبات',
                          style: TextStyle(color: Colors.orange, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  onPressed: widget.isLoading || !widget.isShiftActive
                      ? null
                      : () async {
                          try {
                            await _handleConfirm(cart);
                            if (!mounted) return;
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('خطأ: $e'),
                                  backgroundColor: Colors.red,
                                ),
                              );
                            }
                          }
                        },
                  icon: widget.isLoading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.check_circle, size: 18),
                  label: Text(
                    widget.isLoading ? 'جاري...' : 'تأكيد الطلب',
                    style: const TextStyle(fontSize: 13),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.green,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ]);
  }

  Widget _buildEmptyState(CartProvider cart) {
    final muted = Theme.of(context).colorScheme.onSurface.withAlpha(100);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildOrderTypeSelector(cart),
            const SizedBox(height: 16),
            ..._buildCustomerDetails(cart),
          ],
        ),
      ),
      Expanded(
          child: Center(
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.add_shopping_cart_outlined, size: 64, color: muted),
          const SizedBox(height: 16),
          Text('الفاتورة فارغة', style: TextStyle(color: muted, fontSize: 16)),
          const SizedBox(height: 8),
          Text('اختر المنتجات من القائمة',
              style: TextStyle(color: muted, fontSize: 12)),
        ]),
      )),
    ]);
  }

  List<Widget> _buildCustomerDetails(CartProvider cart) {
    if (widget.showDineIn && cart.isDineIn) {
      return [_buildTableNumberField(cart)];
    }

    if (cart.isTakeaway) {
      return [
        _buildPhoneField(cart, required: true),
        const SizedBox(height: 6),
        _buildNameField(cart, required: true),
        if (cart.customer != null) ...[
          const SizedBox(height: 6),
          _buildExistingCustomerBadge(cart),
        ],
        if (cart.customer == null &&
            cart.customerPhone.length >= 10 &&
            widget.onSearchCustomer != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: _buildNewCustomerBadge(),
          ),
        const SizedBox(height: 8),
        _buildCustomerNotPresentCheckbox(),
      ];
    }

    return [
      _buildPhoneField(cart, required: false),
      const SizedBox(height: 6),
      _buildNameField(cart, required: false),
      if (cart.customer != null) ...[
        const SizedBox(height: 6),
        _buildExistingCustomerBadge(cart),
      ],
      if (cart.customer == null &&
          cart.customerPhone.length >= 10 &&
          widget.onSearchCustomer != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: _buildNewCustomerBadge(),
        ),
      const SizedBox(height: 6),
      if (cart.customer != null)
        _buildAddressSection(cart)
      else
        _buildNewCustomerAddressAction(cart),
    ];
  }

  Widget _buildOrderTypeSelector(CartProvider cart) {
    if (widget.showDineIn) {
      return Row(children: [
        Expanded(
          child: _OrderTypeChip(
            icon: Icons.table_restaurant,
            label: 'صالة',
            selected: cart.isDineIn,
            onTap: () {
              cart.setOrderType('DINE_IN');
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _OrderTypeChip(
            icon: Icons.storefront,
            label: 'استلام',
            selected: cart.isTakeaway,
            onTap: () {
              _phoneController.text = cart.customerPhone;
              cart.setOrderType('TAKEAWAY');
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _OrderTypeChip(
            icon: Icons.local_shipping,
            label: 'توصيل',
            selected: cart.isDelivery,
            onTap: () {
              _phoneController.text = cart.customerPhone;
              cart.setOrderType('DELIVERY');
            },
          ),
        ),
      ]);
    }
    return Row(children: [
      Expanded(
        child: _OrderTypeChip(
          icon: Icons.storefront,
          label: 'استلام من الفرع',
          selected: cart.isTakeaway,
          onTap: () {
            _phoneController.text = cart.customerPhone;
            cart.setOrderType('TAKEAWAY');
          },
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: _OrderTypeChip(
          icon: Icons.local_shipping,
          label: 'توصيل',
          selected: cart.isDelivery,
          onTap: () {
            _phoneController.text = cart.customerPhone;
            cart.setOrderType('DELIVERY');
          },
        ),
      ),
    ]);
  }

  Widget _buildTableNumberField(CartProvider cart) {
    return Row(children: [
      Icon(Icons.table_restaurant, size: 16, color: Colors.grey[600]),
      const SizedBox(width: 8),
      Expanded(
        child: TextField(
          controller: _tableNumberController,
          decoration: InputDecoration(
            hintText: 'رقم التربيزة (مطلوب)',
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
          style: const TextStyle(fontSize: 13),
          keyboardType: TextInputType.number,
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.left,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onChanged: (v) {
            _isUserEditing = true;
            cart.setTableNumber(v.trim().isNotEmpty ? v.trim() : null);
            _isUserEditing = false;
          },
        ),
      ),
    ]);
  }

  Widget _buildPhoneField(CartProvider cart, {required bool required}) {
    return Row(children: [
      Icon(Icons.phone, size: 16, color: Colors.grey[600]),
      const SizedBox(width: 8),
      Expanded(
        child: TextField(
          controller: _phoneController,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            hintText: required ? 'رقم الهاتف (مطلوب)' : 'رقم الهاتف',
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            suffixIcon: _isSearching
                ? const Padding(
                    padding: EdgeInsets.all(8),
                    child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : null,
          ),
          style: const TextStyle(fontSize: 13),
          keyboardType: TextInputType.phone,
          onChanged: (v) => _onPhoneChanged(v, cart),
        ),
      ),
      // How often this number has ordered before. The lookup has always
      // carried the figure; nothing on this screen ever showed it, so a
      // regular and a first-time caller looked identical to the cashier.
      if (cart.customer != null && cart.customer!.totalOrders > 0) ...[
        const SizedBox(width: 6),
        Tooltip(
          message: 'إجمالي مشتريات العميل: '
              '${cart.customer!.totalSpent.toStringAsFixed(0)} ج.م',
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.green.withAlpha(26),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Colors.green.withAlpha(60)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.receipt_long, size: 13, color: Colors.green[700]),
              const SizedBox(width: 4),
              Text('${cart.customer!.totalOrders} طلب',
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Colors.green[700])),
            ]),
          ),
        ),
      ],
    ]);
  }

  Widget _buildNameField(CartProvider cart, {required bool required}) {
    // When phone lookup found an existing customer, lock the name field.
    // Phone = unique identifier; name is set at first registration and never changes.
    final isKnownCustomer = cart.customer != null &&
        cart.customer!.id.isNotEmpty &&
        cart.customer!.name != null &&
        cart.customer!.name!.isNotEmpty;

    return Row(children: [
      Icon(
        isKnownCustomer ? Icons.lock_person : Icons.person,
        size: 16,
        color: isKnownCustomer
            ? Colors.orange[700]
            : Theme.of(context).colorScheme.onSurface.withAlpha(150),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: TextField(
          controller: _nameController,
          readOnly: isKnownCustomer,
          decoration: InputDecoration(
            hintText: required ? 'الاسم (مطلوب)' : 'الاسم',
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            suffixIcon: isKnownCustomer
                ? Tooltip(
                    message: 'الاسم مسجل مسبقاً ولا يمكن تغييره',
                    child:
                        Icon(Icons.lock, size: 14, color: Colors.orange[700]),
                  )
                : null,
            filled: isKnownCustomer,
          ),
          style: TextStyle(
            fontSize: 13,
            color: isKnownCustomer
                ? Theme.of(context).colorScheme.onSurface.withAlpha(150)
                : null,
          ),
          onChanged: isKnownCustomer
              ? null
              : (v) {
                  _isUserEditing = true;
                  cart.setCustomerName(v);
                  _isUserEditing = false;
                },
        ),
      ),
    ]);
  }

  Widget _buildExistingCustomerBadge(CartProvider cart) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.green.withAlpha(26),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(children: [
        const Icon(Icons.check_circle, color: Colors.green, size: 16),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            // Name only: the count now sits in the badge beside the phone
            // field, and printing it twice invited exactly the disagreement
            // this line used to show.
            '${cart.customer!.name ?? cart.customer!.phone}',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
          ),
        ),
        GestureDetector(
          onTap: () => _changeCustomer(cart),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.green.withAlpha(26),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text('تغيير',
                style: TextStyle(fontSize: 11, color: Colors.green[700])),
          ),
        ),
      ]),
    );
  }

  Widget _buildNewCustomerBadge() {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.blue.withAlpha(26),
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Row(children: [
        Icon(Icons.person_add, color: Colors.blue, size: 16),
        SizedBox(width: 6),
        Text('عميل جديد',
            style: TextStyle(
                fontWeight: FontWeight.bold, fontSize: 12, color: Colors.blue)),
      ]),
    );
  }

  Widget _buildNewCustomerAddressAction(CartProvider cart) {
    final selected = cart.selectedAddress;
    final hasAddress = selected != null && selected.address.trim().isNotEmpty;
    return InkWell(
      onTap: () => _showAddAddressDialog(
        cart,
        customer: Customer(
          id: '_draft_${cart.customerPhone.isEmpty ? DateTime.now().millisecondsSinceEpoch : cart.customerPhone}',
          phone: cart.customerPhone,
          name: cart.customerName.isEmpty ? null : cart.customerName,
        ),
        isDraftCustomer: true,
      ),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: hasAddress
              ? Colors.green.withAlpha(18)
              : Colors.blue.withAlpha(18),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: hasAddress
                ? Colors.green.withAlpha(100)
                : Colors.blue.withAlpha(100),
          ),
        ),
        child: Row(
          children: [
            Icon(
              hasAddress
                  ? Icons.location_on_outlined
                  : Icons.add_location_alt_outlined,
              size: 19,
              color: hasAddress ? Colors.green[700] : Colors.blue[700],
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                hasAddress
                    ? '${selected.address}${selected.areaName != null ? ' - ${selected.areaName}' : ''}'
                    : 'إضافة عنوان ومنطقة التوصيل',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: hasAddress ? Colors.green[700] : Colors.blue[700],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              hasAddress ? 'تغيير' : 'إضافة',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: hasAddress ? Colors.green[700] : Colors.blue[700],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAddressSection(CartProvider cart) {
    final customer = cart.customer!;
    final selected = cart.selectedAddress;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Icon(Icons.location_on,
              size: 16,
              color: Theme.of(context).colorScheme.onSurface.withAlpha(150)),
          const SizedBox(width: 6),
          const Text('العنوان',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
          const Spacer(),
          if (customer.addresses.length > 1)
            GestureDetector(
              onTap: () => _showAddressSelector(cart),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.blue.withAlpha(26),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text('اختيار عنوان',
                    style: TextStyle(fontSize: 11, color: Colors.blue[700])),
              ),
            ),
          const SizedBox(width: 6),
          GestureDetector(
            onTap: () => _showAddAddressDialog(cart),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.green.withAlpha(26),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.add_location_alt,
                    size: 12, color: Colors.green[700]),
                const SizedBox(width: 3),
                Text('إضافة عنوان',
                    style: TextStyle(fontSize: 11, color: Colors.green[700])),
              ]),
            ),
          ),
        ]),
        const SizedBox(height: 6),
        if (customer.addresses.isEmpty && selected == null)
          GestureDetector(
            onTap: () => _showAddAddressDialog(cart),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.blue.withAlpha(15),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.blue.shade200),
              ),
              child: Row(children: [
                Icon(Icons.add_location_alt, size: 16, color: Colors.blue[600]),
                const SizedBox(width: 8),
                Text('اضغط لإضافة عنوان التوصيل',
                    style: TextStyle(color: Colors.blue[700], fontSize: 12)),
              ]),
            ),
          )
        else if (customer.addresses.isNotEmpty)
          DropdownButtonFormField<CustomerAddress>(
            value: selected,
            decoration: InputDecoration(
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            ),
            hint: const Text('اختر العنوان', style: TextStyle(fontSize: 12)),
            style: const TextStyle(fontSize: 12),
            items: customer.addresses.map((addr) {
              final areaName = widget.onGetAreaName != null
                  ? widget.onGetAreaName!(addr.areaId ?? '')
                  : null;
              return DropdownMenuItem(
                value: addr,
                child: Text(
                  // Floor and apartment were removed from the address form,
                  // so nothing fills them and showing them only adds noise.
                  '${addr.address}${areaName != null ? ' - $areaName' : ''}',
                  style: const TextStyle(fontSize: 12),
                ),
              );
            }).toList(),
            onChanged: (addr) {
              if (addr != null) {
                cart.setSelectedAddress(addr);
                if (widget.areas != null && addr.areaId != null) {
                  try {
                    final area =
                        widget.areas!.firstWhere((a) => a.id == addr.areaId);
                    cart.setAreaId(area.id, deliveryFee: area.deliveryFee);
                  } catch (_) {
                    if (addr.areaDeliveryFee > 0) {
                      cart.setDeliveryFee(addr.areaDeliveryFee);
                    }
                  }
                }
              }
            },
          ),
        if (selected != null) ...[
          const SizedBox(height: 6),
          Builder(builder: (context) {
            final muted =
                Theme.of(context).colorScheme.onSurface.withAlpha(150);
            return Wrap(spacing: 12, children: [
              if (selected.building != null && selected.building!.isNotEmpty)
                Text('مبنى: ${selected.building}',
                    style: TextStyle(fontSize: 11, color: muted)),

              if (selected.landmark != null && selected.landmark!.isNotEmpty)
                Text('معلم: ${selected.landmark}',
                    style: TextStyle(fontSize: 11, color: muted)),
            ]);
          }),
        ],
      ],
    );
  }

  void _showAddAddressDialog(
    CartProvider cart, {
    Customer? customer,
    bool isDraftCustomer = false,
    List<Area>? availableAreas,
    bool hasReloadedAreas = false,
  }) {
    final resolvedCustomer = customer ?? cart.customer;
    if (resolvedCustomer == null) return;
    final dialogAreas = availableAreas ?? widget.areas ?? const <Area>[];
    if (!hasReloadedAreas &&
        dialogAreas.isEmpty &&
        widget.onLoadDeliveryAreas != null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('جاري تحميل مناطق التوصيل...'),
        duration: Duration(seconds: 1),
      ));
      widget.onLoadDeliveryAreas!().then((loadedAreas) {
        if (!mounted) return;
        _showAddAddressDialog(
          cart,
          customer: resolvedCustomer,
          isDraftCustomer: isDraftCustomer,
          availableAreas: loadedAreas,
          hasReloadedAreas: true,
        );
      });
      return;
    }

    final addressCtrl = TextEditingController();
    final landmarkCtrl = TextEditingController();
    // Only used when the cashier picks "منطقة أخرى".
    final customFeeCtrl = TextEditingController();
    String? selectedAreaId = cart.areaId;
    bool isDefault = resolvedCustomer.addresses.isEmpty;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Text('إضافة عنوان جديد',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(ctx),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ]),
                const SizedBox(height: 4),
                Text(
                  resolvedCustomer.name != null
                      ? 'للعميل: ${resolvedCustomer.name}'
                      : resolvedCustomer.phone,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(ctx).colorScheme.onSurface.withAlpha(150),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: addressCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'العنوان (الشارع، المبنى) *',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: dialogAreas.any((area) => area.id == selectedAreaId)
                      ? selectedAreaId
                      : null,
                  decoration: InputDecoration(
                    labelText: 'منطقة التوصيل *',
                    helperText: dialogAreas.isEmpty
                        ? 'لا توجد مناطق محمّلة الآن — أعد التحميل'
                        : 'اختر المنطقة لحساب رسوم التوصيل',
                    helperStyle: TextStyle(
                      color: dialogAreas.isEmpty ? Colors.red : null,
                      fontSize: 11,
                    ),
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(ctx).colorScheme.onSurface,
                  ),
                  hint: Text(
                    dialogAreas.isEmpty
                        ? 'لا توجد مناطق توصيل متاحة'
                        : 'اختر منطقة التوصيل',
                  ),
                  items: [
                    ...dialogAreas.map((a) => DropdownMenuItem(
                          value: a.id,
                          child: Text(
                            '${a.nameAr} (${a.deliveryFee.toStringAsFixed(0)} ج.م)',
                            style: const TextStyle(fontSize: 13),
                          ),
                        )),
                    // A customer outside every zone on file would otherwise
                    // block the order entirely, since an area is required.
                    const DropdownMenuItem(
                      value: _customAreaId,
                      child: Text('منطقة أخرى — سعر يدوي',
                          style: TextStyle(fontSize: 13)),
                    ),
                  ],
                  onChanged: (v) => setModalState(() => selectedAreaId = v),
                ),
                if (selectedAreaId == _customAreaId) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: customFeeCtrl,
                    autofocus: true,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'سعر التوصيل *',
                      suffixText: 'ج.م',
                      helperText: 'يُضاف إلى إجمالي الطلب',
                      helperStyle: TextStyle(fontSize: 11),
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
                if (dialogAreas.isEmpty && widget.onLoadDeliveryAreas != null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _showAddAddressDialog(
                          cart,
                          customer: resolvedCustomer,
                          isDraftCustomer: isDraftCustomer,
                        );
                      },
                      icon: const Icon(Icons.refresh, size: 17),
                      label: const Text('إعادة تحميل المناطق'),
                    ),
                  ),
                // The floor / apartment inputs were removed from this sheet.
                // Their controllers are still wired up and still submitted, so
                // any value already stored on an address is preserved — the
                // cashier just doesn't type them here any more.
                const SizedBox(height: 8),
                TextField(
                  controller: landmarkCtrl,
                  decoration: const InputDecoration(
                    labelText: 'معلم قريب (اختياري)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 4),
                CheckboxListTile(
                  title: const Text('تعيين كعنوان افتراضي',
                      style: TextStyle(fontSize: 13)),
                  value: isDefault,
                  onChanged: (v) => setModalState(() => isDefault = v ?? false),
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                ),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('إلغاء'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.save, size: 16),
                      label: const Text('حفظ وتطبيق'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () async {
                        final addrText = addressCtrl.text.trim();
                        if (addrText.isEmpty) return;
                        if (dialogAreas.isEmpty) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(
                              content: Text('لا توجد مناطق توصيل متاحة'),
                            ),
                          );
                          return;
                        }
                        if (selectedAreaId == null) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(
                              content: Text('يرجى اختيار منطقة التوصيل'),
                            ),
                          );
                          return;
                        }

                        String? areaName;
                        double areaFee = 0;
                        if (selectedAreaId == _customAreaId) {
                          final typed = double.tryParse(
                              customFeeCtrl.text.trim().replaceAll(',', '.'));
                          if (typed == null || typed < 0) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('أدخل سعر التوصيل لهذه المنطقة'),
                              ),
                            );
                            return;
                          }
                          areaName = 'منطقة أخرى';
                          areaFee = typed;
                        } else if (selectedAreaId != null) {
                          try {
                            final area = dialogAreas
                                .firstWhere((a) => a.id == selectedAreaId);
                            areaName = area.nameAr;
                            areaFee = area.deliveryFee;
                          } catch (e) {
                            Log.w('UnifiedCart', '_showAddAddressDialog failed',
                                e);
                          }
                        }

                        final newAddr = CustomerAddress(
                          id: '${DateTime.now().millisecondsSinceEpoch}_${resolvedCustomer.id.length > 4 ? resolvedCustomer.id.substring(0, 4) : resolvedCustomer.id}',
                          customerId: resolvedCustomer.id,
                          address: addrText,
                          // The sentinel is a UI choice, not a real zone, and
                          // must never reach the database or the server.
                          areaId: selectedAreaId == _customAreaId
                              ? null
                              : selectedAreaId,
                          areaName: areaName,
                          areaDeliveryFee: areaFee,
                          landmark: landmarkCtrl.text.trim().isNotEmpty
                              ? landmarkCtrl.text.trim()
                              : null,
                          isDefault: isDefault,
                        );

                        // Persist to local SQLite (fire-and-forget).
                        //
                        // Only when the loaded customer is still the one whose
                        // number is in the field. Belt and braces alongside
                        // clearing the customer on a phone change: an address
                        // filed against the wrong person is worse than one not
                        // filed at all, and the order confirmation writes it
                        // again anyway, keyed on the phone.
                        final phoneMatches = resolvedCustomer.phone.trim() ==
                            cart.customerPhone.trim();
                        if (!isDraftCustomer && phoneMatches) {
                          OfflineDatabaseService.saveCustomerAddress(
                                  newAddr.toJson())
                              .catchError((_) {});
                        }

                        // Update cart customer with the new address appended
                        if (!isDraftCustomer) {
                          final updatedCustomer = Customer(
                            id: resolvedCustomer.id,
                            phone: resolvedCustomer.phone,
                            name: resolvedCustomer.name,
                            totalOrders: resolvedCustomer.totalOrders,
                            totalSpent: resolvedCustomer.totalSpent,
                            addresses: [...resolvedCustomer.addresses, newAddr],
                          );
                          cart.setCustomer(updatedCustomer);
                        }
                        cart.setSelectedAddress(newAddr);

                        // Auto-apply area + delivery fee
                        if (selectedAreaId == _customAreaId) {
                          // No zone to attach, just the fee the cashier quoted.
                          cart.setDeliveryFee(areaFee);
                        } else if (selectedAreaId != null) {
                          try {
                            final area = dialogAreas
                                .firstWhere((a) => a.id == selectedAreaId);
                            cart.setAreaId(area.id,
                                deliveryFee: area.deliveryFee);
                          } catch (e) {
                            Log.w('UnifiedCart', '_showAddAddressDialog failed',
                                e);
                          }
                        }

                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                    ),
                  ),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showAddressSelector(CartProvider cart) {
    final customer = cart.customer;
    if (customer == null || customer.addresses.isEmpty) return;
    showModalBottomSheet(
      context: context,
      builder: (ctx) => Container(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('اختر عنوان',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            ...customer.addresses.map((addr) {
              final areaName = widget.onGetAreaName != null
                  ? widget.onGetAreaName!(addr.areaId ?? '')
                  : null;
              return ListTile(
                leading: Icon(addr.isDefault ? Icons.home : Icons.location_on),
                title: Text(addr.label ?? 'عنوان'),
                subtitle: Text(
                    '${areaName ?? ''} - ${addr.address}${addr.building != null ? ', مبنى ${addr.building}' : ''}'),
                trailing: addr.id == cart.selectedAddress?.id
                    ? const Icon(Icons.check_circle, color: Colors.green)
                    : null,
                onTap: () {
                  cart.setSelectedAddress(addr);
                  if (widget.areas != null && addr.areaId != null) {
                    try {
                      final area =
                          widget.areas!.firstWhere((a) => a.id == addr.areaId);
                      cart.setAreaId(area.id, deliveryFee: area.deliveryFee);
                    } catch (_) {
                      if (addr.areaDeliveryFee > 0) {
                        cart.setDeliveryFee(addr.areaDeliveryFee);
                      }
                    }
                  }
                  Navigator.pop(ctx);
                },
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildAreaField(CartProvider cart) {
    if (widget.areas == null || widget.areas!.isEmpty) {
      return const SizedBox.shrink();
    }
    // When a saved address with a linked area is selected, the area is locked
    // (cannot be changed) because the address is bound to exactly one area.
    final selectedAddr = cart.selectedAddress;
    final areaLocked = selectedAddr != null &&
        selectedAddr.areaId != null &&
        selectedAddr.areaId!.isNotEmpty;

    return Row(children: [
      Icon(
        areaLocked ? Icons.lock : Icons.map,
        size: 16,
        color: areaLocked ? Colors.orange[700] : Colors.grey[600],
      ),
      const SizedBox(width: 8),
      Expanded(
        child: DropdownButtonFormField<String>(
          value: cart.areaId,
          decoration: InputDecoration(
            hintText: 'المنطقة',
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            suffixIcon: areaLocked
                ? Tooltip(
                    message: 'المنطقة مربوطة بالعنوان المحدد',
                    child:
                        Icon(Icons.link, size: 14, color: Colors.orange[700]),
                  )
                : null,
          ),
          style: const TextStyle(fontSize: 12),
          items: widget.areas!
              .map((a) => DropdownMenuItem(
                  value: a.id,
                  child: Text(
                      '${a.nameAr} (${a.deliveryFee.toStringAsFixed(0)} ج.م)')))
              .toList(),
          // Disable when area is locked to a saved address
          onChanged: areaLocked
              ? null
              : (id) {
                  if (id != null) {
                    final area = widget.areas!.firstWhere((a) => a.id == id);
                    cart.setAreaId(id, deliveryFee: area.deliveryFee);
                  }
                },
        ),
      ),
    ]);
  }

  Widget _buildAddressField(CartProvider cart) {
    return Row(children: [
      Icon(Icons.edit_location, size: 16, color: Colors.grey[600]),
      const SizedBox(width: 8),
      Expanded(
        child: TextField(
          controller: _addressFieldController,
          decoration: InputDecoration(
            hintText: 'العنوان التفصيلي (الشارع، المبنى، الدور)',
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
          style: const TextStyle(fontSize: 12),
          onChanged: (v) {
            _isUserEditing = true;
            if (v.trim().isNotEmpty) {
              cart.setSelectedAddress(CustomerAddress(
                id: '_manual_${DateTime.now().millisecondsSinceEpoch}',
                address: v.trim(),
                areaId: cart.areaId,
              ));
            } else {
              cart.setSelectedAddress(null);
            }
            _isUserEditing = false;
          },
        ),
      ),
    ]);
  }

  Widget _buildNotesField(CartProvider cart) {
    return TextField(
      controller: _notesController,
      maxLines: 2,
      decoration: InputDecoration(
        hintText: 'ملاحظات (اختياري)',
        filled: true,
        fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
      style: TextStyle(
        fontSize: 13,
        color: Theme.of(context).colorScheme.onSurface,
      ),
      onChanged: (v) {
        _isUserEditing = true;
        cart.setNotes(v.isNotEmpty ? v : null);
        _isUserEditing = false;
      },
    );
  }

  void _onPhoneChanged(String value, CartProvider cart) {
    _isUserEditing = true;
    cart.setCustomerPhone(value);
    // Drop the previous customer the instant the number stops being theirs.
    // The lookup is debounced by half a second, and until it answered the cart
    // still held whoever was served last — so an address typed in that window
    // was filed against them, and the new caller was never registered at all.
    final loaded = cart.customer;
    if (loaded != null && loaded.phone.trim() != value.trim()) {
      cart.setCustomer(null);
      cart.setSelectedAddress(null);
    }
    _isUserEditing = false;
    _searchDebounce?.cancel();
    if (value.length >= 10 && widget.onSearchCustomer != null) {
      _searchDebounce = Timer(const Duration(milliseconds: 500),
          () => _searchCustomer(value, cart));
    }
  }

  Future<void> _searchCustomer(String phone, CartProvider cart) async {
    if (widget.onSearchCustomer == null) return;
    setState(() => _isSearching = true);
    try {
      final customer = await widget.onSearchCustomer!(phone);
      if (customer != null) {
        cart.setCustomer(customer);
        // Auto-fill last used address + area + delivery fee
        if (customer.addresses.isNotEmpty && cart.isDelivery) {
          final lastAddr = customer.addresses.first;
          cart.setSelectedAddress(lastAddr);
          // Auto-calculate delivery fee from area
          if (widget.areas != null && lastAddr.areaId != null) {
            try {
              final area =
                  widget.areas!.firstWhere((a) => a.id == lastAddr.areaId);
              cart.setAreaId(area.id, deliveryFee: area.deliveryFee);
            } catch (_) {
              // Area not found in list, use areaDeliveryFee from address if available
              if (lastAddr.areaDeliveryFee > 0) {
                cart.setDeliveryFee(lastAddr.areaDeliveryFee);
              }
            }
          } else if (lastAddr.areaDeliveryFee > 0) {
            cart.setDeliveryFee(lastAddr.areaDeliveryFee);
          }
        }
      } else {
        cart.setCustomer(null);
      }
    } finally {
      if (mounted) setState(() => _isSearching = false);
    }
  }

  void _changeCustomer(CartProvider cart) {
    cart.setCustomer(null);
    cart.setCustomerPhone('');
    cart.setCustomerName('');
    cart.setSelectedAddress(null);
  }

  Widget _buildCustomerNotPresentCheckbox() {
    return InkWell(
      onTap: () => setState(() => _customerNotPresent = !_customerNotPresent),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: _customerNotPresent
              ? Colors.orange.withAlpha(30)
              : Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: _customerNotPresent
                ? Colors.orange
                : Theme.of(context).colorScheme.outline.withAlpha(100),
          ),
        ),
        child: Row(
          children: [
            Icon(
              _customerNotPresent
                  ? Icons.check_box
                  : Icons.check_box_outline_blank,
              color: _customerNotPresent
                  ? Colors.orange
                  : Theme.of(context).colorScheme.onSurface.withAlpha(150),
              size: 20,
            ),
            const SizedBox(width: 8),
            const Text(
              'العميل غير متواجد',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
            const SizedBox(width: 6),
            Text(
              '(طباعة ورقة المطبخ فقط)',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurface.withAlpha(150),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleConfirm(CartProvider cart) async {
    if (cart.items.isEmpty) return;
    if (!mounted) return;
    if (widget.showDineIn && cart.isDineIn) {
      if (cart.tableNumber == null || cart.tableNumber!.isEmpty) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('الرجاء إدخال رقم التربيزة'),
          ));
        return;
      }
    } else if (cart.isTakeaway) {
      // Pickup (استلام): customer name + phone are required ONLY when
      // "العميل غير متواجد" is checked — a phone order or pickup by someone
      // else, where the cashier needs to know who to hand the order to.
      // When the customer is at the counter, both fields stay optional.
      if (_customerNotPresent) {
        if (cart.customerPhone.isEmpty) {
          if (mounted)
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('يرجى إدخال رقم الهاتف'),
            ));
          return;
        }
        if (cart.customerPhone.length < 10) {
          if (mounted)
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('رقم الهاتف غير صحيح'),
            ));
          return;
        }
        if (cart.customerName.isEmpty) {
          if (mounted)
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('يرجى إدخال اسم العميل'),
            ));
          return;
        }
      }
    } else if (cart.isDelivery) {
      // Delivery (توصيل): name + phone are always optional. Only the
      // delivery address is required. No "customer not present" checkbox.
      if (cart.selectedAddress == null ||
          (cart.selectedAddress?.address ?? '').isEmpty) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('الرجاء إدخال العنوان'),
          ));
        return;
      }
      // A zone, or a fee quoted by hand for an address outside every zone on
      // file. Requiring the zone alone left those orders impossible to take.
      if ((cart.areaId == null || cart.areaId!.isEmpty) &&
          cart.deliveryFee <= 0) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('يرجى اختيار منطقة التوصيل أو إدخال سعر توصيل'),
          ));
        }
        return;
      }
    }

    // Map raw TAKEAWAY → proper backend type based on customer-not-present flag
    final String resolvedType;
    if (cart.isTakeaway) {
      resolvedType = _customerNotPresent ? 'PICKUP_UNPAID' : 'PICKUP';
    } else {
      resolvedType = cart.orderType;
    }

    // Stamp the order with the POS-adjusted time (respects manual mode / offset).
    final adjustedNow = TimeHelper.now().toIso8601String();

    final payload = <String, dynamic>{
      'type': resolvedType,
      'isPaid': cart.isTakeaway && !_customerNotPresent,
      'createdAt': adjustedNow,
      'customerName': cart.customerName,
      'customerPhone': cart.customerPhone,
      'tableNumber': cart.tableNumber,
      'items': cart.items.map((item) {
        return <String, dynamic>{
          'productId': item.productId,
          'productName': item.productName,
          'quantity': item.quantity,
          'unitPrice': item.unitPrice,
          'sizeId': item.sizeId,
          'sizeName': item.sizeName,
          'sizePrice': item.sizePrice,
          'totalPrice': item.totalPrice,
          'notes': item.notes,
          if (item.weightGrams != null) 'weightGrams': item.weightGrams,
          if (item.extras.isNotEmpty)
            'extras': item.extras.map((e) {
              return <String, dynamic>{
                'extraId': e.extraId,
                'extraName': e.extraName,
                // Carried through to the order: without it a double helping
                // was priced correctly in the cart and then sent as one.
                'quantity': e.quantity,
                'unitPrice': e.unitPrice,
                'totalPrice': e.totalPrice,
              };
            }).toList(),
        };
      }).toList(),
      'subtotal': cart.subtotal,
      'deliveryFee': cart.deliveryFee,
      'total': cart.total,
      'notes': cart.notes,
      'webOrderId': cart.webOrderId,
    };

    if (cart.isDelivery) {
      payload['areaId'] = cart.areaId;
      payload['deliveryAddress'] = cart.selectedAddress?.address;
    }

    await widget.onConfirmOrder(payload);
  }
}

class _OrderTypeChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _OrderTypeChip({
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
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: selected
              ? Theme.of(context).colorScheme.primaryContainer
              : Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? Theme.of(context).colorScheme.primary
                : Colors.transparent,
            width: 1.5,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 18,
              color: selected
                  ? Theme.of(context).colorScheme.onPrimaryContainer
                  : Theme.of(context).colorScheme.onSurface,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  color: selected
                      ? Theme.of(context).colorScheme.onPrimaryContainer
                      : Theme.of(context).colorScheme.onSurface),
            ),
          ],
        ),
      ),
    );
  }
}

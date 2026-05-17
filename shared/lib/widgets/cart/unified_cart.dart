import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/area_model.dart';
import 'package:quickserve_shared/models/customer_model.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/widgets/cart/cart_item_row.dart';
import 'package:quickserve_shared/widgets/cart/order_summary.dart';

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
  final bool showDineIn;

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
    this.showDineIn = true,
  });

  @override
  State<UnifiedCart> createState() => UnifiedCartState();
}

class UnifiedCartState extends State<UnifiedCart> {
  final _notesController = TextEditingController();
  final _addressFieldController = TextEditingController();
  final _phoneController = TextEditingController();
  final _nameController = TextEditingController();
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
    _searchDebounce?.cancel();
    super.dispose();
  }

  void _onCartChanged() {
    if (_isUserEditing) return;
    final cart = context.read<CartProvider>();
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
  }

  @override
  Widget build(BuildContext context) {
    final cart = context.watch<CartProvider>();
    if (cart.items.isEmpty) return _buildEmptyState();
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
                const SizedBox(height: 6),
                if (cart.customer != null)
                  _buildAddressSection(cart)
                else
                  _buildAddressField(cart),
                const SizedBox(height: 8),
                _buildAreaField(cart),
              ],
              const SizedBox(height: 16),
              const Divider(thickness: 2),
              const SizedBox(height: 8),
              ...cart.items.asMap().entries.map((e) => CartItemRow(
                    item: e.value,
                    index: e.key,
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
          child: SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton.icon(
              onPressed: widget.isLoading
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
        ),
      ),
    ]);
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(Icons.add_shopping_cart_outlined,
            size: 64, color: Colors.grey[300]),
        const SizedBox(height: 16),
        Text('الفاتورة فارغة',
            style: TextStyle(color: Colors.grey[400], fontSize: 16)),
        const SizedBox(height: 8),
        Text('اختر المنتجات من القائمة',
            style: TextStyle(color: Colors.grey[400], fontSize: 12)),
      ]),
    );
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
    final controller = TextEditingController(text: cart.tableNumber);
    return Row(children: [
      Icon(Icons.table_restaurant, size: 16, color: Colors.grey[600]),
      const SizedBox(width: 8),
      Expanded(
        child: TextField(
          controller: controller,
          decoration: InputDecoration(
            hintText: 'رقم التربيزة (مطلوب)',
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
          style: const TextStyle(fontSize: 13),
          keyboardType: TextInputType.number,
          onChanged: (v) =>
              cart.setTableNumber(v.trim().isNotEmpty ? v.trim() : null),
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
    ]);
  }

  Widget _buildNameField(CartProvider cart, {required bool required}) {
    return Row(children: [
      Icon(Icons.person, size: 16, color: Colors.grey[600]),
      const SizedBox(width: 8),
      Expanded(
        child: TextField(
          controller: _nameController,
          decoration: InputDecoration(
            hintText: required ? 'الاسم (مطلوب)' : 'الاسم',
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
          style: const TextStyle(fontSize: 13),
          onChanged: (v) {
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
            '${cart.customer!.name ?? cart.customer!.phone} - ${cart.customer!.orderCount} طلبات',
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
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Row(children: [
        Icon(Icons.person_add, color: Colors.white, size: 16),
        SizedBox(width: 6),
        Text('عميل جديد',
            style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 12,
                color: Colors.white)),
      ]),
    );
  }

  Widget _buildAddressSection(CartProvider cart) {
    final customer = cart.customer!;
    final selected = cart.selectedAddress;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Icon(Icons.location_on, size: 16, color: Colors.grey[600]),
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
          if (widget.onAddAddress != null)
            GestureDetector(
              onTap: () => widget.onAddAddress!(customer),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.blue.withAlpha(26),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text('إضافة عنوان',
                    style: TextStyle(fontSize: 11, color: Colors.blue[700])),
              ),
            ),
        ]),
        const SizedBox(height: 6),
        if (customer.addresses.isEmpty && selected == null)
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.grey[100],
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Text('لا توجد عناوين مسجلة. أضف عنواناً جديداً.',
                style: TextStyle(color: Colors.grey, fontSize: 12)),
          )
        else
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
                  '${addr.address}${areaName != null ? ' - $areaName' : ''}${addr.floor != null ? ' - دور ${addr.floor}' : ''}',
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
          Row(children: [
            if (selected.building != null && selected.building!.isNotEmpty)
              Expanded(
                  child: Text('مبنى: ${selected.building}',
                      style:
                          const TextStyle(fontSize: 11, color: Colors.grey))),
            if (selected.floor != null && selected.floor!.isNotEmpty)
              Expanded(
                  child: Text('دور: ${selected.floor}',
                      style:
                          const TextStyle(fontSize: 11, color: Colors.grey))),
            if (selected.apartment != null && selected.apartment!.isNotEmpty)
              Expanded(
                  child: Text('شقة: ${selected.apartment}',
                      style:
                          const TextStyle(fontSize: 11, color: Colors.grey))),
          ]),
        ],
      ],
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
    return Row(children: [
      Icon(Icons.map, size: 16, color: Colors.grey[600]),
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
          ),
          style: const TextStyle(fontSize: 12),
          items: widget.areas!
              .map((a) => DropdownMenuItem(
                  value: a.id,
                  child: Text(
                      '${a.nameAr} (${a.deliveryFee.toStringAsFixed(0)} ج.م)')))
              .toList(),
          onChanged: (id) {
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
        fillColor: Colors.grey[50],
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
      style: const TextStyle(fontSize: 13),
      onChanged: (v) {
        _isUserEditing = true;
        cart.setNotes(v.isNotEmpty ? v : null);
        _isUserEditing = false;
      },
    );
  }

  Widget _smallIconButton(IconData icon, Color color, VoidCallback onPressed) {
    return Material(
      color: color.withAlpha(26),
      borderRadius: BorderRadius.circular(4),
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: onPressed,
        child: Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          child: Icon(icon, size: 16, color: color),
        ),
      ),
    );
  }

  void _onPhoneChanged(String value, CartProvider cart) {
    _isUserEditing = true;
    cart.setCustomerPhone(value);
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
              : Colors.grey.withAlpha(20),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: _customerNotPresent ? Colors.orange : Colors.grey.shade300,
          ),
        ),
        child: Row(
          children: [
            Icon(
              _customerNotPresent
                  ? Icons.check_box
                  : Icons.check_box_outline_blank,
              color: _customerNotPresent ? Colors.orange : Colors.grey,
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
              style: TextStyle(fontSize: 11, color: Colors.grey[600]),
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
      if (cart.customerPhone.isEmpty) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('رقم الهاتف مطلوب للتيك أواي'),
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
            content: Text('الاسم مطلوب للتيك أواي'),
          ));
        return;
      }
    } else if (cart.isDelivery) {
      if (cart.customerPhone.isEmpty) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('الرجاء إدخال رقم الهاتف'),
          ));
        return;
      }
      if (cart.customerName.isEmpty) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('الرجاء إدخال الاسم'),
          ));
        return;
      }
      if (cart.selectedAddress == null ||
          (cart.selectedAddress?.address ?? '').isEmpty) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('الرجاء إدخال العنوان'),
          ));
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

    final payload = <String, dynamic>{
      'type': resolvedType,
      'isPaid': cart.isTakeaway && !_customerNotPresent,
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
              : const Color.fromARGB(255, 140, 140, 140),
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
            Icon(icon, size: 18, color: selected ? Colors.white : Colors.black),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  color: selected ? Colors.white : Colors.black),
            ),
          ],
        ),
      ),
    );
  }
}

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/providers/orders_provider.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/utils/formatters.dart';
import 'package:restaurant_system/providers/pos_provider.dart';
import 'package:restaurant_system/providers/branch_provider.dart';
import 'package:restaurant_system/widgets/branch_tab_wrapper.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});
  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  String _sourceFilter = 'ALL';
  String _statusFilter = 'ALL';
  final Set<String> _expandedOrders = {};
  bool _isMounted = false;
  Timer? _refreshTimer;
  BranchProvider? _branchProvider;
  String? _lastBranchId;

  @override
  void initState() {
    super.initState();
    _isMounted = true;
    // Immediate load on init
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isMounted) return;
      try {
        context.read<OrdersProvider>().loadOrders();
        _setupSocketListeners();
      } catch (_) {}
    });
    // Periodic refresh
    _refreshTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!_isMounted) return;
      try {
        context.read<OrdersProvider>().loadOrders();
      } catch (_) {}
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bp = Provider.of<BranchProvider>(context, listen: false);
    if (_branchProvider != bp) {
      _branchProvider?.removeListener(_onBranchChanged);
      _branchProvider = bp;
      _branchProvider!.addListener(_onBranchChanged);
      _lastBranchId = bp.currentBranchId;
    }
  }

  void _onBranchChanged() {
    final id = _branchProvider?.currentBranchId;
    if (id == null || id == _lastBranchId) return;
    _lastBranchId = id;
    if (_isMounted) {
      try { context.read<OrdersProvider>().loadOrders(); } catch (_) {}
    }
  }

  void _setupSocketListeners() {
    try {
      final posProvider = context.read<PosProvider>();
      posProvider.socketService.on('order:status_updated', (data) {
        if (!_isMounted) return;
        context.read<OrdersProvider>().loadOrders();
      });
      posProvider.socketService.on('order:cash_collected', (data) {
        if (!_isMounted) return;
        context.read<OrdersProvider>().loadOrders();
      });
      posProvider.socketService.on('order:paid', (_) {
        if (!_isMounted) return;
        context.read<OrdersProvider>().loadOrders();
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _branchProvider?.removeListener(_onBranchChanged);
    _isMounted = false;
    _refreshTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BranchTabWrapper(builder: (branchId) => _buildContent(branchId));
  }

  Widget _buildContent(String branchId) {
    return Consumer<OrdersProvider>(
      builder: (context, provider, _) {
        var orders = provider.orders.toList();
        if (_sourceFilter != 'ALL') {
          orders = orders.where((o) => o.source == _sourceFilter).toList();
        }
        if (_statusFilter != 'ALL') {
          orders = orders.where((o) => o.status == _statusFilter).toList();
        }

        return Column(
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Colors.black12)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'الطلبات (${provider.orders.length})',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const Spacer(),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _buildSourceChip('ALL', 'الكل'),
                            const SizedBox(width: 6),
                            _buildSourceChip('POS', '🖥️ POS'),
                            const SizedBox(width: 6),
                            _buildSourceChip('WEB', '🌐 ويب'),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _buildStatusChip('ALL', 'الكل'),
                        const SizedBox(width: 6),
                        _buildStatusChip('NEW', 'جديد'),
                        const SizedBox(width: 6),
                        _buildStatusChip('ACCEPTED', 'مقبول'),
                        const SizedBox(width: 6),
                        _buildStatusChip('PREPARING', 'تحضير'),
                        const SizedBox(width: 6),
                        _buildStatusChip('READY', 'جاهز'),
                        const SizedBox(width: 6),
                        _buildStatusChip('COMPLETED', 'مكتمل'),
                        const SizedBox(width: 6),
                        _buildStatusChip('CANCELLED', 'ملغي'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (provider.isLoading)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else if (orders.isEmpty)
              const Expanded(
                child: Center(
                  child: Text(
                    'لا توجد طلبات',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                ),
              )
            else
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () => provider.loadOrders(),
                  child: SingleChildScrollView(
                    child: _buildOrdersTable(orders, provider),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  List<Widget> _buildActions(
    BuildContext context,
    Order order,
    OrdersProvider provider,
  ) {
    final isPos = order.source == 'POS';
    final status = order.status;
    final isDeliveryDispatched = order.type == 'DELIVERY' &&
        (status == 'DELIVERY_WITH_DRIVER' || status == 'DELIVERY_AWAITING_CASH');
    final canEdit = (isPos || status == 'NEW' || status == 'CANCELLED') && !isDeliveryDispatched;
    final canDelete = true;

    final actions = <Widget>[];

    if (canEdit) {
      actions.addAll([
        IconButton(
          icon: const Icon(Icons.edit, color: Colors.blue, size: 20),
          tooltip: 'تعديل الطلب',
          onPressed: () => _showEditOrderDialog(order),
        ),
        const SizedBox(width: 4),
      ]);
    }

    if (canDelete) {
      actions.addAll([
        IconButton(
          icon: const Icon(Icons.delete, color: Colors.red, size: 20),
          tooltip: 'حذف الطلب',
          onPressed: () => _deleteOrder(order, provider),
        ),
        const SizedBox(width: 8),
      ]);
    }

    if (isPos) {
      actions.add(
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.grey.withAlpha(26),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Text(
            'مكتمل (POS)',
            style: TextStyle(
              color: Colors.grey,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      );
    } else {
      switch (status) {
        case 'NEW':
          actions.addAll([
            OutlinedButton.icon(
              icon: const Icon(Icons.close, size: 18),
              label: const Text('رفض'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.errorColor,
                side: const BorderSide(color: AppTheme.errorColor),
              ),
              onPressed: () => _rejectOrder(order.id, provider),
            ),
            const SizedBox(width: 8),
            ElevatedButton.icon(
              icon: const Icon(Icons.check, size: 18),
              label: const Text('قبول'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.successColor,
              ),
              onPressed: () => _acceptOrder(order.id, provider),
            ),
          ]);
        case 'ACCEPTED':
          actions.add(
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.blue.withAlpha(26),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'مقبول (قيد المعالجة)',
                style: TextStyle(
                  color: Colors.blue,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          );
        case 'PREPARING':
          actions.add(
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.orange.withAlpha(26),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'قيد التحضير',
                style: TextStyle(
                  color: Colors.orange,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          );
        case 'READY':
          actions.add(
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.green.withAlpha(26),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'جاهز',
                style: TextStyle(
                  color: Colors.green,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          );
        case 'COMPLETED':
          actions.add(
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.grey.withAlpha(26),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'مكتمل',
                style: TextStyle(
                  color: Colors.grey,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          );
      }
    }

    return actions;
  }

  // ─── Edit Order ───────────────────────────────────────────────

  Future<void> _showEditOrderDialog(Order order) async {
    final formKey = GlobalKey<FormState>();

    String selectedType = order.type;
    String selectedStatus = order.status;
    bool selectedIsPaid = order.isPaid;
    String? selectedPaymentMethod = order.paymentMethod;
    String? selectedAreaId = order.areaId;
    final addressController = TextEditingController(
      text: order.deliveryAddress ?? '',
    );
    final deliveryFeeController = TextEditingController(
      text: order.deliveryFee.toString(),
    );
    final discountController = TextEditingController(
      text: order.discount.toString(),
    );
    final taxController = TextEditingController(text: order.tax.toString());
    final notesController = TextEditingController(text: order.notes ?? '');

    List<Map<String, dynamic>> editableItems = order.items
        .map(
          (i) => {
            'productId': i.productId,
            'productName': i.productName,
            'sizeId': i.sizeId,
            'sizeName': i.sizeName,
            'quantity': i.quantity,
            'unitPrice': i.unitPrice,
            'totalPrice': i.totalPrice,
            'notes': i.notes,
          },
        )
        .toList();

    if (!mounted) return;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          double calcSubtotal = editableItems.fold(
            0,
            (sum, item) =>
                sum + (item['unitPrice'] as num) * (item['quantity'] as int),
          );
          double delivery = double.tryParse(deliveryFeeController.text) ?? 0;
          double disc = double.tryParse(discountController.text) ?? 0;
          double t = double.tryParse(taxController.text) ?? 0;
          double grandTotal = calcSubtotal + delivery + t - disc;

          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: Text('تعديل الطلب #${order.orderNumber}'),
              content: SizedBox(
                width: 640,
                height: 520,
                child: Form(
                  key: formKey,
                  child: ListView(
                    children: [
                      // Read-only info
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.grey.withAlpha(13),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          children: [
                            _infoRow('رقم الطلب', '#${order.orderNumber}'),
                            _infoRow(
                              'التاريخ',
                              Formatters.formatDateTime(order.createdAt),
                            ),
                            _infoRow(
                              'المصدر',
                              order.source == 'POS' ? 'كاشير' : 'ويب',
                            ),
                            _infoRow(
                              'العميل',
                              '${order.customerName ?? ''} - ${order.customerPhone}',
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Editable fields
                      DropdownButtonFormField<String>(
                        value: selectedType,
                        decoration: const InputDecoration(
                          labelText: 'نوع الطلب',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'DINE_IN',
                            child: Text('🍽️ صالة'),
                          ),
                          DropdownMenuItem(
                            value: 'PICKUP_UNPAID',
                            child: Text('🍔 استلام'),
                          ),
                          DropdownMenuItem(
                            value: 'DELIVERY',
                            child: Text('🚚 توصيل'),
                          ),
                        ],
                        onChanged: (v) =>
                            setDialogState(() => selectedType = v!),
                      ),
                      const SizedBox(height: 12),

                      DropdownButtonFormField<String>(
                        value: selectedStatus,
                        decoration: const InputDecoration(labelText: 'الحالة'),
                        items: order.source == 'POS'
                            ? const [
                                DropdownMenuItem(
                                  value: 'NEW',
                                  child: Text('جديد'),
                                ),
                                DropdownMenuItem(
                                  value: 'COMPLETED',
                                  child: Text('مكتمل'),
                                ),
                                DropdownMenuItem(
                                  value: 'CANCELLED',
                                  child: Text('ملغي'),
                                ),
                              ]
                            : const [
                                DropdownMenuItem(
                                  value: 'NEW',
                                  child: Text('جديد'),
                                ),
                                DropdownMenuItem(
                                  value: 'ACCEPTED',
                                  child: Text('مقبول'),
                                ),
                                DropdownMenuItem(
                                  value: 'PREPARING',
                                  child: Text('قيد التحضير'),
                                ),
                                DropdownMenuItem(
                                  value: 'READY',
                                  child: Text('جاهز'),
                                ),
                                DropdownMenuItem(
                                  value: 'COMPLETED',
                                  child: Text('مكتمل'),
                                ),
                                DropdownMenuItem(
                                  value: 'CANCELLED',
                                  child: Text('ملغي'),
                                ),
                              ],
                        onChanged: (v) =>
                            setDialogState(() => selectedStatus = v!),
                      ),
                      const SizedBox(height: 12),

                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<bool>(
                              value: selectedIsPaid,
                              decoration: const InputDecoration(
                                labelText: 'حالة الدفع',
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: true,
                                  child: Text('مدفوع'),
                                ),
                                DropdownMenuItem(
                                  value: false,
                                  child: Text('غير مدفوع'),
                                ),
                              ],
                              onChanged: (v) =>
                                  setDialogState(() => selectedIsPaid = v!),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: DropdownButtonFormField<String?>(
                              value: selectedPaymentMethod,
                              decoration: const InputDecoration(
                                labelText: 'طريقة الدفع',
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: null,
                                  child: Text('--'),
                                ),
                                DropdownMenuItem(
                                  value: 'CASH',
                                  child: Text('💰 كاش'),
                                ),
                                DropdownMenuItem(
                                  value: 'CARD',
                                  child: Text('💳 بطاقة'),
                                ),
                                DropdownMenuItem(
                                  value: 'ONLINE',
                                  child: Text('🌐 أونلاين'),
                                ),
                              ],
                              onChanged: (v) => setDialogState(
                                () => selectedPaymentMethod = v,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      if (selectedType == 'DELIVERY') ...[
                        TextFormField(
                          controller: addressController,
                          decoration: const InputDecoration(
                            labelText: 'عنوان التوصيل',
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],

                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: deliveryFeeController,
                              decoration: const InputDecoration(
                                labelText: 'رسوم التوصيل',
                              ),
                              keyboardType: TextInputType.number,
                              onChanged: (_) => setDialogState(() {}),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: discountController,
                              decoration: const InputDecoration(
                                labelText: 'الخصم',
                              ),
                              keyboardType: TextInputType.number,
                              onChanged: (_) => setDialogState(() {}),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: taxController,
                              decoration: const InputDecoration(
                                labelText: 'الضريبة',
                              ),
                              keyboardType: TextInputType.number,
                              onChanged: (_) => setDialogState(() {}),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      TextFormField(
                        controller: notesController,
                        decoration: const InputDecoration(labelText: 'ملاحظات'),
                        maxLines: 2,
                      ),
                      const SizedBox(height: 16),

                      // Items section
                      Row(
                        children: [
                          const Icon(Icons.shopping_bag, size: 16),
                          const SizedBox(width: 6),
                          const Text(
                            'المنتجات',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          const Spacer(),
                          TextButton.icon(
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text(
                              'إضافة منتج',
                              style: TextStyle(fontSize: 12),
                            ),
                            onPressed: () =>
                                _addItemToOrder(editableItems, setDialogState),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ...editableItems.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final item = entry.value;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.grey.withAlpha(13),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item['productName'] ?? '',
                                      style: const TextStyle(fontSize: 13),
                                    ),
                                    if (item['sizeName'] != null)
                                      Text(
                                        item['sizeName'],
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.grey[500],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              SizedBox(
                                width: 60,
                                child: TextFormField(
                                  initialValue: item['quantity'].toString(),
                                  decoration: const InputDecoration(
                                    labelText: 'الكمية',
                                    isDense: true,
                                    contentPadding: EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 8,
                                    ),
                                  ),
                                  keyboardType: TextInputType.number,
                                  onChanged: (v) {
                                    setDialogState(() {
                                      item['quantity'] = int.tryParse(v) ?? 1;
                                      item['totalPrice'] =
                                          (item['unitPrice'] as num) *
                                          (item['quantity'] as int);
                                    });
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${(item['unitPrice'] as num).toStringAsFixed(0)} ج.م',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.grey[600],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(
                                  Icons.remove_circle,
                                  size: 18,
                                  color: Colors.red,
                                ),
                                onPressed: () {
                                  setDialogState(
                                    () => editableItems.removeAt(idx),
                                  );
                                },
                              ),
                            ],
                          ),
                        );
                      }),

                      const Divider(height: 24),

                      // Totals
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.green.withAlpha(13),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          children: [
                            _totalRow('المجموع الفرعي', calcSubtotal),
                            if (delivery > 0)
                              _totalRow('رسوم التوصيل', delivery),
                            if (disc > 0)
                              _totalRow('الخصم', -disc, isNegative: true),
                            if (t > 0) _totalRow('الضريبة', t),
                            const Divider(height: 8),
                            _totalRow('الإجمالي', grandTotal, isBold: true),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('إلغاء'),
                ),
                ElevatedButton(
                  onPressed: () async {
                    if (!formKey.currentState!.validate()) return;
                    Navigator.pop(ctx);
                    await _saveOrderEdit(
                      order,
                      selectedType,
                      selectedStatus,
                      selectedIsPaid,
                      selectedPaymentMethod,
                      selectedAreaId,
                      addressController.text,
                      double.tryParse(deliveryFeeController.text) ?? 0,
                      double.tryParse(discountController.text) ?? 0,
                      double.tryParse(taxController.text) ?? 0,
                      notesController.text,
                      editableItems,
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.successColor,
                  ),
                  child: const Text('حفظ التغييرات'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Text(
            '$label: ',
            style: TextStyle(fontSize: 12, color: Colors.grey[600]),
          ),
          Text(
            value,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }

  Widget _totalRow(
    String label,
    double amount, {
    bool isBold = false,
    bool isNegative = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: Colors.grey[600])),
          const Spacer(),
          Text(
            '${isNegative ? '- ' : ''}${amount.abs().toStringAsFixed(2)} ج.م',
            style: TextStyle(
              fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
              fontSize: isBold ? 14 : 12,
              color: isNegative ? Colors.red : null,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _addItemToOrder(
    List<Map<String, dynamic>> items,
    void Function(void Function()) setDialogState,
  ) async {
    final products = context.read<ProductsProvider>().products;
    if (!mounted) return;

    Product? selectedProduct;
    String? selectedSizeId;
    int quantity = 1;

    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: StatefulBuilder(
          builder: (ctx2, innerSetState) {
            return AlertDialog(
              title: const Text('إضافة منتج'),
              content: SizedBox(
                width: 300,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<Product>(
                      value: selectedProduct,
                      decoration: const InputDecoration(labelText: 'المنتج'),
                      items: products
                          .map(
                            (p) => DropdownMenuItem(
                              value: p,
                              child: Text(p.nameAr),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => innerSetState(() {
                        selectedProduct = v;
                        selectedSizeId = v?.sizes.first.id;
                      }),
                    ),
                    const SizedBox(height: 12),
                    if (selectedProduct != null &&
                        selectedProduct!.sizes.length > 1)
                      DropdownButtonFormField<String>(
                        value: selectedSizeId,
                        decoration: const InputDecoration(labelText: 'المقاس'),
                        items: selectedProduct!.sizes
                            .map(
                              (s) => DropdownMenuItem(
                                value: s.id,
                                child: Text(s.nameAr),
                              ),
                            )
                            .toList(),
                        onChanged: (v) =>
                            innerSetState(() => selectedSizeId = v),
                      ),
                    const SizedBox(height: 12),
                    TextFormField(
                      initialValue: '1',
                      decoration: const InputDecoration(labelText: 'الكمية'),
                      keyboardType: TextInputType.number,
                      onChanged: (v) => quantity = int.tryParse(v) ?? 1,
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('إلغاء'),
                ),
                ElevatedButton(
                  onPressed: () {
                    if (selectedProduct == null) return;
                    final size = selectedProduct!.sizes.firstWhere(
                      (s) => s.id == selectedSizeId,
                      orElse: () => selectedProduct!.sizes.first,
                    );
                    Navigator.pop(ctx, {
                      'productId': selectedProduct!.id,
                      'productName': selectedProduct!.nameAr,
                      'sizeId': size.id,
                      'sizeName': size.nameAr,
                      'quantity': quantity,
                      'unitPrice': size.price,
                      'totalPrice': size.price * quantity,
                      'notes': null,
                    });
                  },
                  child: const Text('إضافة'),
                ),
              ],
            );
          },
        ),
      ),
    );

    if (result != null) {
      setDialogState(() => items.add(result));
    }
  }

  Future<void> _saveOrderEdit(
    Order order,
    String type,
    String status,
    bool isPaid,
    String? paymentMethod,
    String? areaId,
    String deliveryAddress,
    double deliveryFee,
    double discount,
    double tax,
    String notes,
    List<Map<String, dynamic>> items,
  ) async {
    final provider = context.read<OrdersProvider>();
    final updated = await provider.updateOrder(order.id, {
      'type': type,
      'status': status,
      'isPaid': isPaid,
      'paymentMethod': paymentMethod,
      'deliveryAddress': deliveryAddress.isEmpty ? null : deliveryAddress,
      'areaId': areaId,
      'deliveryFee': deliveryFee,
      'discount': discount,
      'tax': tax,
      'notes': notes.isEmpty ? null : notes,
      'items': items,
    });

    if (!mounted) return;
    if (updated != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم تحديث الطلب #${order.orderNumber}'),
          backgroundColor: Colors.green,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('فشل تحديث الطلب'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  // ─── Delete Order ─────────────────────────────────────────────

  Future<void> _deleteOrder(Order order, OrdersProvider provider) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف الطلب'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('هل أنت متأكد من حذف الطلب #${order.orderNumber}؟'),
              if (order.status == 'COMPLETED') ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.red.withAlpha(26),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.warning, color: Colors.red, size: 18),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'هذا الطلب مكتمل. الحذف سيؤثر على التقارير المالية.',
                          style: TextStyle(color: Colors.red, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              child: const Text('نعم، حذف'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !mounted) return;

    final success = await provider.deleteOrder(order.id);
    if (!mounted) return;
    if (success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم حذف الطلب #${order.orderNumber}'),
          backgroundColor: Colors.green,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('فشل حذف الطلب'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  // ─── Accept / Reject ──────────────────────────────────────────

  Future<void> _acceptOrder(String orderId, OrdersProvider provider) async {
    final success = await provider.acceptOrder(orderId);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(success ? 'تم قبول الطلب' : 'فشل قبول الطلب'),
          backgroundColor: success ? Colors.green : Colors.red,
        ),
      );
    }
  }

  Future<void> _rejectOrder(String orderId, OrdersProvider provider) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تأكيد الرفض'),
          content: const Text('هل أنت متأكد من رفض هذا الطلب؟'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              child: const Text('رفض'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    final success = await provider.rejectOrder(orderId);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(success ? 'تم رفض الطلب' : 'فشل رفض الطلب'),
          backgroundColor: success ? Colors.orange : Colors.red,
        ),
      );
    }
  }

  Widget _buildOrdersTable(List<Order> orders, OrdersProvider provider) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildOrderTableHeader(),
        ...orders.map((order) => _buildOrderRow(order, provider)),
      ],
    );
  }

  Widget _buildOrderTableHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: Colors.grey.withAlpha(20)),
      child: Row(
        children: [
          const SizedBox(
            width: 80,
            child: Text('#', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          const Expanded(
            flex: 2,
            child: Text(
              'العميل',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          const Expanded(
            flex: 2,
            child: Text(
              'التاريخ',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(
            width: 80,
            child: Text(
              'النوع',
              style: TextStyle(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(
            width: 100,
            child: Text(
              'الإجمالي',
              style: TextStyle(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(
            width: 90,
            child: Text(
              'الحالة',
              style: TextStyle(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(
            width: 80,
            child: Text(
              'المصدر',
              style: TextStyle(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(
            width: 100,
            child: Text(
              'الإجراءات',
              style: TextStyle(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderRow(Order order, OrdersProvider provider) {
    final isExpanded = _expandedOrders.contains(order.id);
    final isPosSource = order.source == 'POS';

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: () {
            setState(() {
              if (isExpanded) {
                _expandedOrders.remove(order.id);
              } else {
                _expandedOrders.add(order.id);
              }
            });
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: Colors.grey.withAlpha(25)),
              ),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 80,
                  child: Text(
                    '#${order.orderNumber}',
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        order.customerName ?? order.customerPhone,
                        style: const TextStyle(fontSize: 13),
                      ),
                      Text(
                        order.typeLabel,
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    Formatters.formatDateTime(order.createdAt),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                SizedBox(
                  width: 80,
                  child: Text(
                    order.typeLabel,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                SizedBox(
                  width: 100,
                  child: Text(
                    Formatters.formatCurrency(order.total),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryColor,
                    ),
                  ),
                ),
                SizedBox(
                  width: 90,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: _getStatusColor(order.status).withAlpha(26),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        order.statusLabel,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: _getStatusColor(order.status),
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 80,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: isPosSource
                            ? Colors.green.withAlpha(26)
                            : Colors.purple.withAlpha(26),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isPosSource ? Icons.point_of_sale : Icons.language,
                            size: 12,
                            color: isPosSource ? Colors.green : Colors.purple,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            isPosSource ? 'كاشير' : 'ويب',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: isPosSource ? Colors.green : Colors.purple,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 100,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: _buildCompactActions(order, provider),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (isExpanded) _buildOrderDetails(order, provider),
      ],
    );
  }

  Widget _buildOrderDetails(Order order, OrdersProvider provider) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.grey.withAlpha(8),
        border: Border(bottom: BorderSide(color: Colors.grey.withAlpha(25))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.person, size: 16, color: Colors.grey[600]),
              const SizedBox(width: 4),
              Text(order.customerName ?? 'بدون اسم'),
              const SizedBox(width: 16),
              Icon(Icons.phone, size: 16, color: Colors.grey[600]),
              const SizedBox(width: 4),
              Text(Formatters.formatPhoneNumber(order.customerPhone)),
            ],
          ),
          if (order.deliveryAddress != null) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(Icons.location_on, size: 16, color: Colors.grey[600]),
                const SizedBox(width: 4),
                Expanded(child: Text(order.deliveryAddress!)),
              ],
            ),
          ],
          const Divider(height: 12),
          ...order.items.map(
            (item) => Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Text('${item.quantity}x '),
                  Expanded(
                    child: Text(
                      item.productName +
                          (item.sizeName != null ? ' (${item.sizeName})' : ''),
                    ),
                  ),
                  Text(Formatters.formatCurrency(item.totalPrice)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'المجموع: ${Formatters.formatCurrency(order.total)}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: order.isPaid
                      ? Colors.green.withAlpha(26)
                      : Colors.orange.withAlpha(26),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  order.isPaid ? 'مدفوع' : 'غير مدفوع',
                  style: TextStyle(
                    fontSize: 12,
                    color: order.isPaid ? Colors.green : Colors.orange,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 12),
          _buildCashierAttribution(order),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton.icon(
                icon: const Icon(Icons.history, size: 16),
                label: const Text('سجل الإجراءات', style: TextStyle(fontSize: 12)),
                onPressed: () => _showActionLogsDialog(order),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: _buildActions(context, order, provider),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCashierAttribution(Order order) {
    final rows = <Widget>[];

    void addRow(IconData icon, String label, String? value, {Color? color}) {
      if (value == null || value.isEmpty) return;
      rows.add(Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: Row(
          children: [
            Icon(icon, size: 14, color: color ?? Colors.grey[600]),
            const SizedBox(width: 4),
            Text(
              '$label: ',
              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
            ),
            Expanded(
              child: Text(
                value,
                style: TextStyle(fontSize: 12, color: color ?? Colors.grey[800]),
              ),
            ),
          ],
        ),
      ));
    }

    final createdBy = order.createdByName ?? order.cashierName;
    addRow(Icons.person_add_outlined, 'أنشأه', createdBy, color: Colors.blueGrey[600]);

    if (order.source == 'WEB') {
      if (order.status != 'REJECTED' && order.acceptedByName != null) {
        addRow(Icons.check_circle_outline, 'قبله', order.acceptedByName, color: Colors.green[700]);
      }
      if (order.status == 'REJECTED' || order.status == 'CANCELLED') {
        final rejectedBy = order.rejectedByName ?? order.cashierName;
        addRow(Icons.cancel_outlined, 'رفضه', rejectedBy, color: Colors.red[700]);
        if (order.rejectionReason != null) {
          addRow(Icons.info_outline, 'السبب', order.rejectionReason, color: Colors.red[600]);
        }
      }
    }

    if (order.isPaid && order.paidByName != null) {
      addRow(Icons.payments_outlined, 'استلم الدفع', order.paidByName, color: Colors.green[700]);
    }

    if (order.handedToDriverByName != null) {
      addRow(Icons.delivery_dining, 'سلّمه للسواق', order.handedToDriverByName, color: Colors.orange[700]);
    }

    if (rows.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.blue.withAlpha(10),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.blue.withAlpha(30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.badge_outlined, size: 14, color: Colors.blue[700]),
              const SizedBox(width: 4),
              Text(
                'تفاصيل التنفيذ',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.blue[700]),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ...rows,
        ],
      ),
    );
  }

  Future<void> _showActionLogsDialog(Order order) async {
    final api = context.read<RestaurantApiService>();
    final logs = await api.getOrderActionLogs(order.id);

    if (!mounted) return;

    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('سجل إجراءات الطلب #${order.orderNumber}'),
          content: SizedBox(
            width: 480,
            child: logs.isEmpty
                ? const Center(child: Text('لا توجد سجلات'))
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: logs.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final log = logs[i];
                      return ListTile(
                        dense: true,
                        leading: _getActionIcon(log.action),
                        title: Text(log.actionLabel, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                        subtitle: log.cashierName != null
                            ? Text('بواسطة: ${log.cashierName}', style: const TextStyle(fontSize: 12))
                            : null,
                        trailing: Text(
                          Formatters.formatDateTime(log.timestamp),
                          style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                        ),
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
          ],
        ),
      ),
    );
  }

  Widget _getActionIcon(String action) {
    switch (action) {
      case 'created': return const Icon(Icons.add_circle_outline, color: Colors.blue, size: 20);
      case 'accepted': return const Icon(Icons.check_circle_outline, color: Colors.green, size: 20);
      case 'rejected': return const Icon(Icons.cancel_outlined, color: Colors.red, size: 20);
      case 'paid': return const Icon(Icons.payments_outlined, color: Colors.green, size: 20);
      case 'handed_to_driver': return const Icon(Icons.delivery_dining, color: Colors.orange, size: 20);
      case 'completed': return const Icon(Icons.done_all, color: Colors.grey, size: 20);
      default: return const Icon(Icons.info_outline, color: Colors.grey, size: 20);
    }
  }

  List<Widget> _buildCompactActions(Order order, OrdersProvider provider) {
    final isDeliveryDispatched = order.type == 'DELIVERY' &&
        (order.status == 'DELIVERY_WITH_DRIVER' || order.status == 'DELIVERY_AWAITING_CASH');

    final actions = <Widget>[];
    if (order.source != 'POS' && order.status == 'NEW') {
      actions.addAll([
        IconButton(
          icon: const Icon(Icons.close, size: 16, color: AppTheme.errorColor),
          onPressed: () => _rejectOrder(order.id, provider),
          tooltip: 'رفض',
        ),
        IconButton(
          icon: const Icon(Icons.check, size: 16, color: Colors.green),
          onPressed: () => _acceptOrder(order.id, provider),
          tooltip: 'قبول',
        ),
      ]);
    }
    if (!isDeliveryDispatched) {
      actions.add(
        IconButton(
          icon: const Icon(Icons.edit, size: 16, color: AppTheme.accentColor),
          onPressed: () => _showEditOrderDialog(order),
          tooltip: 'تعديل',
        ),
      );
    }
    actions.add(
      IconButton(
        icon: const Icon(Icons.delete, size: 16, color: AppTheme.errorColor),
        onPressed: () => _deleteOrder(order, provider),
        tooltip: 'حذف',
      ),
    );
    return actions;
  }

  // ─── Filter Widgets ───────────────────────────────────────────

  Widget _buildSourceChip(String value, String label) {
    final selected = _sourceFilter == value;
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: selected,
      onSelected: (_) => setState(() => _sourceFilter = value),
    );
  }

  Widget _buildStatusChip(String value, String label) {
    final selected = _statusFilter == value;
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: selected,
      onSelected: (_) => setState(() => _statusFilter = value),
    );
  }

  Color _getStatusColor(String status) {
    switch (status) {
      case 'NEW':
        return Colors.blue;
      case 'ACCEPTED':
        return AppTheme.warningColor;
      case 'PREPARING':
        return AppTheme.accentColor;
      case 'READY':
        return AppTheme.successColor;
      case 'COMPLETED':
        return Colors.grey;
      case 'CANCELLED':
        return AppTheme.errorColor;
      default:
        return Colors.grey;
    }
  }
}

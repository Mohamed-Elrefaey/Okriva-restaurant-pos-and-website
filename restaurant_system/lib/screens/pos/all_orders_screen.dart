import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/order_model.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:restaurant_system/providers/branch_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:restaurant_system/providers/pos_provider.dart';
import 'package:restaurant_system/services/local_auth_service.dart';
import 'package:restaurant_system/services/local_database.dart';
import 'package:restaurant_system/services/print_service.dart';
import 'package:restaurant_system/services/shift_service.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'package:restaurant_system/widgets/pos/edit_order_dialog.dart';
import 'package:quickserve_shared/utils/log.dart';

class AllOrdersScreen extends StatefulWidget {
  const AllOrdersScreen({super.key});

  @override
  State<AllOrdersScreen> createState() => _AllOrdersScreenState();
}

class _AllOrdersScreenState extends State<AllOrdersScreen> {
  List<Order> _orders = [];
  bool _isLoading = true;
  String _filterSource = 'ALL';
  String _filterType = 'ALL';
  String _filterStatus = 'ALL';
  String _filterPayment = 'ALL';
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _shiftLabel = '';
  bool _hasNoShiftEver = false;
  PosProvider? _posProvider;
  bool _lastShiftActive = false;
  Timer? _cancelWindowTimer;

  @override
  void initState() {
    super.initState();
    _loadOrders();
    _cancelWindowTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted && _hasOrdersNearCancelExpiry()) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _posProvider = context.read<PosProvider>();
      _lastShiftActive = _posProvider!.hasActiveShift;
      _posProvider!.addListener(_onShiftChanged);
    });
  }

  void _onShiftChanged() {
    final pos = _posProvider;
    if (pos == null || !mounted) return;
    if (pos.hasActiveShift != _lastShiftActive) {
      _lastShiftActive = pos.hasActiveShift;
      _loadOrders();
    }
  }

  @override
  void dispose() {
    _cancelWindowTimer?.cancel();
    _posProvider?.removeListener(_onShiftChanged);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadOrders() async {
    if (!mounted) return;
    setState(() => _isLoading = true);

    // Use BranchProvider first (matches the migrated restaurant_id in the order
    // table), then fall back to auth user fields.
    final branchId =
        context.read<BranchProvider>().currentBranchId ??
        context.read<AuthProvider>().currentUser?.branchId ??
        context.read<AuthProvider>().currentUser?.restaurantId ??
        LocalAuthService.currentUser?.restaurantId ??
        '';

    if (branchId.isEmpty) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }

    final shiftRange = await ShiftService.getDisplayShiftRange(branchId);

    if (shiftRange == null) {
      if (mounted) {
        setState(() {
          _orders = [];
          _shiftLabel = 'لا يوجد شيفت';
          _hasNoShiftEver = true;
          _isLoading = false;
        });
      }
      return;
    }

    List<Map<String, dynamic>> rawOrders;
    try {
      rawOrders = await LocalDatabase.getOrdersInShiftRange(
        branchId: branchId,
        startedAtMs: shiftRange.start.millisecondsSinceEpoch,
        endedAtMs: shiftRange.isActive
            ? null
            : shiftRange.end.millisecondsSinceEpoch,
        shiftId: shiftRange.shiftId,
      );
    } catch (e) {
      Log.e('AllOrders', '⚠️ AllOrders: shift range query error: $e');
      rawOrders = [];
    }

    // Fetch items for all orders in one query, then attach before parsing.
    // getOrdersInShiftRange queries only the "order" table (no join), so
    // Order.fromJson would otherwise always see items: null → empty list.
    final orderIds = rawOrders
        .map((o) => o['id'] as String? ?? '')
        .where((id) => id.isNotEmpty)
        .toList();
    final itemsByOrderId = await LocalDatabase.getItemsByOrderIds(orderIds);

    final parsed = <Order>[];
    for (final o in rawOrders) {
      try {
        final orderId = o['id'] as String? ?? '';
        final enriched = Map<String, dynamic>.from(o)
          ..['items'] = itemsByOrderId[orderId] ?? [];
        parsed.add(Order.fromJson(enriched));
      } catch (e) {
        Log.e('AllOrders', '⚠️ AllOrders: parse error for ${o['id']}: $e');
      }
    }
    parsed.sort((a, b) => b.createdAt.compareTo(a.createdAt));

    final startStr = _formatShiftTime(shiftRange.start);
    final endStr = shiftRange.isActive
        ? 'الآن'
        : _formatShiftTime(shiftRange.end);

    if (mounted) {
      setState(() {
        _orders = parsed;
        _shiftLabel = shiftRange.isActive
            ? 'الشيفت الحالي: $startStr — $endStr'
            : 'آخر شيفت: $startStr — $endStr';
        _hasNoShiftEver = false;
        _isLoading = false;
      });
    }
    Log.d(
      'AllOrders',
      '📋 AllOrders: loaded ${parsed.length} orders for shift [$startStr–$endStr]',
    );
  }

  String _formatShiftTime(DateTime dt) {
    final cairo = dt.add(const Duration(hours: 2));
    return '${cairo.hour.toString().padLeft(2, '0')}:${cairo.minute.toString().padLeft(2, '0')}';
  }

  List<Order> get _filteredOrders {
    var filtered = _orders;
    if (_filterSource != 'ALL') {
      filtered = filtered.where((o) => o.source == _filterSource).toList();
    }
    if (_filterType != 'ALL') {
      if (_filterType == 'PICKUP') {
        filtered = filtered
            .where((o) => o.type.toUpperCase().contains('PICKUP'))
            .toList();
      } else {
        filtered = filtered.where((o) => o.type == _filterType).toList();
      }
    }
    if (_filterStatus != 'ALL') {
      filtered = filtered.where((o) => o.status == _filterStatus).toList();
    }
    if (_filterPayment != 'ALL') {
      final isPaidFilter = _filterPayment == 'PAID';
      filtered = filtered.where((o) => o.isPaid == isPaidFilter).toList();
    }
    if (_searchQuery.isNotEmpty) {
      final query = _searchQuery.toLowerCase();
      filtered = filtered.where((o) {
        final displayNumber = o.displayOrderNumber;
        final serialMatch = RegExp(r'[#*]?(\d+)').firstMatch(displayNumber);
        final serialNum = serialMatch?.group(1) ?? '';
        return displayNumber.toLowerCase().contains(query) ||
            serialNum.contains(query) ||
            (o.customerName?.toLowerCase().contains(query) ?? false) ||
            o.customerPhone.contains(query);
      }).toList();
    }
    return filtered;
  }

  bool _canEdit(Order order) {
    if (order.status == 'COMPLETED') return false;
    if (order.status == 'CANCELLED') return false;
    if (order.status == 'REJECTED') return false;
    if (order.type == 'DELIVERY' &&
        (order.status == 'DELIVERY_WITH_DRIVER' ||
            order.status == 'DELIVERY_AWAITING_CASH')) {
      return false;
    }
    return true;
  }

  static const int _cancelWindowMs = 2 * 60 * 60 * 1000;

  bool _canCancel(Order order) {
    const nonCancellable = {
      'COMPLETED',
      'DELIVERY_WITH_DRIVER',
      'DELIVERY_AWAITING_CASH',
      'CANCELLED',
      'REJECTED',
    };
    if (nonCancellable.contains(order.status)) return false;
    final ageMs = DateTime.now().difference(order.createdAt).inMilliseconds;
    return ageMs <= _cancelWindowMs;
  }

  Duration? _cancelRemainingTime(Order order) {
    final ageMs = DateTime.now().difference(order.createdAt).inMilliseconds;
    final remaining = _cancelWindowMs - ageMs;
    if (remaining <= 0) return null;
    return Duration(milliseconds: remaining);
  }

  String _cancelTooltip(Order order) {
    final rem = _cancelRemainingTime(order);
    if (rem == null) return 'إلغاء الطلب';
    final h = rem.inHours;
    final m = rem.inMinutes % 60;
    final timeStr = h > 0 ? '$h س $m د' : '$m دقيقة';
    return 'إلغاء الطلب · متبقي $timeStr';
  }

  bool _hasOrdersNearCancelExpiry() {
    return _orders.any((o) {
      final rem = _cancelRemainingTime(o);
      return rem != null && rem.inMinutes <= 2;
    });
  }

  Future<void> _cancelOrder(Order order) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إلغاء الطلب'),
          content: Text(
            'هل أنت متأكد من إلغاء الطلب رقم ${order.displayOrderNumber}؟\n'
            'لا يمكن التراجع عن هذا الإجراء.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('تراجع'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text(
                'إلغاء الطلب',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    final api = context.read<RestaurantApiService>();

    try {
      final serverId = await LocalDatabase.getServerIdForLocalId(
        'orders',
        order.id,
      );
      await LocalDatabase.updateOrderStatusAndEnqueue(
        order.id,
        'CANCELLED',
        serverId: serverId,
      );
      api
          .updateOrderStatus(serverId ?? order.id, 'CANCELLED')
          .catchError((_) => null);
      if (mounted) _loadOrders();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('فشل إلغاء الطلب. حاول مرة أخرى.'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _editOrder(Order order) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => EditOrderDialog(order: order),
    );
    if (result == true && mounted) {
      _loadOrders();
    }
  }

  void _showPrintMenu(Order order) {
    showMenu<String>(
      context: context,
      position: const RelativeRect.fromLTRB(100, 100, 100, 100),
      items: [
        const PopupMenuItem(
          value: 'kitchen',
          child: Row(
            children: [
              Icon(Icons.restaurant, size: 18),
              SizedBox(width: 8),
              Text('طبخ'),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'invoice',
          child: Row(
            children: [
              Icon(Icons.receipt_long, size: 18),
              SizedBox(width: 8),
              Text('فاتورة'),
            ],
          ),
        ),
        if (order.type == 'DELIVERY')
          const PopupMenuItem(
            value: 'delivery',
            child: Row(
              children: [
                Icon(Icons.delivery_dining, size: 18),
                SizedBox(width: 8),
                Text('توصيل'),
              ],
            ),
          ),
      ],
    ).then((value) {
      if (value == null || !mounted) return;
      _printOrder(order, value);
    });
  }

  Future<void> _printOrder(Order order, String type) async {
    try {
      final printService = context.read<PrintService>();
      final api = context.read<RestaurantApiService>();

      final fullMap = await OfflineDatabaseService.getOrderById(order.id);
      final fullOrder = fullMap != null ? Order.fromJson(fullMap) : order;

      switch (type) {
        case 'kitchen':
          await printService.printKitchenReceiptFromOrder(fullOrder);
          break;
        case 'invoice':
          await printService.printCustomerInvoice(fullOrder);
          break;
        case 'delivery':
          if (fullOrder.type == 'DELIVERY') {
            await printService.printDeliveryReceiptFromOrder(
              fullOrder,
              copies: 2,
            );
          }
          break;
      }

      await api.markOrderPrinted(order.id);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('خطأ في الطباعة: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  // ─── Details bottom sheet ─────────────────────────────────────────────────

  void _showDetailsBottomSheet(Order order) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.55,
          maxChildSize: 0.9,
          builder: (_, controller) => SingleChildScrollView(
            controller: controller,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            child: _buildOrderDetails(order),
          ),
        ),
      ),
    );
  }

  // ─── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('جميع الطلبات', style: TextStyle(fontSize: 16)),
            if (_shiftLabel.isNotEmpty)
              Text(
                _shiftLabel,
                style: const TextStyle(fontSize: 11, color: Colors.white70),
              ),
          ],
        ),
        centerTitle: false,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadOrders,
            tooltip: 'تحديث',
          ),
        ],
      ),
      body: Column(
        children: [
          // ── Filters ────────────────────────────────────────────────────────
          _buildFilterRow(),

          // ── Table area ────────────────────────────────────────────────────
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _filteredOrders.isEmpty
                ? Center(
                    child: _hasNoShiftEver
                        ? const Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.hourglass_empty,
                                size: 56,
                                color: Colors.grey,
                              ),
                              SizedBox(height: 12),
                              Text(
                                'ابدأ الشيفت لعرض الطلبات',
                                style: TextStyle(
                                  color: Colors.grey,
                                  fontSize: 15,
                                ),
                              ),
                            ],
                          )
                        : Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.receipt_long,
                                size: 56,
                                color: Colors.grey,
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                'لا توجد طلبات في هذا الشيفت',
                                style: TextStyle(color: Colors.grey),
                              ),
                              if (_shiftLabel.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  _shiftLabel,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.grey,
                                  ),
                                ),
                              ],
                            ],
                          ),
                  )
                : RefreshIndicator(
                    onRefresh: _loadOrders,
                    child: _buildOrdersTable(_filteredOrders),
                  ),
          ),
        ],
      ),
    );
  }

  // ─── Table ────────────────────────────────────────────────────────────────

  Widget _buildOrdersTable(List<Order> orders) {
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                scrollDirection: Axis.vertical,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: constraints.maxWidth),
                    child: DataTable(
                      showCheckboxColumn: false,
                      headingRowHeight: 42,
                      dataRowMinHeight: 40,
                      dataRowMaxHeight: double.infinity,
                      columnSpacing: 0,
                      horizontalMargin: 10,
                      headingRowColor: WidgetStateProperty.all(
                        Colors.blueGrey.shade800,
                      ),
                      border: TableBorder.all(
                        color: Colors.grey.shade700,
                        width: 1,
                      ),
                      columns: const [
                        DataColumn(
                          label: SizedBox(width: 55, child: _ColHeader('رقم')),
                        ),
                        DataColumn(
                          label: SizedBox(
                            width: 80,
                            child: _ColHeader('النوع'),
                          ),
                        ),
                        DataColumn(
                          label: SizedBox(
                            width: 110,
                            child: _ColHeader('العميل'),
                          ),
                        ),
                        DataColumn(
                          label: SizedBox(
                            width: 210,
                            child: _ColHeader('المنتجات'),
                          ),
                        ),
                        DataColumn(
                          label: SizedBox(
                            width: 90,
                            child: _ColHeader('الإجمالي'),
                          ),
                        ),
                        DataColumn(
                          label: SizedBox(
                            width: 90,
                            child: _ColHeader('الحالة'),
                          ),
                        ),
                        DataColumn(
                          label: SizedBox(
                            width: 65,
                            child: _ColHeader('الوقت'),
                          ),
                        ),
                        DataColumn(
                          label: SizedBox(
                            width: 90,
                            child: _ColHeader('إجراء'),
                          ),
                        ),
                      ],
                      // Display number = position sorted oldest→newest (#1=first, #N=latest).
                      // This avoids showing duplicate '#1' values when a shift spans
                      // midnight: the server's daily serial resets at midnight so
                      // simpleOrderNumber repeats across days and cannot be trusted
                      // for unique display. The position index is always unique here.
                      rows: List.generate(
                        orders.length,
                        (i) => _buildDataRow(orders[i]),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        _buildSummaryBar(orders),
      ],
    );
  }

  DataRow _buildDataRow(Order order) {
    final type = order.type.toUpperCase();
    final cairo = _toCairoTime(order.createdAt);
    final hh = cairo.hour.toString().padLeft(2, '0');
    final mm = cairo.minute.toString().padLeft(2, '0');

    final name = order.customerName ?? '';
    final customerDisplay =
        (name.isEmpty ||
            name == 'عميل نقد' ||
            name == 'cash customer' ||
            name == 'اوردر صاله')
        ? '—'
        : name;

    Color? rowBg;
    if (order.status == 'CANCELLED' || order.status == 'REJECTED') {
      rowBg = Colors.red.withAlpha(20);
    } else if (order.status == 'COMPLETED') {
      rowBg = Colors.green.withAlpha(10);
    }

    const vPad = EdgeInsets.symmetric(vertical: 6, horizontal: 4);

    return DataRow(
      color: rowBg != null ? WidgetStateProperty.all(rowBg) : null,
      onSelectChanged: (_) => _showDetailsBottomSheet(order),
      cells: [
        // رقم — position-based counter (oldest = #1, newest = #N).
        // Does not use simpleOrderNumber: the server's daily serial resets at
        // midnight, so any shift spanning midnight produces duplicate '#1' values.
        DataCell(
          Padding(
            padding: vPad,
            child: SizedBox(
              width: 55,
              child: Text(
                order.displayOrderNumber,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ),
          ),
        ),

        // النوع
        DataCell(
          Padding(
            padding: vPad,
            child: SizedBox(
              width: 80,
              child: _OrderTypeBadge(_getTypeLabel(type)),
            ),
          ),
        ),

        // العميل
        DataCell(
          Padding(
            padding: vPad,
            child: SizedBox(
              width: 110,
              child: Text(
                customerDisplay,
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                maxLines: 2,
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ),
        ),

        // المنتجات — vertical padding only; column shrinks to content height
        DataCell(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: SizedBox(
              width: 210,
              child: order.items.isEmpty
                  ? const Text(
                      '—',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: order.items
                          .expand(
                            (item) => [
                              Text(
                                '${item.productName} ×${item.quantity}',
                                textAlign: TextAlign.right,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12),
                              ),
                              ...item.extras.map(
                                (extra) => Text(
                                  '+ ${extra.extraName}'
                                  '${extra.quantity > 1 ? ' ×${extra.quantity}' : ''}',
                                  textAlign: TextAlign.right,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: Colors.orange[700],
                                  ),
                                ),
                              ),
                            ],
                          )
                          .toList(),
                    ),
            ),
          ),
        ),

        // الإجمالي
        DataCell(
          Padding(
            padding: vPad,
            child: SizedBox(
              width: 90,
              child: Text(
                '${order.total.toStringAsFixed(0)} ج.م',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: order.isPaid
                      ? Colors.green.shade400
                      : Colors.red.shade400,
                ),
              ),
            ),
          ),
        ),

        // الحالة
        DataCell(
          Padding(
            padding: vPad,
            child: SizedBox(width: 90, child: _StatusBadge(order.status)),
          ),
        ),

        // الوقت
        DataCell(
          Padding(
            padding: vPad,
            child: SizedBox(
              width: 65,
              child: Text(
                '$hh:$mm',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ),
        ),

        // إجراء
        DataCell(
          Padding(
            padding: vPad,
            child: SizedBox(
              width: 90,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_canEdit(order))
                    _ActionIcon(
                      icon: Icons.edit_outlined,
                      color: Colors.blue.shade300,
                      tooltip: 'تعديل',
                      onPressed: () => _editOrder(order),
                    )
                  else
                    Tooltip(
                      message: _getLockTooltip(order),
                      child: Icon(
                        Icons.lock_outline,
                        size: 16,
                        color: Colors.grey.shade600,
                      ),
                    ),
                  const SizedBox(width: 4),
                  _ActionIcon(
                    icon: Icons.print_outlined,
                    color: Colors.white70,
                    tooltip: 'طباعة',
                    onPressed: () => _showPrintMenu(order),
                  ),
                  if (_canCancel(order)) ...[
                    const SizedBox(width: 4),
                    _ActionIcon(
                      icon: Icons.cancel_outlined,
                      color: Colors.red.shade400,
                      tooltip: _cancelTooltip(order),
                      onPressed: () => _cancelOrder(order),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryBar(List<Order> orders) {
    final total = orders.fold(0.0, (s, o) => s + o.total);
    final paid = orders.where((o) => o.isPaid).length;
    final unpaid = orders.where((o) => !o.isPaid).length;
    final cancelled = orders
        .where((o) => o.status == 'CANCELLED' || o.status == 'REJECTED')
        .length;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.blueGrey.shade900,
        border: Border(top: BorderSide(color: Colors.grey.shade700)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Wrap(
            spacing: 12,
            children: [
              _SummaryChip(
                label: 'الكل',
                value: '${orders.length}',
                color: Colors.white,
              ),
              _SummaryChip(label: 'مدفوع', value: '$paid', color: Colors.green),
              _SummaryChip(
                label: 'غير مدفوع',
                value: '$unpaid',
                color: Colors.orange,
              ),
              _SummaryChip(
                label: 'ملغي/مرفوض',
                value: '$cancelled',
                color: Colors.grey,
              ),
            ],
          ),
          Text(
            'الإجمالي: ${total.toInt()} ج.م',
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 14,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  // ─── Single-row filter bar ────────────────────────────────────────────────

  Widget _buildFilterRow() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.grey.shade700)),
      ),
      child: Row(
        children: [
          // Search field — takes the bulk of the space
          Expanded(
            flex: 4,
            child: SizedBox(
              height: 36,
              child: TextField(
                controller: _searchController,
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 12),
                decoration: InputDecoration(
                  hintText: 'بحث برقم، العميل، الهاتف',
                  hintStyle: TextStyle(
                    color: Colors.grey.shade500,
                    fontSize: 12,
                  ),
                  prefixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 16),
                          padding: EdgeInsets.zero,
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : const Icon(Icons.search, size: 18),
                  filled: true,
                  fillColor: Colors.blueGrey.shade900,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 0,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: Colors.grey.shade700),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(color: Colors.grey.shade700),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: Colors.blue),
                  ),
                ),
                onChanged: (v) => setState(() => _searchQuery = v.trim()),
              ),
            ),
          ),
          const SizedBox(width: 6),

          // Source: الكل / كاشير / ويب
          _FilterDropdown(
            value: _filterSource,
            items: const [
              _DropdownItem(value: 'ALL', label: 'الكل'),
              _DropdownItem(value: 'POS', label: 'كاشير'),
              _DropdownItem(value: 'WEB', label: 'ويب'),
            ],
            onChanged: (v) => setState(() => _filterSource = v),
          ),
          const SizedBox(width: 6),

          // Type: النوع / استلام / توصيل / صالة
          _FilterDropdown(
            value: _filterType,
            items: const [
              _DropdownItem(value: 'ALL', label: 'النوع'),
              _DropdownItem(value: 'PICKUP', label: 'استلام'),
              _DropdownItem(value: 'DELIVERY', label: 'توصيل'),
              _DropdownItem(value: 'DINE_IN', label: 'صالة'),
            ],
            onChanged: (v) => setState(() => _filterType = v),
          ),
          const SizedBox(width: 6),

          // Status
          _FilterDropdown(
            value: _filterStatus,
            items: const [
              _DropdownItem(value: 'ALL', label: 'الحالة'),
              _DropdownItem(value: 'PENDING', label: 'انتظار'),
              _DropdownItem(value: 'ACCEPTED', label: 'مقبول'),
              _DropdownItem(value: 'PREPARING', label: 'تحضير'),
              _DropdownItem(value: 'READY', label: 'جاهز'),
              _DropdownItem(value: 'DELIVERY_WITH_DRIVER', label: 'مع السواق'),
              _DropdownItem(value: 'COMPLETED', label: 'مكتمل'),
              _DropdownItem(value: 'CANCELLED', label: 'ملغي'),
              _DropdownItem(value: 'REJECTED', label: 'مرفوض'),
            ],
            onChanged: (v) => setState(() => _filterStatus = v),
          ),
          const SizedBox(width: 6),

          // Payment: الدفع / مدفوع / غير مدفوع
          _FilterDropdown(
            value: _filterPayment,
            items: const [
              _DropdownItem(value: 'ALL', label: 'الدفع'),
              _DropdownItem(value: 'PAID', label: 'مدفوع'),
              _DropdownItem(value: 'UNPAID', label: 'غير مدفوع'),
            ],
            onChanged: (v) => setState(() => _filterPayment = v),
          ),
        ],
      ),
    );
  }

  // ─── Lock + details helpers ───────────────────────────────────────────────

  String _getLockTooltip(Order order) {
    if (order.status == 'REJECTED') return 'مرفوض — لا يمكن التعديل';
    if (order.status == 'COMPLETED') return 'مكتمل — لا يمكن التعديل';
    if (order.status == 'CANCELLED') return 'ملغي — لا يمكن التعديل';
    if (order.type == 'DELIVERY' &&
        (order.status == 'DELIVERY_WITH_DRIVER' ||
            order.status == 'DELIVERY_AWAITING_CASH')) {
      return 'مع السواق — لا يمكن تعديل المنتجات';
    }
    return 'لا يمكن التعديل';
  }

  Widget? _buildLockBanner(Order order) {
    final Map<String, (Color, String)> banners = {
      'REJECTED': (Colors.red, 'هذا الطلب مرفوض ولا يمكن التعديل عليه'),
      'COMPLETED': (Colors.green, 'هذا الطلب مكتمل ولا يمكن التعديل عليه'),
      'CANCELLED': (Colors.grey, 'هذا الطلب ملغي ولا يمكن التعديل عليه'),
    };
    final entry = banners[order.status];
    if (entry != null) {
      final (color, msg) = entry;
      return _lockBannerWidget(color, msg, Icons.lock_outline);
    }
    if (order.type == 'DELIVERY' &&
        (order.status == 'DELIVERY_WITH_DRIVER' ||
            order.status == 'DELIVERY_AWAITING_CASH')) {
      return _lockBannerWidget(
        Colors.orange,
        'الطلب خرج للتوصيل — لا يمكن تعديل المنتجات أو العنوان',
        Icons.local_shipping,
      );
    }
    return null;
  }

  Widget _lockBannerWidget(Color color, String msg, IconData icon) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withAlpha(18),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withAlpha(80)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              msg,
              style: TextStyle(
                fontSize: 13,
                color: color,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderDetails(Order order) {
    final lockBanner = _buildLockBanner(order);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Drag handle
        Center(
          child: Container(
            width: 40,
            height: 4,
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: Colors.grey.shade400,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        ?lockBanner,
        Row(
          children: [
            Icon(Icons.person, size: 16, color: Colors.grey[600]),
            const SizedBox(width: 4),
            Text(
              order.customerName ?? 'بدون اسم',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(width: 16),
            Icon(Icons.phone, size: 16, color: Colors.grey[600]),
            const SizedBox(width: 4),
            Text(order.customerPhone, style: const TextStyle(fontSize: 13)),
            const Spacer(),
            Icon(Icons.access_time, size: 16, color: Colors.grey[600]),
            const SizedBox(width: 4),
            Text(
              _formatDate(order.createdAt),
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        if (order.type == 'DELIVERY' && order.deliveryAddress != null) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(Icons.location_on, size: 16, color: Colors.grey[600]),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  order.deliveryAddress!,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ],
          ),
        ],
        if (order.notes != null && order.notes!.isNotEmpty) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(Icons.notes, size: 16, color: Colors.grey[600]),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  'ملاحظات: ${order.notes}',
                  style: const TextStyle(fontSize: 13, color: Colors.orange),
                ),
              ),
            ],
          ),
        ],
        if (order.status == 'REJECTED' && order.rejectionReason != null) ...[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.red.withAlpha(15),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.red.withAlpha(60)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.cancel_outlined,
                      size: 16,
                      color: Colors.red,
                    ),
                    const SizedBox(width: 4),
                    const Text(
                      'سبب الرفض:',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.red,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        order.rejectionReason!,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
                if (order.cashierName != null) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(
                        Icons.person_outline,
                        size: 16,
                        color: Colors.grey,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'رُفض بواسطة: ${order.cashierName}',
                        style: TextStyle(fontSize: 12, color: Colors.grey[700]),
                      ),
                      if (order.rejectedAt != null) ...[
                        const SizedBox(width: 8),
                        Text(
                          _formatDate(order.rejectedAt!),
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.grey,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
        if (order.status != 'REJECTED' &&
            order.source == 'WEB' &&
            order.cashierName != null) ...[
          const SizedBox(height: 4),
          Row(
            children: [
              const Icon(
                Icons.check_circle_outline,
                size: 16,
                color: Colors.green,
              ),
              const SizedBox(width: 4),
              Text(
                'قبله: ${order.cashierName}',
                style: TextStyle(fontSize: 12, color: Colors.grey[700]),
              ),
              if (order.acceptedAt != null) ...[
                const SizedBox(width: 8),
                Text(
                  _formatDate(order.acceptedAt!),
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ],
          ),
        ],
        const Divider(height: 16),
        ...order.items.expand(
          (item) => [
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Row(
                children: [
                  Text(
                    '${item.quantity}x ',
                    style: const TextStyle(fontSize: 13),
                  ),
                  Expanded(
                    child: Text(
                      '${item.productName}${item.sizeName != null ? ' (${item.sizeName})' : ''}',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  Text(
                    '${item.totalPrice.toStringAsFixed(0)} ج.م',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            ...item.extras.map(
              (extra) => Padding(
                padding: const EdgeInsets.only(bottom: 2, right: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '+ ${extra.extraName}'
                        '${extra.quantity > 1 ? ' ×${extra.quantity}' : ''}',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.orange[700],
                        ),
                      ),
                    ),
                    Text(
                      '+${extra.unitPrice.toStringAsFixed(0)} ج.م',
                      style: TextStyle(fontSize: 11, color: Colors.orange[700]),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'المجموع: ${order.total.toStringAsFixed(0)} ج.م',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            Row(
              children: [
                _pillBadge(
                  order.isPaid ? 'مدفوع' : 'غير مدفوع',
                  order.isPaid ? Colors.green : Colors.orange,
                ),
                const SizedBox(width: 8),
                _pillBadge(
                  order.source == 'POS' ? 'كاشير' : 'ويب',
                  order.source == 'POS' ? Colors.green : Colors.purple,
                  icon: order.source == 'POS'
                      ? Icons.point_of_sale
                      : Icons.language,
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _pillBadge(String text, Color color, {IconData? icon}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withAlpha(26),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 3),
          ],
          Text(
            text,
            style: TextStyle(
              fontSize: 12,
              color: color,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  // ─── Helpers ──────────────────────────────────────────────────────────────

  DateTime _toCairoTime(DateTime date) => date.add(const Duration(hours: 2));

  String _formatDate(DateTime date) {
    final c = _toCairoTime(date);
    return '${c.day.toString().padLeft(2, '0')}/${c.month.toString().padLeft(2, '0')} '
        '${c.hour.toString().padLeft(2, '0')}:${c.minute.toString().padLeft(2, '0')}';
  }

  String _getTypeLabel(String type) {
    switch (type) {
      case 'DELIVERY':
        return 'توصيل';
      case 'PICKUP':
      case 'PICKUP_UNPAID':
        return 'استلام';
      case 'DINE_IN':
        return 'صالة';
      default:
        return type;
    }
  }
}

// ─── File-private widgets ─────────────────────────────────────────────────────

class _ColHeader extends StatelessWidget {
  final String text;
  const _ColHeader(this.text);

  @override
  Widget build(BuildContext context) => Text(
    text,
    textAlign: TextAlign.right,
    style: const TextStyle(
      color: Colors.white,
      fontWeight: FontWeight.bold,
      fontSize: 13,
    ),
  );
}

class _OrderTypeBadge extends StatelessWidget {
  final String label;
  const _OrderTypeBadge(this.label);

  Color get _color => switch (label) {
    'توصيل' => Colors.blue,
    'صالة' => Colors.purple,
    'استلام' => Colors.orange,
    _ => Colors.grey,
  };

  @override
  Widget build(BuildContext context) {
    final c = _color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: c.withAlpha(38),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: c),
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.bold),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final String status;
  const _StatusBadge(this.status);

  Color get _color => switch (status) {
    'COMPLETED' => Colors.green,
    'CANCELLED' => Colors.red,
    'REJECTED' => Colors.red,
    'DELIVERY_WITH_DRIVER' => Colors.indigo,
    'DELIVERY_AWAITING_CASH' => Colors.cyan,
    'PREPARING' => Colors.purple,
    'ACCEPTED' => Colors.blue,
    'READY' => Colors.teal,
    'PENDING' => Colors.orange,
    _ => Colors.grey,
  };

  String get _label => switch (status) {
    'COMPLETED' => 'مكتمل',
    'CANCELLED' => 'ملغي',
    'REJECTED' => 'مرفوض',
    'DELIVERY_WITH_DRIVER' => 'مع السواق',
    'DELIVERY_AWAITING_CASH' => 'انتظار تحصيل',
    'PREPARING' => 'قيد التحضير',
    'ACCEPTED' => 'مقبول',
    'READY' => 'جاهز',
    'PENDING' => 'انتظار',
    _ => status,
  };

  @override
  Widget build(BuildContext context) {
    final c = _color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
      decoration: BoxDecoration(
        color: c.withAlpha(38),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: c),
      ),
      child: Text(
        _label,
        textAlign: TextAlign.center,
        style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.bold),
      ),
    );
  }
}

class _SummaryChip extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  const _SummaryChip({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
        ),
        const SizedBox(width: 4),
        Text(
          value,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.bold,
            fontSize: 13,
          ),
        ),
      ],
    );
  }
}

class _ActionIcon extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String tooltip;
  final VoidCallback onPressed;

  const _ActionIcon({
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Icon(icon, size: 18, color: color),
        ),
      ),
    );
  }
}

// ─── Filter dropdown helpers ──────────────────────────────────────────────────

class _DropdownItem {
  final String value;
  final String label;
  const _DropdownItem({required this.value, required this.label});
}

class _FilterDropdown extends StatelessWidget {
  final String value;
  final List<_DropdownItem> items;
  final ValueChanged<String> onChanged;

  const _FilterDropdown({
    required this.value,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final isActive = value != 'ALL';
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: isActive
            ? Colors.blue.shade900.withAlpha(100)
            : Colors.blueGrey.shade900,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isActive ? Colors.blue.shade400 : Colors.grey.shade700,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          isDense: true,
          icon: Icon(
            Icons.keyboard_arrow_down,
            size: 16,
            color: isActive ? Colors.blue.shade300 : Colors.white70,
          ),
          style: const TextStyle(color: Colors.white, fontSize: 12),
          dropdownColor: Colors.blueGrey.shade800,
          alignment: AlignmentDirectional.centerEnd,
          items: items
              .map(
                (item) => DropdownMenuItem<String>(
                  value: item.value,
                  child: Text(
                    item.label,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 12,
                      color: item.value == value
                          ? Colors.blue.shade300
                          : Colors.white,
                    ),
                  ),
                ),
              )
              .toList(),
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    );
  }
}

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/order_model.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:restaurant_system/services/local_auth_service.dart';
import 'package:restaurant_system/services/local_database.dart';
import 'package:restaurant_system/services/print_service.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'package:restaurant_system/services/sync_service.dart';
import 'package:restaurant_system/widgets/pos/edit_order_dialog.dart';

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
  final Set<String> _expandedOrders = {};
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _showOnlyLast24Hours = true;
  StreamSubscription<void>? _syncSub;

  @override
  void initState() {
    super.initState();
    _loadOrders();
    // Reload when initial sync or web orders arrive so the screen doesn't stay
    // empty after login (InitialSyncService runs unawaited in the background).
    _syncSub = SyncService.ordersChangedStream.listen((_) {
      if (mounted) _loadOrders();
    });
  }

  @override
  void dispose() {
    _syncSub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadOrders() async {
    final authUser = context.read<AuthProvider>().currentUser;
    final restaurantId = authUser?.branchId
        ?? authUser?.restaurantId
        ?? LocalAuthService.currentUser?.restaurantId
        ?? '';

    setState(() => _isLoading = true);

    // Load from local DB first
    if (restaurantId.isNotEmpty) {
      try {
        final localOrders = await OfflineDatabaseService.getAllOrders(restaurantId);
        if (localOrders.isNotEmpty && mounted) {
          final parsed = <Order>[];
          for (final o in localOrders) {
            try {
              parsed.add(Order.fromJson(o));
            } catch (e) {
              debugPrint('⚠️ AllOrders: local parse error for ${o['id']}: $e');
            }
          }
          if (parsed.isNotEmpty) {
            parsed.sort((a, b) => b.createdAt.compareTo(a.createdAt));
            _orders = parsed;
            setState(() => _isLoading = false);
            debugPrint('📋 AllOrders: loaded ${parsed.length} from local DB');
          }
        }
      } catch (e) {
        debugPrint('⚠️ AllOrders: local DB error: $e');
      }
    }

    // Local DB is the single source of truth for this screen.
    // SyncService._pullServerChanges (every 10 s) and BackgroundSyncService
    // keep local DB current for web orders and cross-device updates — no
    // separate server fetch needed here.
    if (_isLoading && mounted) setState(() => _isLoading = false);
  }

  List<Order> get _filteredOrders {
    var filtered = _orders;
    if (_filterSource != 'ALL') {
      filtered = filtered.where((o) => o.source == _filterSource).toList();
    }
    if (_filterType != 'ALL') {
      filtered = filtered.where((o) => o.type == _filterType).toList();
    }
    if (_filterStatus != 'ALL') {
      filtered = filtered.where((o) => o.status == _filterStatus).toList();
    }
    if (_filterPayment != 'ALL') {
      final isPaidFilter = _filterPayment == 'PAID';
      filtered = filtered.where((o) => o.isPaid == isPaidFilter).toList();
    }
    if (_showOnlyLast24Hours) {
      final cutoff = DateTime.now().subtract(const Duration(hours: 24));
      filtered = filtered.where((o) => o.createdAt.isAfter(cutoff)).toList();
    }
    if (_searchQuery.isNotEmpty) {
      final query = _searchQuery.toLowerCase();
      filtered = filtered.where((o) {
        final serialMatch = RegExp(r'#(\d+)').firstMatch(o.orderNumber);
        final serialNum = serialMatch?.group(1) ?? '';
        final datePart = o.orderNumber.contains('-') ? o.orderNumber.split('-').last : '';
        return o.orderNumber.toLowerCase().contains(query) ||
          serialNum.contains(query) ||
          datePart.contains(query) ||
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
        (order.status == 'DELIVERY_WITH_DRIVER' || order.status == 'DELIVERY_AWAITING_CASH')) {
      return false;
    }
    return true;
  }

  bool _canCancel(Order order) {
    const nonCancellable = {
      'COMPLETED',
      'DELIVERY_WITH_DRIVER',
      'DELIVERY_AWAITING_CASH',
      'CANCELLED',
      'REJECTED',
    };
    return !nonCancellable.contains(order.status);
  }

  Future<void> _cancelOrder(Order order) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إلغاء الطلب'),
          content: Text(
            'هل أنت متأكد من إلغاء الطلب رقم #${order.orderNumber.split('-').last}؟\n'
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
              child: const Text('إلغاء الطلب',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    // Capture services before any async gap.
    final api = context.read<RestaurantApiService>();

    try {
      // 1. Update locally + enqueue for background sync.
      final serverId =
          await LocalDatabase.getServerIdForLocalId('orders', order.id);
      await LocalDatabase.updateOrderStatusAndEnqueue(
        order.id,
        'CANCELLED',
        serverId: serverId,
      );

      // 2. Attempt immediate server push (fire and forget — queue handles retry).
      api.updateOrderStatus(serverId ?? order.id, 'CANCELLED')
          .catchError((_) => null);

      // 3. Refresh list.
      if (mounted) _loadOrders();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('فشل إلغاء الطلب. حاول مرة أخرى.'),
          backgroundColor: Colors.red,
        ));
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
      position: RelativeRect.fromLTRB(100, 100, 100, 100),
      items: [
        const PopupMenuItem(value: 'kitchen', child: Row(
          children: [Icon(Icons.restaurant, size: 18), SizedBox(width: 8), Text('طبخ')],
        )),
        const PopupMenuItem(value: 'invoice', child: Row(
          children: [Icon(Icons.receipt_long, size: 18), SizedBox(width: 8), Text('فاتورة')],
        )),
        if (order.type == 'DELIVERY')
          const PopupMenuItem(value: 'delivery', child: Row(
            children: [Icon(Icons.delivery_dining, size: 18), SizedBox(width: 8), Text('توصيل')],
          )),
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

      switch (type) {
        case 'kitchen':
          await printService.printKitchenReceiptFromOrder(order);
          break;
        case 'invoice':
          await printService.printCustomerInvoice(order);
          break;
        case 'delivery':
          if (order.type == 'DELIVERY') {
            await printService.printDeliveryReceiptFromOrder(order, copies: 2);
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


  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('جميع الطلبات'),
        centerTitle: true,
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
          Container(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
            ),
            child: Column(
              children: [
                TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: 'بحث برقم الطلب، العميل، أو الهاتف',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          )
                        : null,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    isDense: true,
                  ),
                  onChanged: (value) => setState(() => _searchQuery = value.trim()),
                ),
                const SizedBox(height: 8),
                // Source filter
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _buildChoiceChip('_filterSource', 'ALL', 'الكل'),
                    const SizedBox(width: 6),
                    _buildChoiceChip('_filterSource', 'POS', '🖥️ كاشير'),
                    const SizedBox(width: 6),
                    _buildChoiceChip('_filterSource', 'WEB', '🌐 ويب'),
                  ],
                ),
                const SizedBox(height: 6),
                // Type filter
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _buildChoiceChip('_filterType', 'ALL', 'كل الأنواع'),
                    const SizedBox(width: 6),
                    _buildChoiceChip('_filterType', 'DINE_IN', '🍽️ صالة'),
                    const SizedBox(width: 6),
                    _buildChoiceChip('_filterType', 'PICKUP', '🛍️ استلام'),
                    const SizedBox(width: 6),
                    _buildChoiceChip('_filterType', 'DELIVERY', '🛵 توصيل'),
                  ],
                ),
                const SizedBox(height: 6),
                // Status filter
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      _buildChoiceChip('_filterStatus', 'ALL', 'كل الحالات'),
                      const SizedBox(width: 6),
                      _buildChoiceChip('_filterStatus', 'ACCEPTED', 'مقبول'),
                      const SizedBox(width: 6),
                      _buildChoiceChip('_filterStatus', 'PREPARING', 'تحضير'),
                      const SizedBox(width: 6),
                      _buildChoiceChip('_filterStatus', 'READY', 'جاهز'),
                      const SizedBox(width: 6),
                      _buildChoiceChip('_filterStatus', 'DELIVERY_WITH_DRIVER', 'مع السواق'),
                      const SizedBox(width: 6),
                      _buildChoiceChip('_filterStatus', 'COMPLETED', 'مكتمل'),
                      const SizedBox(width: 6),
                      _buildChoiceChip('_filterStatus', 'CANCELLED', 'ملغي'),
                      const SizedBox(width: 6),
                      _buildChoiceChip('_filterStatus', 'REJECTED', 'مرفوض'),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                // Payment filter
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _buildChoiceChip('_filterPayment', 'ALL', 'كل المدفوعات'),
                    const SizedBox(width: 6),
                    _buildChoiceChip('_filterPayment', 'UNPAID', '⏳ غير مدفوع'),
                    const SizedBox(width: 6),
                    _buildChoiceChip('_filterPayment', 'PAID', '✅ مدفوع'),
                  ],
                ),
                const SizedBox(height: 6),
                // Time filter
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    ChoiceChip(
                      label: Text(
                        _showOnlyLast24Hours ? '🕐 آخر 24 ساعة' : '📅 جميع الطلبات',
                        style: const TextStyle(fontSize: 12),
                      ),
                      selected: _showOnlyLast24Hours,
                      selectedColor: Colors.blue.withAlpha(40),
                      onSelected: (_) => setState(() => _showOnlyLast24Hours = !_showOnlyLast24Hours),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
            ),
          ),
          _buildTableHeader(),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _filteredOrders.isEmpty
                    ? const Center(child: Text('لا توجد طلبات'))
                    : RefreshIndicator(
                        onRefresh: _loadOrders,
                        child: ListView(
                          children: _filteredOrders.map((order) => _buildOrderRow(order)).toList(),
                        ),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildChoiceChip(String field, String value, String label) {
    bool selected;
    switch (field) {
      case '_filterSource': selected = _filterSource == value; break;
      case '_filterType': selected = _filterType == value; break;
      case '_filterStatus': selected = _filterStatus == value; break;
      case '_filterPayment': selected = _filterPayment == value; break;
      default: selected = false;
    }
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: selected,
      selectedColor: _chipColor(field, value),
      onSelected: (_) {
        setState(() {
          switch (field) {
            case '_filterSource': _filterSource = value; break;
            case '_filterType': _filterType = value; break;
            case '_filterStatus': _filterStatus = value; break;
            case '_filterPayment': _filterPayment = value; break;
          }
        });
      },
    );
  }

  Color? _chipColor(String field, String value) {
    if (field == '_filterStatus') {
      return _getStatusColor(value).withAlpha(40);
    }
    if (field == '_filterPayment') {
      return value == 'PAID' ? Colors.green.withAlpha(40) : Colors.orange.withAlpha(40);
    }
    return null;
  }

  Widget _buildTableHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: Colors.grey.withAlpha(20)),
      child: Row(
        children: [
          const SizedBox(
            width: 50,
            child: Text('#', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          const Expanded(
            flex: 2,
            child: Text('العميل', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          const SizedBox(
            width: 75,
            child: Text('التاريخ', style: TextStyle(fontWeight: FontWeight.bold), textAlign: TextAlign.center),
          ),
          const Expanded(
            flex: 2,
            child: Text('المنتجات', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          const SizedBox(
            width: 70,
            child: Text('النوع', style: TextStyle(fontWeight: FontWeight.bold), textAlign: TextAlign.center),
          ),
          const SizedBox(
            width: 90,
            child: Text('الإجمالي', style: TextStyle(fontWeight: FontWeight.bold), textAlign: TextAlign.center),
          ),
          const SizedBox(
            width: 90,
            child: Text('الحالة', style: TextStyle(fontWeight: FontWeight.bold), textAlign: TextAlign.center),
          ),
          const SizedBox(
            width: 140,
            child: Text('الإجراءات', style: TextStyle(fontWeight: FontWeight.bold), textAlign: TextAlign.center),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderRow(Order order) {
    final isExpanded = _expandedOrders.contains(order.id);
    final canEdit = _canEdit(order);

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
              border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 50,
                  child: Text(
                    order.simpleOrderNumber.isNotEmpty ? order.simpleOrderNumber : '#${order.orderNumber.replaceAll(RegExp(r'[^0-9]'), '')}',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        order.customerName ?? 'غير معروف',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                      ),
                      if (order.customerPhone.isNotEmpty)
                        Text(
                          order.customerPhone,
                          style: TextStyle(color: Colors.grey.shade600, fontSize: 11),
                        ),
                    ],
                  ),
                ),
                SizedBox(
                  width: 75,
                  child: Text(
                    _formatDateShort(order.createdAt),
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    order.items.take(2).map((i) => '${i.quantity}x ${i.productName}').join(', '),
                    style: const TextStyle(fontSize: 11),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 2,
                  ),
                ),
                SizedBox(
                  width: 70,
                  child: Text(
                    _getTypeLabel(order.type),
                    style: const TextStyle(fontSize: 12),
                    textAlign: TextAlign.center,
                  ),
                ),
                SizedBox(
                  width: 90,
                  child: Text(
                    '${order.total.toStringAsFixed(0)} ج.م',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.green),
                    textAlign: TextAlign.center,
                  ),
                ),
                SizedBox(
                  width: 90,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(
                        color: _getStatusColor(order.status).withAlpha(30),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        _getStatusLabel(order.status),
                        style: TextStyle(fontSize: 10, color: _getStatusColor(order.status), fontWeight: FontWeight.w500),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 140,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (canEdit)
                        IconButton(
                          icon: const Icon(Icons.edit, size: 18, color: Colors.blue),
                          onPressed: () => _editOrder(order),
                          tooltip: 'تعديل',
                        )
                      else
                        Tooltip(
                          message: _getLockTooltip(order),
                          child: const Padding(
                            padding: EdgeInsets.all(8),
                            child: Icon(Icons.lock_outline, size: 16, color: Colors.grey),
                          ),
                        ),
                      IconButton(
                        icon: const Icon(Icons.print, size: 18, color: Colors.brown),
                        onPressed: () => _showPrintMenu(order),
                        tooltip: 'طباعة',
                      ),
                      if (_canCancel(order))
                        IconButton(
                          icon: const Icon(Icons.cancel_outlined, size: 18, color: Colors.red),
                          onPressed: () => _cancelOrder(order),
                          tooltip: 'إلغاء الطلب',
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (isExpanded) _buildOrderDetails(order),
      ],
    );
  }

  String _getLockTooltip(Order order) {
    if (order.status == 'REJECTED') return 'مرفوض — لا يمكن التعديل';
    if (order.status == 'COMPLETED') return 'مكتمل — لا يمكن التعديل';
    if (order.status == 'CANCELLED') return 'ملغي — لا يمكن التعديل';
    if (order.type == 'DELIVERY' &&
        (order.status == 'DELIVERY_WITH_DRIVER' || order.status == 'DELIVERY_AWAITING_CASH')) {
      return 'مع السواق — لا يمكن تعديل المنتجات';
    }
    return 'لا يمكن التعديل';
  }

  Widget? _buildLockBanner(Order order) {
    if (order.status == 'REJECTED') {
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.red.withAlpha(18),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.red.withAlpha(80)),
        ),
        child: const Row(
          children: [
            Icon(Icons.lock_outline, size: 16, color: Colors.red),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'هذا الطلب مرفوض ولا يمكن التعديل عليه',
                style: TextStyle(fontSize: 13, color: Colors.red, fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
      );
    }
    if (order.status == 'COMPLETED') {
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.green.withAlpha(18),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.green.withAlpha(80)),
        ),
        child: const Row(
          children: [
            Icon(Icons.lock_outline, size: 16, color: Colors.green),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'هذا الطلب مكتمل ولا يمكن التعديل عليه',
                style: TextStyle(fontSize: 13, color: Colors.green, fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
      );
    }
    if (order.status == 'CANCELLED') {
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.grey.withAlpha(25),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.grey.withAlpha(80)),
        ),
        child: const Row(
          children: [
            Icon(Icons.lock_outline, size: 16, color: Colors.grey),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'هذا الطلب ملغي ولا يمكن التعديل عليه',
                style: TextStyle(fontSize: 13, color: Colors.grey, fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
      );
    }
    if (order.type == 'DELIVERY' &&
        (order.status == 'DELIVERY_WITH_DRIVER' || order.status == 'DELIVERY_AWAITING_CASH')) {
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.orange.withAlpha(18),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.orange.withAlpha(80)),
        ),
        child: const Row(
          children: [
            Icon(Icons.local_shipping, size: 16, color: Colors.orange),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'الطلب خرج للتوصيل — لا يمكن تعديل المنتجات أو العنوان',
                style: TextStyle(fontSize: 13, color: Colors.orange, fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
      );
    }
    return null;
  }

  Widget _buildOrderDetails(Order order) {
    final lockBanner = _buildLockBanner(order);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.grey.withAlpha(10),
        border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (lockBanner != null) lockBanner,
          Row(
            children: [
              Icon(Icons.person, size: 16, color: Colors.grey[600]),
              const SizedBox(width: 4),
              Text(order.customerName ?? 'بدون اسم', style: const TextStyle(fontSize: 13)),
              const SizedBox(width: 16),
              Icon(Icons.phone, size: 16, color: Colors.grey[600]),
              const SizedBox(width: 4),
              Text(order.customerPhone, style: const TextStyle(fontSize: 13)),
              const Spacer(),
              Icon(Icons.access_time, size: 16, color: Colors.grey[600]),
              const SizedBox(width: 4),
              Text(_formatDate(order.createdAt), style: const TextStyle(fontSize: 12, color: Colors.grey)),
            ],
          ),
          if (order.type == 'DELIVERY' && order.deliveryAddress != null) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(Icons.location_on, size: 16, color: Colors.grey[600]),
                const SizedBox(width: 4),
                Expanded(child: Text(order.deliveryAddress!, style: const TextStyle(fontSize: 13))),
              ],
            ),
          ],
          if (order.notes != null && order.notes!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(Icons.notes, size: 16, color: Colors.grey[600]),
                const SizedBox(width: 4),
                Expanded(child: Text('ملاحظات: ${order.notes}', style: const TextStyle(fontSize: 13, color: Colors.orange))),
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
                  Row(children: [
                    const Icon(Icons.cancel_outlined, size: 16, color: Colors.red),
                    const SizedBox(width: 4),
                    const Text('سبب الرفض:', style: TextStyle(fontSize: 12, color: Colors.red, fontWeight: FontWeight.bold)),
                    const SizedBox(width: 6),
                    Expanded(child: Text(order.rejectionReason!, style: const TextStyle(fontSize: 13))),
                  ]),
                  if (order.cashierName != null) ...[
                    const SizedBox(height: 4),
                    Row(children: [
                      const Icon(Icons.person_outline, size: 16, color: Colors.grey),
                      const SizedBox(width: 4),
                      Text('رُفض بواسطة: ${order.cashierName}', style: TextStyle(fontSize: 12, color: Colors.grey[700])),
                      if (order.rejectedAt != null) ...[
                        const SizedBox(width: 8),
                        Text(_formatDate(order.rejectedAt!), style: const TextStyle(fontSize: 11, color: Colors.grey)),
                      ],
                    ]),
                  ],
                ],
              ),
            ),
          ],
          if (order.status != 'REJECTED' && order.source == 'WEB' && order.cashierName != null) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                const Icon(Icons.check_circle_outline, size: 16, color: Colors.green),
                const SizedBox(width: 4),
                Text('قبله: ${order.cashierName}', style: TextStyle(fontSize: 12, color: Colors.grey[700])),
                if (order.acceptedAt != null) ...[
                  const SizedBox(width: 8),
                  Text(_formatDate(order.acceptedAt!), style: const TextStyle(fontSize: 11, color: Colors.grey)),
                ],
              ],
            ),
          ],
          const Divider(height: 16),
          ...order.items.map((item) => Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                Text('${item.quantity}x ', style: const TextStyle(fontSize: 13)),
                Expanded(
                  child: Text(
                    '${item.productName}${item.sizeName != null ? ' (${item.sizeName})' : ''}',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                Text(
                  '${item.totalPrice.toStringAsFixed(0)} ج.م',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          )),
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
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: order.isPaid ? Colors.green.withAlpha(26) : Colors.orange.withAlpha(26),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      order.isPaid ? 'مدفوع' : 'غير مدفوع',
                      style: TextStyle(
                        fontSize: 12,
                        color: order.isPaid ? Colors.green : Colors.orange,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: order.source == 'POS' ? Colors.green.withAlpha(26) : Colors.purple.withAlpha(26),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          order.source == 'POS' ? Icons.point_of_sale : Icons.language,
                          size: 14,
                          color: order.source == 'POS' ? Colors.green : Colors.purple,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          order.source == 'POS' ? 'كاشير' : 'ويب',
                          style: TextStyle(
                            fontSize: 12,
                            color: order.source == 'POS' ? Colors.green : Colors.purple,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  DateTime _toCairoTime(DateTime date) {
    return date.add(const Duration(hours: 2));
  }

  String _formatDateShort(DateTime date) {
    final cairo = _toCairoTime(date);
    return '${cairo.day.toString().padLeft(2, '0')}/${cairo.month.toString().padLeft(2, '0')}\n${cairo.hour.toString().padLeft(2, '0')}:${cairo.minute.toString().padLeft(2, '0')}';
  }

  String _formatDate(DateTime date) {
    final cairo = _toCairoTime(date);
    return '${cairo.day.toString().padLeft(2, '0')}/${cairo.month.toString().padLeft(2, '0')} ${cairo.hour.toString().padLeft(2, '0')}:${cairo.minute.toString().padLeft(2, '0')}';
  }

  Color _getStatusColor(String status) {
    switch (status) {
      case 'PENDING': return Colors.orange;
      case 'ACCEPTED': return Colors.blue;
      case 'PREPARING': return Colors.purple;
      case 'READY': return Colors.teal;
      case 'DINE_IN_PENDING':
      case 'DINE_IN_READY_FOR_PAYMENT': return Colors.deepOrange;
      case 'PICKUP_PENDING_UNPAID':
      case 'PICKUP_READY_FOR_PAYMENT': return Colors.amber;
      case 'DELIVERY_PENDING': return Colors.lightBlue;
      case 'DELIVERY_WITH_DRIVER': return Colors.indigo;
      case 'DELIVERY_AWAITING_CASH': return Colors.cyan;
      case 'COMPLETED': return Colors.green;
      case 'CANCELLED':
      case 'REJECTED': return Colors.red;
      default: return Colors.grey;
    }
  }

  String _getStatusLabel(String status) {
    switch (status) {
      case 'ALL': return 'الكل';
      case 'PENDING': return 'قيد الانتظار';
      case 'ACCEPTED': return 'مقبول';
      case 'PREPARING': return 'قيد التحضير';
      case 'READY': return 'جاهز';
      case 'DINE_IN_PENDING':
      case 'DINE_IN_READY_FOR_PAYMENT': return 'بالصالة';
      case 'PICKUP_PENDING_UNPAID':
      case 'PICKUP_READY_FOR_PAYMENT': return 'استلام غير مدفوع';
      case 'DELIVERY_PENDING': return 'توصيل معلق';
      case 'DELIVERY_WITH_DRIVER': return 'مع السواق';
      case 'DELIVERY_AWAITING_CASH': return 'في انتظار التحصيل';
      case 'COMPLETED': return 'مكتمل';
      case 'CANCELLED': return 'ملغي';
      case 'REJECTED': return 'مرفوض';
      default: return status;
    }
  }

  String _getTypeLabel(String type) {
    switch (type) {
      case 'DELIVERY': return 'توصيل';
      case 'PICKUP': return 'استلام';
      case 'DINE_IN': return 'صالة';
      default: return type;
    }
  }
}

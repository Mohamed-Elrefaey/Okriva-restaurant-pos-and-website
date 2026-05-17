import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/order_model.dart';
import 'package:restaurant_system/providers/pos_provider.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'package:restaurant_system/services/print_service.dart';
import 'package:restaurant_system/services/socket_service.dart';

class UnpaidOrdersScreen extends StatefulWidget {
  const UnpaidOrdersScreen({super.key});

  @override
  State<UnpaidOrdersScreen> createState() => _UnpaidOrdersScreenState();
}

class _UnpaidOrdersScreenState extends State<UnpaidOrdersScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  List<Order> _dineInOrders = [];
  List<Order> _deliveryOrders = [];
  List<Order> _pickupOrders = [];
  int _totalUnpaidCount = 0;
  bool _isLoading = true;
  bool _isMounted = false;
  Timer? _pollTimer;
  // Managed callbacks — survive socket reconnects
  Function(Map<String, dynamic>)? _orderAcceptedHandler;
  Function(Map<String, dynamic>)? _statusBroadcastHandler;

  @override
  void initState() {
    super.initState();
    _isMounted = true;
    _tabController = TabController(length: 3, vsync: this);
    _fetchOrders();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _fetchOrders(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _listenSocket());
  }

  void _listenSocket() {
    // Use managed callback lists (registered in _registerServerListeners, survive reconnect)
    _orderAcceptedHandler = (_) {
      if (_isMounted) _fetchOrders();
    };
    SocketService.onOrderAccepted(_orderAcceptedHandler!);

    _statusBroadcastHandler = (_) {
      if (_isMounted) _fetchOrders();
    };
    SocketService.onOrderStatusBroadcast(_statusBroadcastHandler!);

    // Raw socket listeners for events not yet in the managed system
    SocketService.on('order:paid', (data) {
      if (!_isMounted) return;
      if (data is! Map) return;
      final orderId = data['orderId'] as String?;
      if (orderId == null) return;
      setState(() {
        _dineInOrders.removeWhere((o) => o.id == orderId);
        _deliveryOrders.removeWhere((o) => o.id == orderId);
        _pickupOrders.removeWhere((o) => o.id == orderId);
        _totalUnpaidCount =
            _dineInOrders.length +
            _deliveryOrders.length +
            _pickupOrders.length;
      });
      _updateBadgeInParent();
    });
    SocketService.on('order:cash_collected', (data) {
      if (!_isMounted) return;
      if (data is! Map) return;
      final orderId = data['orderId'] as String?;
      if (orderId == null) return;
      setState(() {
        _deliveryOrders.removeWhere((o) => o.id == orderId);
        _totalUnpaidCount =
            _dineInOrders.length +
            _deliveryOrders.length +
            _pickupOrders.length;
      });
      _updateBadgeInParent();
      if (_isMounted) {
        _showSnackbar('تم تحصيل مبلغ الطلب #${data['orderNumber'] ?? ''}');
      }
    });
    SocketService.on('order:status_updated', (data) {
      if (!_isMounted) return;
      if (data is! Map) return;
      final orderId = data['orderId'] as String?;
      if (orderId == null) return;
      final isPaid = data['isPaid'] == true;
      final status = data['status'] as String?;
      if (isPaid || status == 'COMPLETED') {
        setState(() {
          _dineInOrders.removeWhere((o) => o.id == orderId);
          _deliveryOrders.removeWhere((o) => o.id == orderId);
          _pickupOrders.removeWhere((o) => o.id == orderId);
          _totalUnpaidCount =
              _dineInOrders.length +
              _deliveryOrders.length +
              _pickupOrders.length;
        });
        _updateBadgeInParent();
      }
    });
  }

  @override
  void dispose() {
    _isMounted = false;
    _tabController.dispose();
    _pollTimer?.cancel();
    if (_orderAcceptedHandler != null) {
      SocketService.removeCallback(_orderAcceptedHandler!);
    }
    if (_statusBroadcastHandler != null) {
      SocketService.removeCallback(_statusBroadcastHandler!);
    }
    super.dispose();
  }

  Future<void> _fetchOrders() async {
    try {
      final api = context.read<RestaurantApiService>();
      final result = await api.getUnpaidOrders();
      if (mounted) {
        setState(() {
          _dineInOrders = (result['dineIn'] as List?)?.cast<Order>() ?? [];
          _deliveryOrders = (result['delivery'] as List?)?.cast<Order>() ?? [];
          _pickupOrders = (result['pickup'] as List?)?.cast<Order>() ?? [];
          _totalUnpaidCount =
              _dineInOrders.length +
              _deliveryOrders.length +
              _pickupOrders.length;
          _isLoading = false;
        });
        _updateBadgeInParent();
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _updateBadgeInParent() {
    context.read<PosProvider>().updateUnpaidOrdersBadge(_totalUnpaidCount);
  }

  void _showSnackbar(String message, {Color? color}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: color ?? Colors.green),
    );
  }

  Future<void> _markPaid(Order order) async {
    // Print first (non-blocking — failure shows warning but does not abort payment)
    try {
      final printService = context.read<PrintService>();
      await printService.printDineInInvoice(order);
      await printService.openCashDrawer();
    } catch (e) {
      debugPrint('⚠️ Dine-in print error: $e');
      if (mounted) _showSnackbar(
        'تم الطلب ولكن فشلت الطباعة:\n${e.toString().replaceFirst("Exception: ", "")}',
        color: Colors.orange,
      );
    }
    // Mark paid regardless of print result
    try {
      final api = context.read<RestaurantApiService>();
      final result = await api.markOrderPaid(order.id, paymentMethod: 'cash');
      if (!mounted) return;
      if (result != null) {
        _fetchOrders();
        _showSnackbar('تم إتمام الطلب #${order.orderNumber}');
      } else {
        _showSnackbar('فشل تأكيد الدفع', color: Colors.red);
      }
    } catch (e) {
      if (mounted) _showSnackbar('خطأ في تأكيد الدفع: $e', color: Colors.red);
    }
  }

  Future<void> _processPickupPayment(Order order) async {
    // Print first (non-blocking — failure shows warning but does not abort payment)
    try {
      final printService = context.read<PrintService>();
      await printService.printCustomerInvoice(order);
      await printService.openCashDrawer();
    } catch (e) {
      debugPrint('⚠️ Pickup print error: $e');
      if (mounted) _showSnackbar(
        'تم الدفع ولكن فشلت الطباعة:\n${e.toString().replaceFirst("Exception: ", "")}',
        color: Colors.orange,
      );
    }
    // Mark paid regardless of print result
    try {
      final api = context.read<RestaurantApiService>();
      final result = await api.markOrderPaid(order.id, paymentMethod: 'cash');
      if (!mounted) return;
      if (result != null) {
        _fetchOrders();
        _showSnackbar('تم دفع الطلب #${order.orderNumber} وطباعة الفاتورة');
      } else {
        _showSnackbar('فشل تأكيد الدفع', color: Colors.red);
      }
    } catch (e) {
      if (mounted) _showSnackbar('خطأ في تأكيد الدفع: $e', color: Colors.red);
    }
  }

  Future<void> _markCashCollected(Order order) async {
    try {
      // Delivery: customer already has web confirmation OR receipt was printed
      // at handoff. No additional receipt needed on cash collection.

      final api = context.read<RestaurantApiService>();
      final success = await api.markCashCollected(order.id);
      if (!_isMounted) return;
      if (success) {
        setState(() {
          _deliveryOrders.removeWhere((o) => o.id == order.id);
        });
        _showSnackbar(
          'تم تحصيل المبلغ من الدليفري للطلب #${order.orderNumber}',
        );
      } else {
        _showSnackbar('فشل تحصيل المبلغ', color: Colors.red);
      }
    } catch (e) {
      if (!_isMounted) return;
      _showSnackbar('خطأ: $e', color: Colors.red);
    }
  }

  Future<void> _assignDriverAndPrint(Order order) async {
    try {
      final api = context.read<RestaurantApiService>();
      final drivers = await api.getDrivers(isActive: true);
      if (!_isMounted) return;

      final driverId = await showDialog<String>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تعيين سواق'),
            content: drivers.isEmpty
                ? const Text('لا يوجد سواقين متاحين')
                : SizedBox(
                    width: double.maxFinite,
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: drivers.length,
                      itemBuilder: (_, i) {
                        final d = drivers[i];
                        return ListTile(
                          leading: const Icon(Icons.motorcycle),
                          title: Text(d.name),
                          subtitle: Text(d.phone),
                          onTap: () => Navigator.pop(ctx, d.id),
                        );
                      },
                    ),
                  ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('إلغاء'),
              ),
            ],
          ),
        ),
      );
      if (driverId == null) return;

      await api.assignDriver(order.id, driverId);
      final printService = context.read<PrintService>();
      await printService.printDeliveryReceiptFromOrder(order, copies: 2);
      await _fetchOrders();
      if (_isMounted) {
        _showSnackbar('تم تسليم الطلب للسواق وطباعة الريست');
      }
    } catch (e) {
      if (_isMounted) {
        _showSnackbar('خطأ: $e', color: Colors.red);
      }
    }
  }

  String _getTimeAgo(DateTime date) {
    final diff = DateTime.now().difference(date);
    if (diff.inMinutes < 60) return 'منذ ${diff.inMinutes} دقيقة';
    if (diff.inHours < 24) return 'منذ ${diff.inHours} ساعة';
    return 'منذ ${diff.inDays} يوم';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('الطلبات غير المدفوعة'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            Tab(
              text: 'استلام (${_pickupOrders.length})',
              icon: const Icon(Icons.store, size: 18),
            ),
            Tab(
              text: 'دليفري (${_deliveryOrders.length})',
              icon: const Icon(Icons.delivery_dining, size: 18),
            ),
            Tab(
              text: 'صالة (${_dineInOrders.length})',
              icon: const Icon(Icons.table_restaurant, size: 18),
            ),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildPickupTab(),
                _buildDeliveryTab(),
                _buildDineInTab(),
              ],
            ),
    );
  }

  Widget _buildEmptyState(String message) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.check_circle_outline, size: 64, color: Colors.green[300]),
          const SizedBox(height: 16),
          Text(
            message,
            style: TextStyle(fontSize: 16, color: Colors.grey[500]),
          ),
        ],
      ),
    );
  }

  Widget _buildPickupTab() {
    if (_pickupOrders.isEmpty)
      return _buildEmptyState('لا توجد طلبات استلام غير مدفوعة');
    return RefreshIndicator(
      onRefresh: _fetchOrders,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: _pickupOrders.length,
        itemBuilder: (_, i) => _buildPickupCard(_pickupOrders[i]),
      ),
    );
  }

  Widget _buildDeliveryTab() {
    if (_deliveryOrders.isEmpty)
      return _buildEmptyState('لا توجد طلبات توصيل غير مدفوعة');
    return RefreshIndicator(
      onRefresh: _fetchOrders,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: _deliveryOrders.length,
        itemBuilder: (_, i) => _buildDeliveryCard(_deliveryOrders[i]),
      ),
    );
  }

  Widget _buildDineInTab() {
    if (_dineInOrders.isEmpty)
      return _buildEmptyState('لا توجد طلبات صالة غير مدفوعة');
    return RefreshIndicator(
      onRefresh: _fetchOrders,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: _dineInOrders.length,
        itemBuilder: (_, i) => _buildDineInCard(_dineInOrders[i]),
      ),
    );
  }

  // ─── Dine-In Card ─────────────────────────────────────────────

  Widget _buildDineInCard(Order order) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.table_restaurant, color: Colors.orange),
                const SizedBox(width: 8),
                Text(
                  'تربيزة ${order.tableNumber ?? '-'}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                const Spacer(),
                Text(
                  '#${order.orderNumber.split('-').last}',
                  style: TextStyle(color: Colors.grey[500]),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'عميل نقدي',
              style: TextStyle(color: Colors.grey[500], fontSize: 13),
            ),
            const SizedBox(height: 4),
            Text(
              '${order.items.length} أصناف - ${_getTimeAgo(order.createdAt)}',
              style: TextStyle(color: Colors.grey[400], fontSize: 12),
            ),
            const SizedBox(height: 8),
            ...order.items
                .take(3)
                .map(
                  (item) => Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      '${item.quantity}x ${item.productName}',
                      style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                    ),
                  ),
                ),
            if (order.items.length > 3)
              Text(
                '+${order.items.length - 3} أصناف أخرى',
                style: TextStyle(fontSize: 11, color: Colors.grey[400]),
              ),
            const Divider(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'الإجمالي:',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  '${order.total.toStringAsFixed(0)} ج.م',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                    color: Colors.green,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _markPaid(order),
                icon: const Icon(Icons.payment, size: 18),
                label: const Text('تم الدفع'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Delivery Card ────────────────────────────────────────────

  Widget _buildDeliveryCard(Order order) {
    final hasDriver = order.driverDelivery != null;
    final driverName = order.driverDelivery?['driver']?['name'] as String?;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.delivery_dining, color: Colors.blue),
                const SizedBox(width: 8),
                Text(
                  '#${order.orderNumber.split('-').last}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                const Spacer(),
                Text(
                  _getTimeAgo(order.createdAt),
                  style: TextStyle(color: Colors.grey[400], fontSize: 12),
                ),
              ],
            ),
            if (hasDriver && driverName != null) ...[
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.blue.withAlpha(26),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'السواق: $driverName',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: Colors.blue,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.grey.withAlpha(13),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.person, size: 14, color: Colors.blue),
                      const SizedBox(width: 6),
                      Text(
                        order.customerName ?? '',
                        style: const TextStyle(
                          fontWeight: FontWeight.w500,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.phone, size: 14, color: Colors.green),
                      const SizedBox(width: 6),
                      Text(
                        order.customerPhone,
                        style: TextStyle(fontSize: 12, color: Colors.grey[700]),
                      ),
                    ],
                  ),
                  if (order.areaName != null) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(Icons.map, size: 14, color: Colors.purple),
                        const SizedBox(width: 6),
                        Text(
                          order.areaName!,
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey[600],
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (order.deliveryAddress != null &&
                      order.deliveryAddress!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.location_on,
                          size: 14,
                          color: Colors.red,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            order.deliveryAddress!,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey[600],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 8),
            ...order.items
                .take(3)
                .map(
                  (item) => Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      '${item.quantity}x ${item.productName}',
                      style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                    ),
                  ),
                ),
            if (order.items.length > 3)
              Text(
                '+${order.items.length - 3} أصناف أخرى',
                style: TextStyle(fontSize: 11, color: Colors.grey[400]),
              ),
            const Divider(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'الإجمالي:',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  '${order.total.toStringAsFixed(0)} ج.م',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                    color: Colors.green,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (!hasDriver)
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => _assignDriverAndPrint(order),
                  icon: const Icon(Icons.print, size: 18),
                  label: const Text('طباعة ريسيت التوصيل وتسليم لدليفري'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              )
            else
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => _markCashCollected(order),
                  icon: const Icon(Icons.money, size: 18),
                  label: const Text('تم تحصيل المبلغ من الدليفري'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ─── Pickup Card (from WEB) ───────────────────────────────────

  Widget _buildPickupCard(Order order) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.store, color: Colors.purple),
                const SizedBox(width: 8),
                Text(
                  '#${order.orderNumber.split('-').last}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                const Spacer(),
                if (order.source == 'WEB')
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.orange.withAlpha(26),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.language, size: 12, color: Colors.orange),
                        SizedBox(width: 4),
                        Text(
                          'ويب - انتظار دفع',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Colors.orange,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (order.source == 'POS' && order.type == 'PICKUP_UNPAID')
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.amber.withAlpha(30),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.hourglass_top, size: 12, color: Colors.amber),
                        SizedBox(width: 4),
                        Text(
                          'ينتظر العميل',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Colors.amber,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.grey.withAlpha(26),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.store, size: 12, color: Colors.grey),
                        SizedBox(width: 4),
                        Text(
                          'استلام',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.grey.withAlpha(13),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.person, size: 14, color: Colors.blue),
                      const SizedBox(width: 6),
                      Text(
                        order.customerName ?? '',
                        style: const TextStyle(
                          fontWeight: FontWeight.w500,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.phone, size: 14, color: Colors.green),
                      const SizedBox(width: 6),
                      Text(
                        order.customerPhone,
                        style: TextStyle(fontSize: 12, color: Colors.grey[700]),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            ...order.items
                .take(3)
                .map(
                  (item) => Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      '${item.quantity}x ${item.productName}',
                      style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                    ),
                  ),
                ),
            if (order.items.length > 3)
              Text(
                '+${order.items.length - 3} أصناف أخرى',
                style: TextStyle(fontSize: 11, color: Colors.grey[400]),
              ),
            const Divider(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'الإجمالي:',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  '${order.total.toStringAsFixed(0)} ج.م',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                    color: Colors.green,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _processPickupPayment(order),
                icon: const Icon(Icons.payment, size: 18),
                label: const Text('تم الدفع'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.purple,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}


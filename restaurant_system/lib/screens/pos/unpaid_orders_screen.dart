import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/driver_model.dart';
import 'package:quickserve_shared/models/order_model.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:restaurant_system/providers/pos_provider.dart';
import 'package:restaurant_system/providers/branch_provider.dart';
import 'package:restaurant_system/services/local_database.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'package:restaurant_system/services/print_service.dart';
import 'package:restaurant_system/services/local_auth_service.dart';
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
  // Tracks order IDs currently being processed to prevent double-payment
  final _processingOrderIds = <String>{};
  Timer? _pollTimer;
  // Diagnostic — last successful fetch timestamp. Surfaced in the footer so
  // when a user thinks "my order isn't appearing" they can see whether the
  // screen is actually polling. Was previously invisible — fetches happened
  // silently every 5 s, so the user couldn't tell stale-display from no-data.
  DateTime? _lastFetchAt;
  // Managed callbacks — survive socket reconnects
  Function(Map<String, dynamic>)? _orderAcceptedHandler;
  Function(Map<String, dynamic>)? _statusBroadcastHandler;
  // Tracks the PosProvider version so we can detect new local orders
  int _lastLocalOrdersVersion = -1;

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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _listenSocket();
      // Subscribe to immediate local-order notifications from CartPanel
      final posProvider = context.read<PosProvider>();
      _lastLocalOrdersVersion = posProvider.localOrdersVersion;
      posProvider.addListener(_onPosProviderChanged);
    });
  }

  void _onPosProviderChanged() {
    if (!_isMounted) return;
    try {
      final version = context.read<PosProvider>().localOrdersVersion;
      if (version != _lastLocalOrdersVersion) {
        _lastLocalOrdersVersion = version;
        _fetchOrders();
      }
    } catch (_) {}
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

    // New POS order created on this branch → refresh immediately so the
    // user doesn't wait up to 5 s for the polling timer. This event is
    // emitted by backend POST /orders for every order created on the
    // branch (POS-initiated and web-initiated). Without it the unpaid
    // screen would silently lag behind cart confirmation by up to 5 s,
    // which felt like "the order didn't show up at all".
    SocketService.on('order:created', (_) {
      if (_isMounted) _fetchOrders();
    });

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
    try {
      context.read<PosProvider>().removeListener(_onPosProviderChanged);
    } catch (_) {}
    super.dispose();
  }

  Future<void> _fetchOrders() async {
    // Local SQLite is the ONLY source of truth — no server read.
    // getUnpaidOrdersWithItems() loads items + extras so printing works offline.
    // The query excludes deleted, COMPLETED, CANCELLED, and REJECTED orders, so
    // marking-paid locally removes the order from view on the very next poll.
    try {
      // BranchProvider is the primary source; fall back to the JWT restaurantId
      // (which equals branchId for cashiers) in case BranchProvider hasn't been
      // initialized yet on this particular session startup.
      final branchId = context.read<BranchProvider>().currentBranchId
          ?? context.read<AuthProvider>().currentUser?.restaurantId
          ?? LocalAuthService.currentUser?.restaurantId
          ?? '';
      if (branchId.isEmpty) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }
      final localRows =
          await OfflineDatabaseService.getUnpaidOrdersWithItems(branchId);
      if (!mounted) return;
      final parsed = <Order>[];
      for (final row in localRows) {
        try {
          parsed.add(Order.fromJson(row));
        } catch (_) {}
      }
      setState(() {
        _dineInOrders =
            parsed.where((o) => o.type.toUpperCase().contains('DINE_IN')).toList();
        _deliveryOrders =
            parsed.where((o) => o.type.toUpperCase().contains('DELIVERY')).toList();
        _pickupOrders =
            parsed.where((o) => o.type.toUpperCase().contains('PICKUP')).toList();
        _totalUnpaidCount =
            _dineInOrders.length + _deliveryOrders.length + _pickupOrders.length;
        _isLoading = false;
        _lastFetchAt = DateTime.now();
      });
      _updateBadgeInParent();
    } catch (e) {
      debugPrint('⚠️ UnpaidOrders: local load error: $e');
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
    if (_processingOrderIds.contains(order.id)) return;
    _processingOrderIds.add(order.id);
    try {
      // Capture services before any async gap
      final printService = context.read<PrintService>();
      final api = context.read<RestaurantApiService>();

      // Step 1: Update local DB FIRST — before print, before any await that
      // allows the user to navigate away. If navigation happens during print
      // the new widget's _fetchOrders will see the updated DB and skip this order.
      await OfflineDatabaseService.markOrderCompletedAndPaid(order.id, order.orderNumber);

      // Step 2: Remove from UI immediately (optimistic)
      if (!_isMounted) return;
      setState(() {
        _dineInOrders.removeWhere((o) => o.id == order.id);
        _totalUnpaidCount =
            _dineInOrders.length + _deliveryOrders.length + _pickupOrders.length;
      });
      _updateBadgeInParent();

      // Step 3: Print (slow — DB already committed above so navigation is safe)
      try {
        await printService.printDineInInvoice(order);
        await printService.openCashDrawer();
      } catch (e) {
        debugPrint('⚠️ Dine-in print error: $e');
        if (_isMounted) {
          _showSnackbar(
            'تم الطلب ولكن فشلت الطباعة:\n${e.toString().replaceFirst("Exception: ", "")}',
            color: Colors.orange,
          );
        }
      }

      // Step 4: Sync to server.
      // POS orders have a local UUID that the server doesn't know; look up the
      // server-assigned UUID from the sync queue so markOrderPaid doesn't 404.
      final serverId =
          await LocalDatabase.getServerIdForLocalId('orders', order.id);
      final apiId = serverId ?? order.id;
      final result = await api.markOrderPaid(apiId, paymentMethod: 'cash');
      if (result != null) {
        await OfflineDatabaseService.markOrderAsSynced(order.id);
      } else {
        // Server unreachable or order not yet pushed — patch the INSERT queue
        // entry so the order is created as paid when connectivity returns.
        await LocalDatabase.updateQueueAsPaid(order.id, 'cash');
      }
    } finally {
      _processingOrderIds.remove(order.id);
    }
  }

  Future<void> _processPickupPayment(Order order) async {
    if (_processingOrderIds.contains(order.id)) return;
    _processingOrderIds.add(order.id);
    try {
      // Capture services before any async gap
      final printService = context.read<PrintService>();
      final api = context.read<RestaurantApiService>();

      // Step 1: Update local DB FIRST
      await OfflineDatabaseService.markOrderCompletedAndPaid(order.id, order.orderNumber);

      // Step 2: Remove from UI immediately
      if (!_isMounted) return;
      setState(() {
        _pickupOrders.removeWhere((o) => o.id == order.id);
        _totalUnpaidCount =
            _dineInOrders.length + _deliveryOrders.length + _pickupOrders.length;
      });
      _updateBadgeInParent();

      // Step 3: Print (DB already committed)
      try {
        await printService.printCustomerInvoice(order);
        await printService.openCashDrawer();
      } catch (e) {
        debugPrint('⚠️ Pickup print error: $e');
        if (_isMounted) {
          _showSnackbar(
            'تم الدفع ولكن فشلت الطباعة:\n${e.toString().replaceFirst("Exception: ", "")}',
            color: Colors.orange,
          );
        }
      }

      // Step 4: Sync to server — use server UUID to avoid 404 on POS orders
      final serverId =
          await LocalDatabase.getServerIdForLocalId('orders', order.id);
      final apiId = serverId ?? order.id;
      final result = await api.markOrderPaid(apiId, paymentMethod: 'cash');
      if (result != null) {
        await OfflineDatabaseService.markOrderAsSynced(order.id);
      } else {
        await LocalDatabase.updateQueueAsPaid(order.id, 'cash');
      }
    } finally {
      _processingOrderIds.remove(order.id);
    }
  }

  Future<void> _markCashCollected(Order order) async {
    if (_processingOrderIds.contains(order.id)) return;
    _processingOrderIds.add(order.id);
    try {
      final api = context.read<RestaurantApiService>();
      // Step 1: Update local DB FIRST
      await OfflineDatabaseService.markOrderCompletedAndPaid(order.id, order.orderNumber);
      // Step 2: Remove from UI immediately
      if (!_isMounted) return;
      setState(() {
        _deliveryOrders.removeWhere((o) => o.id == order.id);
        _totalUnpaidCount =
            _dineInOrders.length + _deliveryOrders.length + _pickupOrders.length;
      });
      _updateBadgeInParent();
      // Step 3: Sync to server — use server UUID to avoid 404 on POS orders
      final serverId =
          await LocalDatabase.getServerIdForLocalId('orders', order.id);
      final apiId = serverId ?? order.id;
      final ok = await api.markCashCollected(apiId);
      if (!ok) {
        await LocalDatabase.updateQueueAsPaid(order.id, 'cash');
      } else {
        await OfflineDatabaseService.markOrderAsSynced(order.id);
      }
    } finally {
      _processingOrderIds.remove(order.id);
    }
  }

  Future<void> _assignDriverAndPrint(Order order) async {
    try {
      final api = context.read<RestaurantApiService>();
      final printService = context.read<PrintService>();
      final branchId = context.read<BranchProvider>().currentBranchId
          ?? context.read<AuthProvider>().currentUser?.restaurantId
          ?? LocalAuthService.currentUser?.restaurantId
          ?? '';

      if (!_isMounted) return;

      final driverId = await showDialog<String>(
        context: context,
        builder: (ctx) => _DriverSelectionDialog(
          branchId: branchId,
          api: api,
        ),
      );
      if (driverId == null) return;

      // 1. Update local DB immediately (offline-first) — sets driver_id +
      //    status='handed_to_driver'. Next _fetchOrders call will synthesise
      //    driverDelivery from the driver table so hasDriver becomes true and
      //    the button flips to "تحصيل من الدليفري".
      await OfflineDatabaseService.updateOrderDriver(order.id, driverId);

      // 2. Assign driver server-side; use updated order for print if available,
      //    otherwise fall back to local order so print always happens.
      Order orderToPrint = order;
      try {
        final updatedOrder = await api.assignDriver(order.id, driverId);
        if (updatedOrder != null) orderToPrint = updatedOrder;
      } catch (e) {
        debugPrint('⚠️ assignDriver failed — printing from local data: $e');
        // Queue the assignment for background sync when connection returns
        await LocalDatabase.enqueue(
          entity: 'orders',
          entityId: order.id,
          action: 'UPDATE',
          data: {'driverId': driverId, 'status': 'handed_to_driver'},
        );
      }

      if (!_isMounted) return;
      // Single driver copy. The legacy 2-copy mode (driver + restaurant
      // archive) was retired — restaurants keep order records in the
      // backend, no paper duplicate needed.
      await printService.printDeliveryReceiptFromOrder(orderToPrint, copies: 1);
      await _fetchOrders();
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
          : Column(
              children: [
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _buildPickupTab(),
                      _buildDeliveryTab(),
                      _buildDineInTab(),
                    ],
                  ),
                ),
                _buildFooter(),
              ],
            ),
    );
  }

  /// Diagnostic footer — shows total unpaid count, per-tab counts, and the
  /// timestamp of the most recent fetch + a manual refresh button. Lets the
  /// user verify "the screen is actually polling, just zero matching orders"
  /// vs "polling broken / endpoint never returns my order".
  Widget _buildFooter() {
    final ts = _lastFetchAt;
    final fetchedAgo = ts == null
        ? '—'
        : '${ts.hour.toString().padLeft(2, '0')}:${ts.minute.toString().padLeft(2, '0')}:${ts.second.toString().padLeft(2, '0')}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        border: Border(top: BorderSide(color: Colors.grey.shade300)),
      ),
      child: Row(
        children: [
          Icon(Icons.refresh, size: 14, color: Colors.grey.shade600),
          const SizedBox(width: 4),
          Text(
            'آخر تحديث: $fetchedAgo  •  الإجمالي: $_totalUnpaidCount  '
            '(استلام: ${_pickupOrders.length}, '
            'دليفري: ${_deliveryOrders.length}, '
            'صالة: ${_dineInOrders.length})',
            style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
          ),
          const Spacer(),
          TextButton.icon(
            onPressed: _fetchOrders,
            icon: const Icon(Icons.refresh, size: 14),
            label: const Text('تحديث', style: TextStyle(fontSize: 12)),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
              minimumSize: const Size(0, 28),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(String message) {
    final branchName = context.read<BranchProvider>().currentBranch?.name;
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
          if (branchName != null && branchName.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'الفرع الحالي: $branchName',
              style: TextStyle(fontSize: 13, color: Colors.grey[400]),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPickupTab() {
    if (_pickupOrders.isEmpty) {
      return _buildEmptyState('لا توجد طلبات استلام غير مدفوعة');
    }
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
                        Icon(
                          Icons.hourglass_top,
                          size: 12,
                          color: Colors.amber,
                        ),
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

// ─── Driver selection dialog ───────────────────────────────────────────────────
// Loads active drivers from GET /api/drivers (cashier-accessible, JWT-scoped).
// Falls back to local SQLite when offline. Also allows adding a new driver
// on-the-spot so the cashier doesn't need to leave to the Admin panel.

class _DriverSelectionDialog extends StatefulWidget {
  const _DriverSelectionDialog({required this.branchId, required this.api});
  final String branchId;
  final RestaurantApiService api;

  @override
  State<_DriverSelectionDialog> createState() => _DriverSelectionDialogState();
}

class _DriverSelectionDialogState extends State<_DriverSelectionDialog> {
  List<Driver> _drivers = [];
  bool _loading = true;
  bool _showAddForm = false;
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  bool _saving = false;
  final _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    _loadDrivers();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDrivers() async {
    setState(() => _loading = true);

    // Use GET /api/drivers — cashier-accessible, scoped to JWT branchId.
    List<Driver> drivers = await widget.api.getDrivers(isActive: true);

    // Offline fallback: getDrivers() eats errors and returns [] when server
    // is unreachable. If online fetch returns empty, try local SQLite cache.
    if (drivers.isEmpty && widget.branchId.isNotEmpty) {
      final rows = await OfflineDatabaseService.getDrivers(widget.branchId);
      drivers = rows.map((row) => Driver.fromJson({
        'id': row['id'],
        'restaurantId': row['restaurant_id'] ?? widget.branchId,
        'name': row['name'] ?? '',
        'phone': row['phone'] ?? '',
        'isActive': (row['is_active'] as int?) == 1,
        'totalDeliveries': row['total_deliveries'] ?? 0,
        'totalCollected': (row['total_collected'] as num?)?.toDouble() ?? 0.0,
        'createdAt': DateTime.now().toIso8601String(),
        'updatedAt': DateTime.now().toIso8601String(),
      })).toList();
    } else if (drivers.isNotEmpty && widget.branchId.isNotEmpty) {
      // Warm the local cache so next offline session has fresh data.
      OfflineDatabaseService.syncDrivers(
        drivers.map((d) => d.toJson()).toList(),
        widget.branchId,
      ).catchError((_) {});
    }

    if (!mounted) return;
    setState(() {
      _drivers = drivers;
      _loading = false;
    });
  }

  Future<void> _saveNewDriver() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.api.createDriver(
        _nameCtrl.text.trim(),
        _phoneCtrl.text.trim(),
      );
      _nameCtrl.clear();
      _phoneCtrl.clear();
      if (!mounted) return;
      setState(() { _showAddForm = false; _saving = false; });
      await _loadDrivers();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('فشل إضافة السواق: $e'),
        backgroundColor: Colors.red,
      ));
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Row(
          children: [
            const Text('تعيين سواق'),
            const Spacer(),
            TextButton.icon(
              icon: Icon(_showAddForm ? Icons.close : Icons.add),
              label: Text(_showAddForm ? 'إلغاء' : 'إضافة سواق'),
              onPressed: () => setState(() {
                _showAddForm = !_showAddForm;
                if (!_showAddForm) {
                  _nameCtrl.clear();
                  _phoneCtrl.clear();
                }
              }),
            ),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: _loading
              ? const SizedBox(
                  height: 80,
                  child: Center(child: CircularProgressIndicator()),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_showAddForm) _buildAddForm(),
                    if (_drivers.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: Text(
                          'لا يوجد سواقين متاحين\nأضف سواقاً جديداً من الزر أعلاه.',
                          textAlign: TextAlign.center,
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: _drivers.length,
                          itemBuilder: (_, i) {
                            final d = _drivers[i];
                            return ListTile(
                              leading: const Icon(Icons.motorcycle),
                              title: Text(d.name),
                              subtitle: Text(d.phone),
                              onTap: () => Navigator.pop(context, d.id),
                            );
                          },
                        ),
                      ),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء'),
          ),
        ],
      ),
    );
  }

  Widget _buildAddForm() {
    return Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: _nameCtrl,
            decoration: const InputDecoration(
              labelText: 'الاسم',
              prefixIcon: Icon(Icons.person_outline),
            ),
            autofocus: true,
            validator: (v) =>
                (v == null || v.trim().isEmpty) ? 'الاسم مطلوب' : null,
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _phoneCtrl,
            decoration: const InputDecoration(
              labelText: 'رقم الهاتف',
              prefixIcon: Icon(Icons.phone_outlined),
            ),
            keyboardType: TextInputType.phone,
            validator: (v) =>
                (v == null || v.trim().isEmpty) ? 'رقم الهاتف مطلوب' : null,
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.save),
              label: const Text('حفظ السواق'),
              onPressed: _saving ? null : _saveNewDriver,
            ),
          ),
          const Divider(height: 24),
        ],
      ),
    );
  }
}

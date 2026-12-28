import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/driver_model.dart';
import 'package:quickserve_shared/models/order_model.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:restaurant_system/providers/pos_provider.dart';
import 'package:restaurant_system/providers/branch_provider.dart';
import 'package:quickserve_shared/providers/drivers_provider.dart';
import 'package:restaurant_system/services/local_database.dart';
import 'package:restaurant_system/services/local_data_service.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'package:restaurant_system/services/print_service.dart';
import 'package:restaurant_system/services/local_auth_service.dart';
import 'package:restaurant_system/services/socket_service.dart';
import 'package:quickserve_shared/utils/log.dart';

enum _TabType { all, pickup, delivery, dineIn }

class UnpaidOrdersScreen extends StatefulWidget {
  const UnpaidOrdersScreen({super.key});

  @override
  State<UnpaidOrdersScreen> createState() => _UnpaidOrdersScreenState();
}

class _UnpaidOrdersScreenState extends State<UnpaidOrdersScreen>
    with SingleTickerProviderStateMixin {
  List<Order> _dineInOrders = [];
  List<Order> _deliveryOrders = [];
  List<Order> _pickupOrders = [];
  int _totalUnpaidCount = 0;
  bool _isLoading = true;
  bool _isMounted = false;
  // Tracks order IDs currently being processed to prevent double-payment
  final _processingOrderIds = <String>{};
  Timer? _pollTimer;
  DateTime? _lastFetchAt;
  // Managed callbacks — survive socket reconnects
  Function(Map<String, dynamic>)? _orderAcceptedHandler;
  Function(Map<String, dynamic>)? _statusBroadcastHandler;
  // Tracks the PosProvider version so we can detect new local orders
  int _lastLocalOrdersVersion = -1;

  late TabController _tabController;

  static final _kTabs = [
    (label: 'الكل', type: _TabType.all),
    (label: 'استلام', type: _TabType.pickup),
    (label: 'توصيل', type: _TabType.delivery),
    (label: 'صالة', type: _TabType.dineIn),
  ];

  @override
  void initState() {
    super.initState();
    _isMounted = true;
    _tabController = TabController(length: _kTabs.length, vsync: this);
    _tabController.addListener(_onTabChanged);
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

  void _onTabChanged() {
    // Only rebuild when the animation has fully settled to avoid stuttering
    if (!_isMounted || _tabController.indexIsChanging) return;
    setState(() {});
  }

  void _onPosProviderChanged() {
    if (!_isMounted) return;
    try {
      final version = context.read<PosProvider>().localOrdersVersion;
      if (version != _lastLocalOrdersVersion) {
        _lastLocalOrdersVersion = version;
        _fetchOrders();
      }
    } catch (e) {
      Log.w('UnpaidOrders', '_onPosProviderChanged failed', e);
    }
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
    _tabController.removeListener(_onTabChanged);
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
      // BranchProvider is the primary source (matches migrated restaurant_id).
      // Fall back through auth fields for the initial startup window.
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
      final localRows = await OfflineDatabaseService.getUnpaidOrdersWithItems(
        branchId,
      );
      if (!mounted) return;
      final parsed = <Order>[];
      for (final row in localRows) {
        try {
          parsed.add(Order.fromJson(row));
        } catch (e) {
          Log.w('UnpaidOrders', '_fetchOrders failed', e);
        }
      }
      setState(() {
        _dineInOrders = parsed
            .where((o) => o.type.toUpperCase().contains('DINE_IN'))
            .toList();
        _deliveryOrders = parsed
            .where((o) => o.type.toUpperCase().contains('DELIVERY'))
            .toList();
        _pickupOrders = parsed
            .where((o) => o.type.toUpperCase().contains('PICKUP'))
            .toList();
        _totalUnpaidCount =
            _dineInOrders.length +
            _deliveryOrders.length +
            _pickupOrders.length;
        _isLoading = false;
        _lastFetchAt = DateTime.now();
      });
      _updateBadgeInParent();
    } catch (e) {
      Log.e('UnpaidOrders', '⚠️ UnpaidOrders: local load error: $e');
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
    if (!context.read<PosProvider>().hasActiveShift) {
      showDialog<void>(
        context: context,
        builder: (_) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('لا يوجد شيفت نشط', textAlign: TextAlign.right),
            content: const Text(
              'يجب بدء الشيفت أولاً قبل تحصيل المدفوعات.',
              textAlign: TextAlign.right,
            ),
            actions: [
              ElevatedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('حسناً'),
              ),
            ],
          ),
        ),
      );
      return;
    }
    if (_processingOrderIds.contains(order.id)) return;
    _processingOrderIds.add(order.id);
    // Capture services before any async gap
    final printService = context.read<PrintService>();
    final api = context.read<RestaurantApiService>();
    try {
      // Step 1: Update local DB FIRST
      await OfflineDatabaseService.markOrderCompletedAndPaid(
        order.id,
        order.orderNumber,
      );

      // Step 2: Remove from UI immediately (optimistic)
      if (!_isMounted) return;
      setState(() {
        _dineInOrders.removeWhere((o) => o.id == order.id);
        _totalUnpaidCount =
            _dineInOrders.length +
            _deliveryOrders.length +
            _pickupOrders.length;
      });
      _updateBadgeInParent();

      // Receipt already printed when the order was confirmed.
      // Payment only updates state and opens the cash drawer.
      try {
        await printService.openCashDrawer();
      } catch (e) {
        Log.e('UnpaidOrders', '⚠️ Cash drawer error: $e');
        if (_isMounted) {
          _showSnackbar(
            'تم الدفع ولكن تعذر فتح درج الكاش:\n${e.toString().replaceFirst("Exception: ", "")}',
            color: Colors.orange,
          );
        }
      }
    } finally {
      _processingOrderIds.remove(order.id);
      // Step 4: Sync to server in background — never blocks UI.
      _syncPaymentBackground(order.id, api);
    }
  }

  Future<void> _processPickupPayment(Order order) async {
    if (_processingOrderIds.contains(order.id)) return;
    _processingOrderIds.add(order.id);
    // Capture services before any async gap
    final printService = context.read<PrintService>();
    final api = context.read<RestaurantApiService>();
    try {
      // Step 1: Update local DB FIRST
      await OfflineDatabaseService.markOrderCompletedAndPaid(
        order.id,
        order.orderNumber,
      );

      // Step 2: Remove from UI immediately
      if (!_isMounted) return;
      setState(() {
        _pickupOrders.removeWhere((o) => o.id == order.id);
        _totalUnpaidCount =
            _dineInOrders.length +
            _deliveryOrders.length +
            _pickupOrders.length;
      });
      _updateBadgeInParent();

      // Receipt already printed when the order was confirmed.
      try {
        await printService.openCashDrawer();
      } catch (e) {
        Log.e('UnpaidOrders', '⚠️ Cash drawer error: $e');
        if (_isMounted) {
          _showSnackbar(
            'تم الدفع ولكن تعذر فتح درج الكاش:\n${e.toString().replaceFirst("Exception: ", "")}',
            color: Colors.orange,
          );
        }
      }
    } finally {
      _processingOrderIds.remove(order.id);
      // Step 4: Sync to server in background — never blocks UI.
      _syncPaymentBackground(order.id, api);
    }
  }

  Future<void> _markCashCollected(Order order) async {
    if (_processingOrderIds.contains(order.id)) return;
    _processingOrderIds.add(order.id);
    final api = context.read<RestaurantApiService>();
    try {
      // Step 1: Update local DB FIRST
      await OfflineDatabaseService.markOrderCompletedAndPaid(
        order.id,
        order.orderNumber,
      );
      // Step 2: Remove from UI immediately
      if (!_isMounted) return;
      setState(() {
        _deliveryOrders.removeWhere((o) => o.id == order.id);
        _totalUnpaidCount =
            _dineInOrders.length +
            _deliveryOrders.length +
            _pickupOrders.length;
      });
      _updateBadgeInParent();
    } finally {
      _processingOrderIds.remove(order.id);
      // Step 3: Sync to server in background — never blocks UI.
      _syncCashCollectedBackground(order.id, api);
    }
  }

  Future<void> _assignDriverAndPrint(Order order) async {
    try {
      final api = context.read<RestaurantApiService>();
      final branchId =
          context.read<BranchProvider>().currentBranchId ??
          context.read<AuthProvider>().currentUser?.restaurantId ??
          LocalAuthService.currentUser?.restaurantId ??
          '';

      if (!_isMounted) return;

      final driverId = await showDialog<String>(
        context: context,
        builder: (ctx) => _DriverSelectionDialog(branchId: branchId),
      );
      if (driverId == null) return;

      // 1. Update local DB immediately (offline-first)
      await OfflineDatabaseService.updateOrderDriver(order.id, driverId);

      if (!_isMounted) return;
      // 2. Receipt was already printed at order confirmation.
      // Sync driver assignment without printing another copy.
      _syncDriverAssignmentBackground(order.id, driverId, api);
      await _fetchOrders();
    } catch (e) {
      if (_isMounted) {
        _showSnackbar('خطأ: $e', color: Colors.red);
      }
    }
  }

  // ─── Background sync helpers ──────────────────────────────────────────────

  void _syncPaymentBackground(String orderId, RestaurantApiService api) {
    () async {
      try {
        final serverId = await LocalDatabase.getServerIdForLocalId(
          'orders',
          orderId,
        );
        final apiId = serverId ?? orderId;
        final result = await api
            .markOrderPaid(apiId, paymentMethod: 'cash')
            .timeout(const Duration(seconds: 10));
        if (result != null) {
          await OfflineDatabaseService.markOrderAsSynced(orderId);
        } else {
          await LocalDatabase.updateQueueAsPaid(orderId, 'cash');
        }
      } catch (e) {
        Log.d('UnpaidOrders', 'Background payment sync (ok): $e');
        try {
          await LocalDatabase.updateQueueAsPaid(orderId, 'cash');
        } catch (e) {
          Log.w('UnpaidOrders', '_syncPaymentBackground failed', e);
        }
      }
    }();
  }

  void _syncCashCollectedBackground(String orderId, RestaurantApiService api) {
    () async {
      try {
        final serverId = await LocalDatabase.getServerIdForLocalId(
          'orders',
          orderId,
        );
        final apiId = serverId ?? orderId;
        final ok = await api
            .markCashCollected(apiId)
            .timeout(const Duration(seconds: 10));
        if (!ok) {
          await LocalDatabase.updateQueueAsPaid(orderId, 'cash');
        } else {
          await OfflineDatabaseService.markOrderAsSynced(orderId);
        }
      } catch (e) {
        Log.d('UnpaidOrders', 'Background cash-collected sync (ok): $e');
        try {
          await LocalDatabase.updateQueueAsPaid(orderId, 'cash');
        } catch (e) {
          Log.w('UnpaidOrders', '_syncCashCollectedBackground failed', e);
        }
      }
    }();
  }

  void _syncDriverAssignmentBackground(
    String orderId,
    String driverId,
    RestaurantApiService api,
  ) {
    () async {
      try {
        final serverId = await LocalDatabase.getServerIdForLocalId(
          'orders',
          orderId,
        );
        final apiId = serverId ?? orderId;
        await api
            .assignDriver(apiId, driverId)
            .timeout(const Duration(seconds: 10));
      } catch (e) {
        Log.d('UnpaidOrders', 'Background driver assignment sync (ok): $e');
        try {
          await LocalDatabase.enqueue(
            entity: 'orders',
            entityId: orderId,
            action: 'UPDATE',
            data: {'driverId': driverId, 'status': 'handed_to_driver'},
          );
        } catch (e) {
          Log.w('UnpaidOrders', '_syncDriverAssignmentBackground failed', e);
        }
      }
    }();
  }

  // ─── Data helpers ─────────────────────────────────────────────────────────

  List<Order> _ordersForTab(_TabType type) {
    final List<Order> list = switch (type) {
      _TabType.all => [..._pickupOrders, ..._deliveryOrders, ..._dineInOrders],
      _TabType.pickup => List.of(_pickupOrders),
      _TabType.delivery => List.of(_deliveryOrders),
      _TabType.dineIn => List.of(_dineInOrders),
    };
    return list..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  // ─── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final currentTabType = _kTabs[_tabController.index].type;
    final currentOrders = _ordersForTab(currentTabType);

    return Scaffold(
      appBar: AppBar(
        title: Text('الطلبات غير المدفوعة ($_totalUnpaidCount)'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _fetchOrders,
            tooltip: 'تحديث',
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: _kTabs.map((tab) {
            final count = _ordersForTab(tab.type).length;
            return Tab(text: count > 0 ? '${tab.label} ($count)' : tab.label);
          }).toList(),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: _kTabs.map((tab) {
                      final orders = _ordersForTab(tab.type);
                      return orders.isEmpty
                          ? _buildEmptyState(tab.label)
                          : _buildTable(orders, tab.type);
                    }).toList(),
                  ),
                ),
                _buildTotalBar(currentOrders),
              ],
            ),
    );
  }

  Widget _buildEmptyState(String tabLabel) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.check_circle_outline, size: 64, color: Colors.green[300]),
          const SizedBox(height: 16),
          Text(
            tabLabel == 'الكل'
                ? 'لا توجد طلبات غير مدفوعة'
                : 'لا توجد طلبات $tabLabel غير مدفوعة',
            style: TextStyle(fontSize: 16, color: Colors.grey[500]),
          ),
          const SizedBox(height: 6),
          () {
            final branchName = context
                .read<BranchProvider>()
                .currentBranch
                ?.name;
            return branchName != null && branchName.isNotEmpty
                ? Text(
                    'الفرع الحالي: $branchName',
                    style: TextStyle(fontSize: 13, color: Colors.grey[400]),
                  )
                : const SizedBox.shrink();
          }(),
        ],
      ),
    );
  }

  Widget _buildTable(List<Order> orders, _TabType tabType) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          scrollDirection: Axis.vertical,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: DataTable(
                headingRowColor: WidgetStateProperty.all(
                  Colors.blueGrey.shade800,
                ),
                headingRowHeight: 42,
                dataRowMinHeight: 40,
                dataRowMaxHeight: double.infinity,
                columnSpacing: 0,
                horizontalMargin: 10,
                border: TableBorder.all(color: Colors.grey.shade700, width: 1),
                columns: _buildColumns(tabType),
                rows: orders.map((o) => _buildRow(o, tabType)).toList(),
              ),
            ),
          ),
        );
      },
    );
  }

  List<DataColumn> _buildColumns(_TabType type) => switch (type) {
    // total ≈ 750px + 24 margin = 774px
    _TabType.all => const [
      DataColumn(label: SizedBox(width: 50, child: _HeaderCell('رقم'))),
      DataColumn(label: SizedBox(width: 80, child: _HeaderCell('النوع'))),
      DataColumn(label: SizedBox(width: 120, child: _HeaderCell('العميل'))),
      DataColumn(label: SizedBox(width: 220, child: _HeaderCell('المنتجات'))),
      DataColumn(label: SizedBox(width: 100, child: _HeaderCell('الإجمالي'))),
      DataColumn(label: SizedBox(width: 70, child: _HeaderCell('الوقت'))),
      DataColumn(label: SizedBox(width: 110, child: _HeaderCell('إجراء'))),
    ],
    // no النوع — redistribute to المنتجات (130+290=420)
    _TabType.pickup => const [
      DataColumn(label: SizedBox(width: 50, child: _HeaderCell('رقم'))),
      DataColumn(label: SizedBox(width: 130, child: _HeaderCell('العميل'))),
      DataColumn(label: SizedBox(width: 290, child: _HeaderCell('المنتجات'))),
      DataColumn(label: SizedBox(width: 100, child: _HeaderCell('الإجمالي'))),
      DataColumn(label: SizedBox(width: 70, child: _HeaderCell('الوقت'))),
      DataColumn(label: SizedBox(width: 110, child: _HeaderCell('إجراء'))),
    ],
    // no النوع, add السائق — action wider for long button text
    _TabType.delivery => const [
      DataColumn(label: SizedBox(width: 50, child: _HeaderCell('رقم'))),
      DataColumn(label: SizedBox(width: 120, child: _HeaderCell('العميل'))),
      DataColumn(label: SizedBox(width: 200, child: _HeaderCell('المنتجات'))),
      DataColumn(label: SizedBox(width: 90, child: _HeaderCell('السائق'))),
      DataColumn(label: SizedBox(width: 100, child: _HeaderCell('الإجمالي'))),
      DataColumn(label: SizedBox(width: 70, child: _HeaderCell('الوقت'))),
      DataColumn(label: SizedBox(width: 120, child: _HeaderCell('إجراء'))),
    ],
    // no النوع, no العميل — all extra width to المنتجات
    _TabType.dineIn => const [
      DataColumn(label: SizedBox(width: 50, child: _HeaderCell('رقم'))),
      DataColumn(label: SizedBox(width: 370, child: _HeaderCell('المنتجات'))),
      DataColumn(label: SizedBox(width: 100, child: _HeaderCell('الإجمالي'))),
      DataColumn(label: SizedBox(width: 70, child: _HeaderCell('الوقت'))),
      DataColumn(label: SizedBox(width: 110, child: _HeaderCell('إجراء'))),
    ],
  };

  DataRow _buildRow(Order order, _TabType tabType) {
    final type = order.type.toUpperCase();
    final hasDriver = order.driverDelivery != null;
    final name = order.customerName ?? '';
    final customerDisplay =
        (name.isEmpty ||
            name == 'عميل نقد' ||
            name == 'cash customer' ||
            name == 'اوردر صاله')
        ? '—'
        : name;

    final t = order.createdAt;
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');

    // Tight padding applied uniformly to every cell
    const vPad = EdgeInsets.symmetric(vertical: 6, horizontal: 4);

    // ── Fixed-width shared cells ───────────────────────────────────────────
    final numberCell = DataCell(
      Padding(
        padding: vPad,
        child: SizedBox(
          width: 50,
          child: Text(
            order.simpleOrderNumber,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
          ),
        ),
      ),
    );
    final totalCell = DataCell(
      Padding(
        padding: vPad,
        child: SizedBox(
          width: 100,
          child: Text(
            '${order.total.toStringAsFixed(0)} ج.م',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              color: Colors.red,
              fontSize: 12,
            ),
          ),
        ),
      ),
    );
    final timeCell = DataCell(
      Padding(
        padding: vPad,
        child: SizedBox(
          width: 70,
          child: Text(
            '$hh:$mm',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ),
    );

    // ── Variable-width helpers ─────────────────────────────────────────────

    // Items list — width differs per tab; column shrinks to content height.
    DataCell items(double w) => DataCell(
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: SizedBox(
          width: w,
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
    );

    DataCell customer(double w) => DataCell(
      Padding(
        padding: vPad,
        child: SizedBox(
          width: w,
          child: Text(
            customerDisplay,
            textAlign: TextAlign.right,
            overflow: TextOverflow.ellipsis,
            maxLines: 2,
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ),
    );

    DataCell action(double w) => DataCell(
      Padding(
        padding: vPad,
        child: SizedBox(
          width: w,
          child: _buildActionCell(order, type, hasDriver),
        ),
      ),
    );

    // ── Assemble per-tab ──────────────────────────────────────────────────
    return switch (tabType) {
      _TabType.all => DataRow(
        cells: [
          numberCell,
          DataCell(
            Padding(
              padding: vPad,
              child: SizedBox(
                width: 80,
                child: _TypeBadge(_getTypeLabel(type)),
              ),
            ),
          ),
          customer(120),
          items(220),
          totalCell,
          timeCell,
          action(110),
        ],
      ),
      _TabType.pickup => DataRow(
        cells: [
          numberCell,
          customer(130),
          items(290),
          totalCell,
          timeCell,
          action(110),
        ],
      ),
      _TabType.delivery => DataRow(
        cells: [
          numberCell,
          customer(120),
          items(200),
          DataCell(
            Padding(
              padding: vPad,
              child: SizedBox(
                width: 90,
                child: Text(
                  order.driverDelivery != null
                      ? ((order.driverDelivery!['driver'] as Map?)?['name']
                                as String?) ??
                            (order.driverDelivery!['driverName'] as String?) ??
                            'مُعيَّن'
                      : '—',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          ),
          totalCell,
          timeCell,
          action(120),
        ],
      ),
      _TabType.dineIn => DataRow(
        cells: [numberCell, items(370), totalCell, timeCell, action(110)],
      ),
    };
  }

  Widget _buildActionCell(Order order, String type, bool hasDriver) {
    if (type.contains('DELIVERY')) {
      if (!hasDriver) {
        return ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.blue,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            minimumSize: const Size(90, 32),
          ),
          onPressed: () => _assignDriverAndPrint(order),
          child: const Text(
            'تسليم لدليفري',
            style: TextStyle(fontSize: 11, color: Colors.white),
          ),
        );
      }
      return ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.green,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          minimumSize: const Size(90, 32),
        ),
        onPressed: () => _markCashCollected(order),
        child: const Text(
          'تحصيل من الدليفري',
          style: TextStyle(fontSize: 11, color: Colors.white),
        ),
      );
    }
    if (type.contains('DINE_IN')) {
      return ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.green,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          minimumSize: const Size(90, 32),
        ),
        onPressed: () => _markPaid(order),
        child: const Text(
          'تم الدفع',
          style: TextStyle(fontSize: 11, color: Colors.white),
        ),
      );
    }
    // PICKUP / PICKUP_UNPAID
    return ElevatedButton(
      style: ElevatedButton.styleFrom(
        backgroundColor: Colors.purple,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        minimumSize: const Size(90, 32),
      ),
      onPressed: () => _processPickupPayment(order),
      child: const Text(
        'تم الدفع',
        style: TextStyle(fontSize: 11, color: Colors.white),
      ),
    );
  }

  Widget _buildTotalBar(List<Order> orders) {
    final total = orders.fold(0.0, (s, o) => s + o.total);
    final ts = _lastFetchAt;
    final fetchedAgo = ts == null
        ? '—'
        : '${ts.hour.toString().padLeft(2, '0')}:'
              '${ts.minute.toString().padLeft(2, '0')}:'
              '${ts.second.toString().padLeft(2, '0')}';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: orders.isEmpty ? Colors.grey.shade100 : Colors.red.shade50,
        border: Border(
          top: BorderSide(
            color: orders.isEmpty ? Colors.grey.shade300 : Colors.red.shade200,
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.access_time, size: 13, color: Colors.grey.shade600),
          const SizedBox(width: 4),
          Text(
            'آخر تحديث: $fetchedAgo',
            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
          ),
          const Spacer(),
          if (orders.isNotEmpty)
            Text(
              '${orders.length} طلب  |  إجمالي الغير مدفوع: ${total.toStringAsFixed(0)} ج.م',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: Colors.red,
              ),
            ),
        ],
      ),
    );
  }

  String _getTypeLabel(String type) {
    if (type.contains('DELIVERY')) return 'توصيل';
    if (type.contains('DINE_IN')) return 'صالة';
    if (type.contains('PICKUP')) return 'استلام';
    return type;
  }
}

// ─── Table header cell ────────────────────────────────────────────────────────

class _HeaderCell extends StatelessWidget {
  final String text;
  const _HeaderCell(this.text);

  @override
  Widget build(BuildContext context) => Text(
    text,
    textAlign: TextAlign.right,
    style: const TextStyle(
      color: Colors.white,
      fontWeight: FontWeight.bold,
      fontSize: 14,
    ),
  );
}

// ─── Order-type badge ─────────────────────────────────────────────────────────

class _TypeBadge extends StatelessWidget {
  final String label;
  const _TypeBadge(this.label);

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
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: c.withAlpha(38),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: c),
      ),
      child: Text(
        label,
        style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.bold),
      ),
    );
  }
}

// ─── Driver selection dialog ───────────────────────────────────────────────────
// Loads active drivers from local SQLite cache (instant, offline-first).
// Silently warms cache from server in background — no loading spinner.
// Also allows adding a new driver on-the-spot.

class _DriverSelectionDialog extends StatefulWidget {
  const _DriverSelectionDialog({required this.branchId});
  final String branchId;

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
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadDrivers());
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDrivers() async {
    // Capture restaurant ID synchronously before any async gaps
    final restaurantId = context.read<BranchProvider>().restaurantId ?? '';

    // Try server API first (drivers added via admin panel are there).
    try {
      final provider = context.read<DriversProvider>();
      await provider.loadDrivers();
      final active = provider.drivers.where((d) => d.isActive).toList();
      if (mounted && active.isNotEmpty) {
        setState(() {
          _drivers = active;
          _loading = false;
        });
        return;
      }
    } catch (_) {
      // Server unavailable — fall through to local cache.
    }
    // Fall back to local SQLite cache (offline).
    // Use restaurant ID (not branch ID) since syncDrivers stores with restaurant_id.
    List<Driver> drivers = [];
    String rid = restaurantId;
    try {
      if (rid.isEmpty) {
        rid =
            (await OfflineDatabaseService.getPreference(
              'last_restaurant_slug',
            )) ??
            '';
        if (rid.isNotEmpty) {
          final r = await OfflineDatabaseService.getRestaurant(rid);
          rid = r?['id'] as String? ?? '';
        }
      }
      if (rid.isEmpty) {
        final db = await OfflineDatabaseService.database;
        final rows = await db.query('restaurant', limit: 1);
        rid = rows.isNotEmpty ? (rows.first['id'] as String? ?? '') : '';
      }
    } catch (_) {
      rid = '';
    }
    Log.d(
      'UnpaidOrders',
      'DriverSelectionDialog: resolved restaurantId=$rid, branchId=${widget.branchId}',
    );
    if (rid.isNotEmpty) {
      final rows = await OfflineDatabaseService.getDrivers(rid);
      drivers = rows
          .map(
            (row) => Driver.fromJson({
              'id': row['id'],
              'restaurantId': row['restaurant_id'] ?? rid,
              'name': row['name'] ?? '',
              'nameAr': row['name_ar'] ?? row['name'] ?? '',
              'phone': row['phone'] ?? '',
              'isActive': (row['is_active'] as int?) == 1,
              'totalDeliveries': row['total_deliveries'] ?? 0,
              'totalCollected':
                  (row['total_collected'] as num?)?.toDouble() ?? 0.0,
              'createdAt': DateTime.now().toIso8601String(),
              'updatedAt': DateTime.now().toIso8601String(),
            }),
          )
          .toList();
      Log.d(
        'UnpaidOrders',
        'DriverSelectionDialog: found ${drivers.length} drivers in local cache',
      );
    } else {
      Log.d(
        'UnpaidOrders',
        'DriverSelectionDialog: could not resolve restaurantId',
      );
    }
    // In-memory dedup in case DB still has duplicates
    final seen = <String>{};
    final deduped = <Driver>[];
    for (final d in drivers) {
      final key = '${d.name}|${d.phone}';
      if (seen.add(key)) deduped.add(d);
    }
    drivers = deduped;
    if (!mounted) return;
    setState(() {
      _drivers = drivers;
      _loading = false;
    });
  }

  Future<void> _saveNewDriver() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final name = _nameCtrl.text.trim();
    final phone = _phoneCtrl.text.trim();
    try {
      // Save to server via DriversProvider.
      await context.read<DriversProvider>().addDriver(name, phone);
      // Also save locally for offline fallback.
      try {
        await LocalDataService.saveDriver({
          'name': name,
          'phone': phone,
          'isActive': true,
          // Omit it: LocalDataService resolves the real restaurant row
          // itself. Passing the branch id filed the driver under a key no
          // other lookup uses, so the driver saved here never showed up again.
        });
      } catch (e) {
        Log.w('UnpaidOrders', '_saveNewDriver failed', e);
      }
      _nameCtrl.clear();
      _phoneCtrl.clear();
      if (!mounted) return;
      setState(() {
        _showAddForm = false;
        _saving = false;
      });
      await _loadDrivers();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('فشل إضافة السواق: $e'),
          backgroundColor: Colors.red,
        ),
      );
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
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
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

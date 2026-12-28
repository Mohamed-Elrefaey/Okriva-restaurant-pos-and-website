import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/providers/orders_provider.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/utils/formatters.dart';
import 'package:restaurant_system/services/socket_service.dart';
import 'package:restaurant_system/providers/branch_provider.dart';
import 'package:restaurant_system/widgets/branch_tab_wrapper.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'package:restaurant_system/services/print_service.dart';
import 'package:restaurant_system/services/local_database.dart';
import 'package:restaurant_system/services/shift_service.dart';
import 'package:restaurant_system/services/shift_receipt_builder.dart';
import 'package:quickserve_shared/widgets/branch_aware_state.dart';
import 'package:quickserve_shared/utils/log.dart';

// ─── Model ────────────────────────────────────────────────────────────────────

class _ProductSummary {
  final String name;
  final int totalQty;
  final List<String> extras;
  const _ProductSummary({
    required this.name,
    required this.totalQty,
    this.extras = const [],
  });
}

class _ShiftWithOrders {
  final String shiftId;
  final String cashierName;
  final String? shiftName;
  final DateTime startedAt;
  final DateTime? endedAt;
  final bool isActive;
  final List<Order> orders;
  final List<_ProductSummary> productsSold;
  final List<Map<String, dynamic>> shiftExpenses;

  const _ShiftWithOrders({
    required this.shiftId,
    required this.cashierName,
    this.shiftName,
    required this.startedAt,
    this.endedAt,
    required this.isActive,
    required this.orders,
    this.productsSold = const [],
    this.shiftExpenses = const [],
  });

  String get displayName => shiftName ?? shiftLabel;

  bool get hasExpenses => shiftExpenses.isNotEmpty;

  double get totalExpenses => shiftExpenses.fold(
    0.0,
    (s, e) => s + ((e['amount'] as num?)?.toDouble() ?? 0),
  );

  int get orderCount => orders.length;

  static bool _isCancelled(Order o) {
    final s = o.status.toUpperCase();
    return s == 'CANCELLED' || s == 'REJECTED';
  }

  double get totalRevenue =>
      orders.where((o) => !_isCancelled(o)).fold(0.0, (s, o) => s + o.total);

  double get paidRevenue => orders
      .where(
        (o) =>
            !_isCancelled(o) &&
            (o.isPaid || o.status.toUpperCase() == 'COMPLETED'),
      )
      .fold(0.0, (s, o) => s + o.total);

  double get unpaidRevenue => totalRevenue - paidRevenue;

  List<Order> get deliveryOrders =>
      orders.where((o) => o.type.toUpperCase() == 'DELIVERY').toList();

  bool get hasDelivery => deliveryOrders.isNotEmpty;

  double get deliveryFeeTotal =>
      deliveryOrders.fold(0.0, (s, o) => s + o.deliveryFee);

  double get netProfit => paidRevenue - totalExpenses - deliveryFeeTotal;

  String get shiftLabel {
    final start = _fmt(startedAt);
    final end = endedAt != null ? _fmt(endedAt!) : 'الآن';
    return '$start — $end';
  }

  static String _fmt(DateTime dt) {
    final d =
        '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}';
    final t =
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    return '$d  $t';
  }
}

// ─── Screen ───────────────────────────────────────────────────────────────────

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});
  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen>
    with BranchAwareState<OrdersScreen> {
  List<_ShiftWithOrders> _shifts = [];
  Set<String> _expandedIds = {};
  bool _isLoading = true;
  bool _isMounted = false;
  bool _isRefreshing = false;
  bool _refreshQueued = false;
  Timer? _refreshTimer;

  // ─── Lifecycle ──────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _isMounted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isMounted) return;
      _loadData();
      _setupSocketListeners();
    });
    _refreshTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      _loadData();
    });
  }

  // "All branches" is a distinct selection with no branch id of its own, so
  // fold it into the key — otherwise switching to All from the branch already
  // current would read as no change. Also filters out the status-dot
  // notifications BranchProvider emits that aren't selection changes.
  @override
  String branchKeyOf(BranchProvider bp) =>
      bp.isAllSelected ? '__all__' : (bp.currentBranchId ?? '');

  @override
  void onBranchChanged(String branchId) {
    _expandedIds = {};
    _loadData();
  }

  @override
  void dispose() {
    _isMounted = false;
    _refreshTimer?.cancel();
    super.dispose();
  }

  void _setupSocketListeners() {
    try {
      SocketService.on('order:status_updated', (_) => _loadData());
      SocketService.on('order:cash_collected', (_) => _loadData());
      SocketService.on('order:paid', (_) => _loadData());
    } catch (e) {
      Log.w('Orders', '_setupSocketListeners failed', e);
    }
  }

  // ─── Data Loading ────────────────────────────────────────────

  Future<void> _loadData() async {
    if (_isRefreshing) {
      _refreshQueued = true;
      return;
    }
    _isRefreshing = true;
    try {
      await _loadDataImpl();
    } finally {
      _isRefreshing = false;
      if (_refreshQueued && _isMounted) {
        _refreshQueued = false;
        Future<void>.delayed(const Duration(milliseconds: 250), _loadData);
      }
    }
  }

  Future<void> _loadDataImpl() async {
    if (!_isMounted) return;

    try {
      final bp = context.read<BranchProvider>();
      final branchId = bp.currentBranchId;
      Log.d(
        'ORDERS_LOAD',
        'branchId=$branchId allBranches=${bp.isAllSelected}',
      );

      // ── Aggregate "الكل" view: one synthetic group with every branch's orders ──
      if (bp.isAllSelected && (branchId != null && branchId.isNotEmpty)) {
        await _loadAllBranchesAggregate(branchId);
        return;
      }

      if (branchId == null || branchId.isEmpty) {
        final localDb = await OfflineDatabaseService.database;
        final orderRows = await localDb.query(
          '"order"',
          orderBy: 'created_at ASC',
        );
        Log.d(
          'ORDERS_LOAD',
          'no branchId, loaded ${orderRows.length} order(s) directly',
        );
        final orders = <Order>[];
        for (final raw in orderRows) {
          try {
            final map = Map<String, dynamic>.from(raw);
            final itemsMap = await LocalDatabase.getItemsByOrderIds([
              map['id'] as String,
            ]);
            map['items'] = itemsMap[map['id']] ?? [];
            orders.add(Order.fromJson(map));
          } catch (e) {
            Log.e('ORDERS_LOAD', 'Order.fromJson error: $e');
          }
        }
        // Same rule as the shift path: chronological, never by number.
        orders.sort((a, b) => a.createdAt.compareTo(b.createdAt));

        final fallback = _ShiftWithOrders(
          shiftId: '__fallback__',
          cashierName: '',
          shiftName: 'جميع الطلبات',
          startedAt: DateTime.now(),
          isActive: false,
          orders: orders,
        );
        if (!_isMounted) return;
        setState(() {
          _shifts = [fallback];
          _expandedIds = {fallback.shiftId};
          _isLoading = false;
        });
        return;
      }

      // ── Primary: local orders always. Supplementary: server orders. ──
      List<Order> serverOrders = [];
      try {
        serverOrders = await context.read<RestaurantApiService>().getOrders();
        Log.d(
          'ORDERS_LOAD',
          'loaded ${serverOrders.length} orders from server',
        );
      } catch (e) {
        Log.e('ORDERS_LOAD', 'server fetch failed (non-fatal): $e');
      }

      final db = await OfflineDatabaseService.database;

      final shiftRows = await db.query(
        'cashier_shifts',
        orderBy: 'started_at DESC',
      );
      Log.d('ORDERS_LOAD', 'found ${shiftRows.length} shift(s)');

      final result = <_ShiftWithOrders>[];

      for (final shiftRow in shiftRows) {
        final shiftId = shiftRow['id'] as String;
        final startMs = shiftRow['started_at'] as int;
        final endMs = shiftRow['ended_at'] as int?;
        final shiftName = shiftRow['shift_name'] as String? ?? '(بدون اسم)';
        Log.d(
          'ORDERS_LOAD',
          'shift=$shiftId name=$shiftName startMs=$startMs endMs=$endMs',
        );

        final shiftBranchId = shiftRow['branch_id'] as String? ?? branchId;

        // Always load local orders as primary source
        List<Map<String, dynamic>> orderRows =
            await LocalDatabase.getOrdersInShiftRange(
              branchId: shiftBranchId,
              startedAtMs: startMs,
              endedAtMs: endMs,
              shiftId: shiftId,
            );

        // Merge server orders that match this shift (dedup by id)
        final localIds = orderRows.map((o) => o['id'] as String).toSet();
        for (final so in serverOrders) {
          final ms = so.createdAt.millisecondsSinceEpoch;
          final matchesShift =
              so.shiftId == shiftId ||
              (ms >= startMs && (endMs == null || ms <= endMs));
          if (matchesShift && !localIds.contains(so.id)) {
            orderRows.add(
              Map<String, dynamic>.from(so.toJson())
                ..['cashier_name'] = shiftRow['cashier_name'],
            );
          }
        }
        Log.d('ORDERS_LOAD', 'orderRows=${orderRows.length}');

        final orders = <Order>[];

        if (orderRows.isNotEmpty) {
          final orderIds = orderRows.map((o) => o['id'] as String).toList();
          final itemsMap = await LocalDatabase.getItemsByOrderIds(orderIds);

          // Batch-load driver names
          final driverIds = <String>{};
          for (final o in orderRows) {
            final id = o['driver_id'] as String?;
            if (id != null && id.isNotEmpty) driverIds.add(id);
          }
          final driverNames = <String, String>{};
          if (driverIds.isNotEmpty) {
            final ph = List.filled(driverIds.length, '?').join(',');
            final dRows = await db.rawQuery(
              'SELECT id, name FROM driver WHERE id IN ($ph)',
              driverIds.toList(),
            );
            for (final r in dRows) {
              driverNames[r['id'] as String] = r['name'] as String? ?? '';
            }
          }

          for (
            var orderIndex = 0;
            orderIndex < orderRows.length;
            orderIndex++
          ) {
            final rawOrder = orderRows[orderIndex];
            final map = Map<String, dynamic>.from(rawOrder);
            final orderId = map['id'] as String;

            // Only overwrite items from local DB when they exist.
            // Server-only orders already have items inline in their JSON.
            final localItems = itemsMap[orderId];
            if (localItems != null && localItems.isNotEmpty) {
              map['items'] = localItems;
            }
            map['cashier_name'] = shiftRow['cashier_name'];

            final driverId = map['driver_id'] as String?;
            if (driverId != null && driverId.isNotEmpty) {
              map['driverDelivery'] = {
                'driver': {
                  'id': driverId,
                  'name': driverNames[driverId] ?? '',
                  'phone': '',
                },
              };
            }

            try {
              orders.add(Order.fromJson(map));
            } catch (e) {
              Log.e('ORDERS_LOAD', 'Order.fromJson error: $e');
            }
            if (orderIndex > 0 && orderIndex % 150 == 0) {
              await Future<void>.delayed(Duration.zero);
            }
          }
        }
        // Sorted by the time the order was taken, not by its number. Local
        // rows arrive in created_at order and server orders are appended after
        // them, so a web order that came in mid-shift landed outside its place
        // in the list. Numbers cannot stand in for time either: web orders
        // carry their own sequence, so a *12 can precede a #7.
        orders.sort((a, b) => a.createdAt.compareTo(b.createdAt));

        Log.d('ORDERS_LOAD', 'parsed Orders=${orders.length}');

        // Aggregate product quantities from loaded orders
        final productQtyMap = <String, int>{};
        final productExtrasMap = <String, Set<String>>{};
        for (final order in orders) {
          for (final item in order.items) {
            final name = item.productName.trim();
            if (name.isNotEmpty) {
              productQtyMap[name] = (productQtyMap[name] ?? 0) + item.quantity;
              for (final extra in item.extras) {
                productExtrasMap
                    .putIfAbsent(name, () => <String>{})
                    .add(extra.extraName);
              }
            }
          }
        }
        final productsSold =
            productQtyMap.entries
                .map(
                  (e) => _ProductSummary(
                    name: e.key,
                    totalQty: e.value,
                    extras: (productExtrasMap[e.key] ?? <String>{}).toList(),
                  ),
                )
                .toList()
              ..sort((a, b) => b.totalQty.compareTo(a.totalQty));

        // Load expenses for this shift — by shift_id with time-range fallback.
        final endForExpenses = endMs ?? DateTime.now().millisecondsSinceEpoch;
        final expenseRows = await LocalDatabase.getExpensesInShiftRange(
          branchId: shiftBranchId,
          startedAtMs: startMs,
          endedAtMs: endForExpenses,
          shiftId: shiftRow['id'] as String?,
        );

        result.add(
          _ShiftWithOrders(
            shiftId: shiftRow['id'] as String,
            cashierName: shiftRow['cashier_name'] as String? ?? '',
            shiftName: shiftRow['shift_name'] as String?,
            startedAt: DateTime.fromMillisecondsSinceEpoch(startMs),
            endedAt: endMs != null
                ? DateTime.fromMillisecondsSinceEpoch(endMs)
                : null,
            isActive: endMs == null,
            orders: orders,
            productsSold: productsSold,
            shiftExpenses: expenseRows
                .map((e) => Map<String, dynamic>.from(e))
                .toList(),
          ),
        );
        // Shift aggregation can be expensive on a long history. Yield between
        // shifts so the loading UI continues to animate and accept input.
        await Future<void>.delayed(Duration.zero);
      }

      // Skip rendering ended shifts with zero orders (keep active shifts alive).
      // Do NOT delete them — data loss prevention.
      final emptyEndedShiftIds = result
          .where((s) => s.orders.isEmpty && !s.isActive)
          .map((s) => s.shiftId)
          .toSet();
      result.removeWhere((s) => emptyEndedShiftIds.contains(s.shiftId));

      // ── Load orphan orders (not assigned to any shift) ──
      final assignedOrderIds = <String>{};
      for (final s in result) {
        for (final o in s.orders) {
          assignedOrderIds.add(o.id);
        }
      }
      final unassignedRows = <Map<String, dynamic>>[];

      // Orphans from server orders
      for (final so in serverOrders) {
        if (!assignedOrderIds.contains(so.id)) {
          unassignedRows.add(Map<String, dynamic>.from(so.toJson()));
        }
      }

      // Orphans from local DB
      final localOrphanRows = await db.query(
        '"order"',
        where: '(deleted IS NULL OR deleted = 0)',
        orderBy: 'created_at ASC',
      );
      for (final or in localOrphanRows) {
        final oid = or['id'] as String;
        if (!assignedOrderIds.contains(oid)) {
          unassignedRows.add(Map<String, dynamic>.from(or));
        }
      }

      if (unassignedRows.isNotEmpty) {
        Log.d('ORDERS_LOAD', 'found ${unassignedRows.length} orphan order(s)');

        final orphanOrders = <Order>[];

        final orphanIds = unassignedRows.map((o) => o['id'] as String).toList();
        final itemsMap = await LocalDatabase.getItemsByOrderIds(orphanIds);

        final driverIds = <String>{};
        for (final o in unassignedRows) {
          final id = o['driver_id'] as String?;
          if (id != null && id.isNotEmpty) driverIds.add(id);
        }
        final driverNames = <String, String>{};
        if (driverIds.isNotEmpty) {
          final ph = List.filled(driverIds.length, '?').join(',');
          final dRows = await db.rawQuery(
            'SELECT id, name FROM driver WHERE id IN ($ph)',
            driverIds.toList(),
          );
          for (final r in dRows) {
            driverNames[r['id'] as String] = r['name'] as String? ?? '';
          }
        }

        for (final rawOrder in unassignedRows) {
          final map = Map<String, dynamic>.from(rawOrder);
          final oid = map['id'] as String;

          // Only overwrite items from local DB when they exist
          final localItems = itemsMap[oid];
          if (localItems != null && localItems.isNotEmpty) {
            map['items'] = localItems;
          }

          final driverId = map['driver_id'] as String?;
          if (driverId != null && driverId.isNotEmpty) {
            map['driverDelivery'] = {
              'driver': {
                'id': driverId,
                'name': driverNames[driverId] ?? '',
                'phone': '',
              },
            };
          }
          try {
            orphanOrders.add(Order.fromJson(map));
          } catch (e) {
            Log.e('ORDERS_LOAD', 'orphan Order.fromJson error: $e');
          }
        }

        orphanOrders.sort((a, b) => a.createdAt.compareTo(b.createdAt));

        final productQtyMap = <String, int>{};
        final productExtrasMap = <String, Set<String>>{};
        for (final order in orphanOrders) {
          for (final item in order.items) {
            final name = item.productName.trim();
            if (name.isNotEmpty) {
              productQtyMap[name] = (productQtyMap[name] ?? 0) + item.quantity;
              for (final extra in item.extras) {
                productExtrasMap
                    .putIfAbsent(name, () => <String>{})
                    .add(extra.extraName);
              }
            }
          }
        }
        final orphanProducts =
            productQtyMap.entries
                .map(
                  (e) => _ProductSummary(
                    name: e.key,
                    totalQty: e.value,
                    extras: (productExtrasMap[e.key] ?? <String>{}).toList(),
                  ),
                )
                .toList()
              ..sort((a, b) => b.totalQty.compareTo(a.totalQty));

        final earliest = orphanOrders
            .map((o) => o.createdAt)
            .reduce((a, b) => a.isBefore(b) ? a : b);
        result.add(
          _ShiftWithOrders(
            shiftId: '__orphan__',
            cashierName: '',
            shiftName: 'بدون شيفت',
            startedAt: earliest,
            endedAt: null,
            isActive: false,
            orders: orphanOrders,
            productsSold: orphanProducts,
            shiftExpenses: const [],
          ),
        );
      }

      if (!_isMounted) return;
      Log.d('ORDERS_LOAD', 'final shifts to display=${result.length}');

      // Keep existing expansions; if none, auto-expand the latest shift
      final shiftIdSet = result.map((s) => s.shiftId).toSet();
      var kept = _expandedIds.intersection(shiftIdSet);
      if (kept.isEmpty && result.isNotEmpty) kept = {result.first.shiftId};

      setState(() {
        _shifts = result;
        _expandedIds = kept;
        _isLoading = false;
      });
    } catch (e, st) {
      Log.e('ORDERS_LOAD', 'ERROR: $e');
      Log.d('ORDERS_LOAD', 'stack: $st');
      if (_isMounted) setState(() => _isLoading = false);
    }
  }

  /// Builds a single synthetic group containing orders from ALL branches,
  /// reusing the existing shift-section rendering. Used for the "الكل" tab.
  Future<void> _loadAllBranchesAggregate(String ownBranchId) async {
    try {
      final mergedById = <String, Order>{};
      final api = context.read<RestaurantApiService>();

      // Always load local orders as primary
      try {
        final localRows = await LocalDatabase.getAllBranchesOrdersNormalized(
          ownBranchId: ownBranchId,
        );
        for (final map in localRows) {
          try {
            final o = Order.fromJson(map);
            mergedById[o.id] = o;
          } catch (e2) {
            Log.e('ORDERS_LOAD', '[ALL] local Order.fromJson error: $e2');
          }
        }
      } catch (e) {
        Log.e('ORDERS_LOAD', '[ALL] local load failed: $e');
      }

      // Supplement with server orders (dedup by id)
      try {
        final serverOrders = await api.getOrders();
        Log.d(
          'ORDERS_LOAD',
          '[ALL] loaded ${serverOrders.length} orders from server',
        );
        for (final so in serverOrders) {
          if (!mergedById.containsKey(so.id)) {
            mergedById[so.id] = so;
          }
        }
      } catch (e) {
        Log.e('ORDERS_LOAD', '[ALL] server fetch failed (non-fatal): $e');
      }

      final orders = mergedById.values.toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

      // Product totals across all branches.
      final productQtyMap = <String, int>{};
      final productExtrasMap = <String, Set<String>>{};
      for (final order in orders) {
        for (final item in order.items) {
          final name = item.productName.trim();
          if (name.isNotEmpty) {
            productQtyMap[name] = (productQtyMap[name] ?? 0) + item.quantity;
            for (final extra in item.extras) {
              productExtrasMap
                  .putIfAbsent(name, () => <String>{})
                  .add(extra.extraName);
            }
          }
        }
      }
      final productsSold =
          productQtyMap.entries
              .map(
                (e) => _ProductSummary(
                  name: e.key,
                  totalQty: e.value,
                  extras: (productExtrasMap[e.key] ?? <String>{}).toList(),
                ),
              )
              .toList()
            ..sort((a, b) => b.totalQty.compareTo(a.totalQty));

      final aggregate = _ShiftWithOrders(
        shiftId: '__all_branches__',
        cashierName: '',
        shiftName: 'كل الفروع',
        startedAt: DateTime.now(),
        endedAt: null,
        isActive: false,
        orders: orders,
        productsSold: productsSold,
        shiftExpenses: const [],
      );

      if (!_isMounted) return;
      setState(() {
        _shifts = [aggregate];
        _expandedIds = {aggregate.shiftId};
        _isLoading = false;
      });
    } catch (e) {
      Log.e('ORDERS_LOAD', '[ALL] error: $e');
      if (_isMounted) setState(() => _isLoading = false);
    }
  }

  // ─── Build ───────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return BranchTabWrapper(showAllTab: true, builder: (_) => _buildBody());
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_shifts.isEmpty) {
      return _buildEmptyScreen();
    }
    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView.builder(
        itemCount: _shifts.length,
        itemBuilder: (_, i) => _buildShiftSection(_shifts[i]),
      ),
    );
  }

  // ─── Shift Section ───────────────────────────────────────────

  Widget _buildShiftSection(_ShiftWithOrders shift) {
    final isExpanded = _expandedIds.contains(shift.shiftId);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Shift header ──────────────────────────────────────
        InkWell(
          onTap: () => setState(() {
            if (isExpanded) {
              _expandedIds.remove(shift.shiftId);
            } else {
              _expandedIds.add(shift.shiftId);
            }
          }),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            decoration: BoxDecoration(
              color: shift.isActive
                  ? (isDark
                        ? Colors.blue.shade900.withAlpha(180)
                        : Colors.blue.shade50)
                  : (isDark
                        ? const Color(0xFF1F2937)
                        : const Color(0xFFF3F4F6)),
              border: Border(
                bottom: BorderSide(
                  color: isDark ? Colors.grey.shade800 : Colors.grey.shade300,
                ),
              ),
            ),
            child: Row(
              children: [
                // Expand/collapse icon
                Icon(
                  isExpanded
                      ? Icons.keyboard_arrow_down_rounded
                      : Icons.keyboard_arrow_left_rounded,
                  size: 20,
                  color: isDark ? Colors.white70 : Colors.grey.shade700,
                ),
                const SizedBox(width: 6),

                // Active badge
                if (shift.isActive) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.green.shade600,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'نشط',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],

                // Shift name + time range
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        shift.shiftName ?? shift.shiftLabel,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: isDark ? Colors.white : Colors.grey.shade800,
                        ),
                        textAlign: TextAlign.right,
                      ),
                      Text(
                        shift.shiftLabel,
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark
                              ? Colors.grey.shade500
                              : Colors.grey.shade500,
                        ),
                        textAlign: TextAlign.right,
                      ),
                    ],
                  ),
                ),

                const SizedBox(width: 20),

                // Stats
                _ShiftStat(
                  label: 'طلب',
                  value: '${shift.orderCount}',
                  color: isDark ? Colors.white : Colors.grey.shade800,
                ),
                const SizedBox(width: 16),
                _ShiftStat(
                  label: 'ج.م',
                  value: shift.paidRevenue.toStringAsFixed(0),
                  color: Colors.green.shade600,
                ),
                const SizedBox(width: 4),

                // Print shift report button
                IconButton(
                  icon: const Icon(
                    Icons.print_outlined,
                    size: 18,
                    color: Colors.white70,
                  ),
                  tooltip: 'طباعة تقرير الشيفت',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 30,
                    minHeight: 30,
                  ),
                  onPressed: () => _printShiftReport(shift),
                ),

                // Delete button — disabled for active shifts. Shown for the
                // synthetic __orphan__ section as well: it has no shift row,
                // but its orders are real and were previously unreachable, so
                // the section could never be cleared.
                if (shift.shiftId != '__orphan__' || shift.orderCount > 0)
                  IconButton(
                    icon: Icon(
                      Icons.delete_outline,
                      size: 18,
                      color: shift.isActive
                          ? Colors.grey.shade500
                          : Colors.red.shade400,
                    ),
                    tooltip: shift.isActive
                        ? 'أنهِ الشيفت أولاً لحذفه'
                        : (shift.shiftId == '__orphan__'
                              ? 'حذف الطلبات غير التابعة لشيفت'
                              : 'حذف الشيفت'),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 30,
                      minHeight: 30,
                    ),
                    onPressed: shift.isActive
                        ? null
                        : () => _confirmDeleteShift(shift),
                  ),
              ],
            ),
          ),
        ),

        // ── Expanded content (table + summary panel) ─────────
        if (isExpanded) _buildShiftContent(shift),

        const SizedBox(height: 2),
      ],
    );
  }

  // ─── Shift Content (table + summary panel) ──────────────────

  Widget _buildShiftContent(_ShiftWithOrders shift) {
    final hasSummary = shift.orderCount > 0;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Orders table — fills remaining width
        Expanded(
          child: shift.orders.isEmpty
              ? _buildShiftEmpty()
              : _buildOrdersTable(shift),
        ),

        // Summary panel — only when there's something to show
        if (hasSummary) _buildSummaryPanel(shift),
      ],
    );
  }

  Widget _buildSummaryPanel(_ShiftWithOrders shift) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final panelBg = isDark ? const Color(0xFF0F172A) : const Color(0xFF1E293B);
    final border = isDark ? Colors.grey.shade800 : Colors.grey.shade700;

    return Container(
      width: 240,
      decoration: BoxDecoration(
        color: panelBg,
        border: Border(left: BorderSide(color: border)),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            // ── 1. Products ──────────────────────────────────
            if (shift.productsSold.isNotEmpty) ...[
              _pTitle('المنتجات المباعة', Colors.white),
              _pDivider(),
              ...shift.productsSold.map(_pProductRow),
              const SizedBox(height: 8),
            ],

            // ── 2. Revenue ───────────────────────────────────
            _pTitle('الإيرادات', Colors.green.shade400),
            _pDivider(),
            _pRow('إجمالي المبيعات', shift.totalRevenue),
            _pRow('مدفوع', shift.paidRevenue, color: Colors.green.shade400),
            if (shift.unpaidRevenue > 0.5)
              _pRow(
                'غير مدفوع',
                shift.unpaidRevenue,
                color: Colors.red.shade400,
              ),
            const SizedBox(height: 8),

            // ── 3. Delivery (only if exists) ─────────────────
            if (shift.hasDelivery) ...[
              _pTitle('التوصيل', Colors.blue.shade400),
              _pDivider(),
              _pRowInt('عدد طلبات التوصيل', shift.deliveryOrders.length),
              if (shift.deliveryFeeTotal > 0)
                _pRow(
                  'رسوم التوصيل (تُخصم)',
                  shift.deliveryFeeTotal,
                  color: Colors.orange.shade400,
                ),
              const SizedBox(height: 8),
            ],

            // ── 4. Expenses (only if exists) ─────────────────
            if (shift.hasExpenses) ...[
              _pTitle('المصروفات', Colors.red.shade400),
              _pDivider(),
              ...shift.shiftExpenses.map(_pExpenseRow),
              _pRow(
                'إجمالي المصروفات',
                shift.totalExpenses,
                color: Colors.red.shade400,
              ),
              const SizedBox(height: 8),
            ],

            // ── 5. Net Profit ─────────────────────────────────
            Container(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: Colors.grey.shade600, width: 2),
                ),
              ),
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _pTitle('الصافي', Colors.white),
                  _pDivider(),
                  _pRow(
                    'الإيرادات',
                    shift.paidRevenue,
                    color: Colors.green.shade400,
                  ),
                  if (shift.hasExpenses)
                    _pRow(
                      'المصروفات',
                      shift.totalExpenses,
                      color: Colors.red.shade400,
                      prefix: '−',
                    ),
                  if (shift.hasDelivery && shift.deliveryFeeTotal > 0)
                    _pRow(
                      'رسوم التوصيل',
                      shift.deliveryFeeTotal,
                      color: Colors.orange.shade400,
                      prefix: '−',
                    ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      vertical: 6,
                      horizontal: 8,
                    ),
                    decoration: BoxDecoration(
                      color: shift.netProfit >= 0
                          ? Colors.green.shade900.withAlpha(100)
                          : Colors.red.shade900.withAlpha(100),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: shift.netProfit >= 0
                            ? Colors.green.shade700
                            : Colors.red.shade700,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${shift.netProfit.toInt()} ج.م',
                          style: TextStyle(
                            color: shift.netProfit >= 0
                                ? Colors.green.shade400
                                : Colors.red.shade400,
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                        Text(
                          'صافي الربح',
                          style: TextStyle(
                            color: shift.netProfit >= 0
                                ? Colors.green.shade400
                                : Colors.red.shade400,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                      ],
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

  // ── Panel helpers (dark-bg styled) ───────────────────────────

  Widget _pTitle(String text, Color color) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Text(
      text,
      textAlign: TextAlign.right,
      style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 12),
    ),
  );

  Widget _pDivider() => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Divider(color: Colors.grey.shade700, height: 1),
  );

  Widget _pRow(
    String label,
    double value, {
    Color color = Colors.white70,
    String prefix = '',
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          '$prefix${value.toInt()} ج.م',
          style: TextStyle(
            color: color,
            fontSize: 11,
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(
          label,
          style: const TextStyle(color: Colors.white70, fontSize: 11),
        ),
      ],
    ),
  );

  Widget _pRowInt(String label, int value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          '$value',
          style: TextStyle(
            color: Colors.blue.shade300,
            fontWeight: FontWeight.bold,
            fontSize: 11,
          ),
        ),
        Text(
          label,
          style: const TextStyle(color: Colors.white70, fontSize: 11),
        ),
      ],
    ),
  );

  Widget _pProductRow(_ProductSummary p) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: Colors.blue.shade800,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                '×${p.totalQty}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                p.name,
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 11),
              ),
            ),
          ],
        ),
        ...p.extras.map(
          (extra) => Padding(
            padding: const EdgeInsets.only(top: 1, right: 30),
            child: Text(
              '+ $extra',
              style: TextStyle(fontSize: 10, color: Colors.orange[700]),
              textAlign: TextAlign.right,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _pExpenseRow(Map<String, dynamic> e) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Text(
          '${(e['amount'] as num).toInt()} ج.م',
          style: TextStyle(
            color: Colors.red.shade400,
            fontSize: 11,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            e['name'] as String? ?? '',
            textAlign: TextAlign.right,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70, fontSize: 11),
          ),
        ),
      ],
    ),
  );

  // ─── Print Shift Report ───────────────────────────────────────

  Future<void> _printShiftReport(_ShiftWithOrders shift) async {
    try {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('جاري الطباعة...'),
          duration: Duration(seconds: 1),
        ),
      );

      int cashierTotal = 0, cashierPickup = 0, cashierPickupUnpaid = 0;
      int cashierHall = 0, cashierDelivery = 0;
      int webTotal = 0, webPickup = 0, webDelivery = 0;

      for (final o in shift.orders) {
        final t = o.type.toUpperCase();
        final src = o.source.toUpperCase();

        if (src == 'WEB') {
          webTotal++;
          if (t == 'DELIVERY') {
            webDelivery++;
          } else if (t.contains('PICKUP')) {
            webPickup++;
          }
        } else {
          cashierTotal++;
          if (t == 'DELIVERY') {
            cashierDelivery++;
          } else if (t == 'PICKUP_UNPAID') {
            cashierPickupUnpaid++;
          } else if (t == 'PICKUP' || t == 'PICKUP_PAID') {
            cashierPickup++;
          } else if (t == 'DINE_IN') {
            cashierHall++;
          }
        }
      }

      final printService = context.read<PrintService>();
      await ShiftReceiptBuilder.printShiftReport(
        printService: printService,
        shiftName: shift.displayName,
        startedAt: shift.startedAt,
        endedAt: shift.endedAt,
        totalOrders: shift.orderCount,
        cashierTotal: cashierTotal,
        cashierPickup: cashierPickup,
        cashierPickupUnpaid: cashierPickupUnpaid,
        cashierHall: cashierHall,
        cashierDelivery: cashierDelivery,
        webTotal: webTotal,
        webPickup: webPickup,
        webDelivery: webDelivery,
        orderLines: const [],
        totalRevenue: shift.totalRevenue,
        paidRevenue: shift.paidRevenue,
        unpaidRevenue: shift.unpaidRevenue,
        hasDelivery: shift.hasDelivery,
        deliveryOrderCount: shift.deliveryOrders.length,
        deliveryFeeTotal: shift.deliveryFeeTotal,
        totalExpenses: shift.totalExpenses,
        netProfit: shift.netProfit,
      );

      // Ask whether to print the product sales receipt.
      if (shift.productsSold.isNotEmpty && mounted) {
        final printProducts = await showDialog<bool>(
          context: context,
          builder: (_) => Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('طباعة المنتجات المباعة'),
              content: const Text(
                'هل تريد طباعة تقرير المنتجات المباعة للمطبخ؟',
              ),
              actionsAlignment: MainAxisAlignment.spaceBetween,
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('تخطي'),
                ),
                ElevatedButton.icon(
                  icon: const Icon(Icons.print),
                  label: const Text('طباعة'),
                  onPressed: () => Navigator.pop(context, true),
                ),
              ],
            ),
          ),
        );

        if (printProducts == true && mounted) {
          // Best-effort product-name → category-name map from the local cache
          // so the report can group products under their categories.
          final catByName = <String, String>{};
          try {
            final db = await LocalDatabase.database;
            final rows = await db.rawQuery(
              'SELECT p.name AS name, p.name_ar AS name_ar, '
              "COALESCE(c.name_ar, '') AS cname "
              'FROM product p LEFT JOIN category c ON c.id = p.category_id',
            );
            for (final r in rows) {
              final c = (r['cname'] as String?) ?? '';
              if (c.isEmpty) continue;
              final n = (r['name'] as String?) ?? '';
              final na = (r['name_ar'] as String?) ?? '';
              if (n.isNotEmpty) catByName[n] = c;
              if (na.isNotEmpty) catByName[na] = c;
            }
          } catch (e) {
            Log.w('Orders', '_printShiftReport failed', e);
          }
          final products = shift.productsSold
              .map(
                (p) => (
                  name: p.name,
                  qty: p.totalQty,
                  category: catByName[p.name] ?? '',
                  extras: p.extras,
                ),
              )
              .toList();
          await ShiftReceiptBuilder.printProductSalesReport(
            printService: printService,
            shiftName: shift.displayName,
            products: products,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('فشل الطباعة: $e')));
      }
    }
  }

  // ─── Delete Shift ────────────────────────────────────────────

  Future<void> _confirmDeleteShift(_ShiftWithOrders shift) async {
    // The synthetic section has no shift row and no expenses of its own —
    // only orders — so it needs its own wording, and it must warn that the
    // takings drop, since these are real sales rather than a container.
    final isOrphan = shift.shiftId == '__orphan__';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(
            isOrphan ? 'حذف الطلبات' : 'حذف الشيفت',
            style: const TextStyle(color: Colors.red),
          ),
          content: Text(
            isOrphan
                ? 'هل تريد حذف الطلبات غير التابعة لأي شيفت نهائياً؟\n\n'
                      'سيتم حذف ${shift.orderCount} طلب، وستنقص الإيرادات '
                      'والتقارير بقيمتها.\n\n'
                      'لا يمكن التراجع عن هذا الإجراء.'
                : 'هل تريد حذف "${shift.displayName}" نهائياً؟\n\n'
                      'سيتم حذف:\n'
                      '• ${shift.orderCount} طلب\n'
                      '• جميع المصروفات في هذه الفترة\n\n'
                      'لا يمكن التراجع عن هذا الإجراء.',
          ),
          actionsAlignment: MainAxisAlignment.spaceBetween,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(context, true),
              child: const Text(
                'حذف نهائي',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true && mounted) {
      await _executeDeleteShift(shift.shiftId, shift.orders);
    }
  }

  Future<void> _executeDeleteShift(String shiftId, List<Order> orders) async {
    try {
      final api = context.read<RestaurantApiService>();
      if (shiftId == '__orphan__') {
        // No shift row exists behind this section, so the shift path would
        // look one up, find nothing, and return having deleted nothing at all
        // — which is exactly why these orders used to survive.
        await LocalDatabase.deleteOrdersByIds(orders.map((o) => o.id).toList());
      } else {
        await ShiftService.deleteShiftWithOrders(shiftId);
      }

      // Best-effort server delete — fire-and-forget, never blocks UI.
      // sync_queue already enqueues DELETE actions for each order.
      for (final order in orders) {
        api.deleteOrder(order.id).catchError((_) => false);
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              shiftId == '__orphan__'
                  ? 'تم حذف الطلبات غير التابعة لشيفت'
                  : 'تم حذف الشيفت وجميع طلباته',
            ),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 3),
          ),
        );
        _loadData();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('فشل الحذف: $e')));
      }
    }
  }

  Widget _buildShiftEmpty() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 48),
      color: Theme.of(context).brightness == Brightness.dark
          ? Colors.black12
          : Colors.grey.shade50,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.receipt_long_outlined,
              size: 48,
              color: Colors.grey.shade500,
            ),
            const SizedBox(height: 12),
            Text(
              'لا توجد طلبات في هذا الشيفت',
              style: TextStyle(color: Colors.grey.shade500, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyScreen() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.history_rounded, size: 64, color: Colors.grey.shade400),
          const SizedBox(height: 16),
          Text(
            'لا توجد شيفتات',
            style: TextStyle(color: Colors.grey.shade500, fontSize: 16),
          ),
          const SizedBox(height: 8),
          Text(
            'افتح شيفتاً من شاشة الكاشير لتبدأ',
            style: TextStyle(color: Colors.grey.shade400, fontSize: 13),
          ),
          const SizedBox(height: 24),
          FutureBuilder<int>(
            future: LocalDatabase.countOrphanedOrders(
              branchProvider?.currentBranchId ?? '',
            ),
            builder: (ctx, snap) {
              final count = snap.data ?? 0;
              if (count == 0) return const SizedBox.shrink();
              return ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red.shade700,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 12,
                  ),
                ),
                icon: const Icon(Icons.delete_sweep, size: 20),
                label: Text('حذف $count طلب يتيم'),
                onPressed: () => _confirmCleanupOrphaned(count),
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _confirmCleanupOrphaned(int count) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text(
            'حذف الطلبات الأيتام',
            style: TextStyle(color: Colors.red),
          ),
          content: Text(
            'تم العثور على $count طلباً ليس لها شيفت.\n\n'
            'سيتم حذفها نهائياً من:\n'
            '• الجهاز المحلي\n'
            '• السيرفر (إذا كانت متزامنة)\n\n'
            'لا يمكن التراجع عن هذا الإجراء.',
          ),
          actionsAlignment: MainAxisAlignment.spaceBetween,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text(
                'حذف نهائي',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true && mounted) {
      await _executeCleanupOrphaned();
    }
  }

  Future<void> _executeCleanupOrphaned() async {
    final bid = branchProvider?.currentBranchId ?? '';
    if (bid.isEmpty) return;

    final api = context.read<RestaurantApiService>();
    setState(() => _isLoading = true);

    try {
      // Orders are stored under the local restaurant row, not the branch, so
      // passing the branch id here matched nothing and the cleanup quietly
      // deleted zero rows every time.
      final deleted = await LocalDatabase.deleteOrphanedOrdersFromAllSources(
        restaurantId: await LocalDatabase.ensureOrderRestaurantId(bid),
        api: api,
      );
      // Notify all screens (Dashboard, All Orders, Reports) to reload.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('تم حذف $deleted طلباً يتيماً نهائياً'),
            backgroundColor: Colors.red.shade700,
          ),
        );
        _loadData();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('فشل الحذف: $e')));
      }
      setState(() => _isLoading = false);
    }
  }

  // ─── Orders Table (Table widget — FlexColumnWidth + TableBorder) ──

  Widget _buildOrdersTable(_ShiftWithOrders shift) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderColor = isDark ? Colors.grey.shade700 : Colors.grey.shade400;
    final innerH = isDark ? Colors.grey.shade800 : Colors.grey.shade300;

    return Table(
      columnWidths: const {
        0: FlexColumnWidth(6), // #
        1: FlexColumnWidth(9), // النوع
        2: FlexColumnWidth(11), // العميل
        3: FlexColumnWidth(25), // المنتجات
        4: FlexColumnWidth(10), // الإجمالي
        5: FlexColumnWidth(10), // الحالة
        6: FlexColumnWidth(10), // السائق
        7: FlexColumnWidth(9), // الكاشير
        8: FlexColumnWidth(7), // الوقت
        9: FlexColumnWidth(8), // الإجراءات
      },
      border: TableBorder(
        top: BorderSide(color: borderColor),
        bottom: BorderSide(color: borderColor),
        left: BorderSide(color: borderColor),
        right: BorderSide(color: borderColor),
        horizontalInside: BorderSide(color: innerH),
        verticalInside: BorderSide(color: borderColor),
      ),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        // ── Header ─────────────────────────────────────────────
        TableRow(
          decoration: BoxDecoration(color: Colors.blueGrey.shade800),
          children: [
            _th('#', align: TextAlign.center),
            _th('النوع', align: TextAlign.center),
            _th('العميل'),
            _th('المنتجات'),
            _th('الإجمالي', align: TextAlign.center),
            _th('الحالة', align: TextAlign.center),
            _th('السائق'),
            _th('الكاشير'),
            _th('الوقت', align: TextAlign.center),
            _th('الإجراءات', align: TextAlign.center),
          ],
        ),
        // ── Data rows ──────────────────────────────────────────
        ...shift.orders.asMap().entries.map(
          (e) => _buildOrderTableRow(
            e.value,
            e.key.isEven,
            isDark,
            orderCount: shift.orders.length,
          ),
        ),
      ],
    );
  }

  // Header cell
  Widget _th(String text, {TextAlign align = TextAlign.right}) => TableCell(
    verticalAlignment: TableCellVerticalAlignment.middle,
    child: SizedBox(
      height: 44,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Align(
          alignment: align == TextAlign.center
              ? Alignment.center
              : AlignmentDirectional.centerEnd,
          child: Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 13,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    ),
  );

  // Data row
  TableRow _buildOrderTableRow(
    Order order,
    bool isEven,
    bool isDark, {
    int orderCount = 1,
  }) {
    final driverName =
        (order.driverDelivery?['driver']?['name'] as String?) ?? '';
    final isDelivery = order.type.toUpperCase() == 'DELIVERY';
    final t = order.createdAt;
    final timeStr =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final isPaid = order.isPaid || order.status.toUpperCase() == 'COMPLETED';
    final rowBg = isEven
        ? Colors.blueGrey.shade900.withAlpha(77)
        : Colors.transparent;

    void openDetails() => _showOrderDetailsDialog(order);

    // Helper: wraps content in a tappable, padded cell
    TableCell td(Widget child, {bool isProducts = false}) => TableCell(
      verticalAlignment: isProducts
          ? TableCellVerticalAlignment.top
          : TableCellVerticalAlignment.middle,
      child: GestureDetector(
        onTap: openDetails,
        behavior: HitTestBehavior.opaque,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: EdgeInsets.symmetric(
            horizontal: 8,
            vertical: isProducts ? 8 : 8,
          ),
          child: child,
        ),
      ),
    );

    return TableRow(
      decoration: BoxDecoration(color: rowBg),
      children: [
        // رقم
        td(
          Text(
            order.displayOrderNumber,
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
            overflow: TextOverflow.ellipsis,
          ),
        ),

        // النوع
        td(Center(child: _TypeBadge(order.type))),

        // العميل
        td(
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _customerDisplay(order),
                style: const TextStyle(fontSize: 12),
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
              ),
              if (order.tableNumber != null && order.tableNumber!.isNotEmpty)
                Text(
                  'طاولة ${order.tableNumber}',
                  style: TextStyle(fontSize: 10, color: Colors.grey.shade500),
                ),
            ],
          ),
        ),

        // المنتجات
        td(
          order.items.isEmpty
              ? Text(
                  '—',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade500),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: order.items
                      .expand(
                        (item) => [
                          Padding(
                            padding: const EdgeInsets.only(bottom: 1),
                            child: Text(
                              '${item.productName} × ${item.quantity}',
                              style: const TextStyle(fontSize: 12),
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          ),
                          ...item.extras.map(
                            (extra) => Text(
                              '+ ${extra.extraName}'
                              '${extra.quantity > 1 ? ' ×${extra.quantity}' : ''}',
                              style: TextStyle(
                                fontSize: 10,
                                color: Colors.orange[700],
                              ),
                              textAlign: TextAlign.right,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      )
                      .toList(),
                ),
          isProducts: true,
        ),

        // الإجمالي
        td(
          Text(
            '${order.total.toStringAsFixed(0)} ج.م',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 12,
              color: isPaid ? Colors.green.shade600 : Colors.red.shade600,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),

        // الحالة
        td(Center(child: _StatusBadge(order.status, order.statusLabel))),

        // السائق
        td(
          Text(
            isDelivery && driverName.isNotEmpty ? driverName : '—',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 11,
              color: isDelivery && driverName.isNotEmpty
                  ? (isDark ? Colors.blue.shade300 : Colors.blue.shade700)
                  : Colors.grey.shade500,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),

        // الكاشير
        td(
          Text(
            order.cashierName ?? '—',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 11,
              color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),

        // الوقت
        td(
          Text(
            timeStr,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              color: isDark ? Colors.grey.shade400 : Colors.grey.shade600,
            ),
          ),
        ),

        // الإجراءات — no tap-to-details (buttons handle interaction)
        TableCell(
          verticalAlignment: TableCellVerticalAlignment.middle,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: _buildCompactActions(order, orderCount: orderCount),
            ),
          ),
        ),
      ],
    );
  }

  String _customerDisplay(Order order) {
    const cashPlaceholders = ['عميل نقد', 'cash customer'];
    final name = order.customerName ?? '';
    if (name.isEmpty ||
        cashPlaceholders.any((p) => name.toLowerCase() == p.toLowerCase())) {
      return order.customerPhone.isEmpty ? '—' : order.customerPhone;
    }
    return name;
  }

  // ─── Compact Actions ─────────────────────────────────────────

  List<Widget> _buildCompactActions(Order order, {int orderCount = 1}) {
    final provider = context.read<OrdersProvider>();
    final isDeliveryDispatched =
        order.type.toUpperCase() == 'DELIVERY' &&
        (order.status == 'DELIVERY_WITH_DRIVER' ||
            order.status == 'DELIVERY_AWAITING_CASH');

    final actions = <Widget>[];

    if (order.source != 'POS' && order.status == 'NEW') {
      actions.add(
        IconButton(
          icon: const Icon(
            Icons.close_rounded,
            size: 15,
            color: AppTheme.errorColor,
          ),
          onPressed: () => _rejectOrder(order.id, provider),
          tooltip: 'رفض',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
        ),
      );
      actions.add(
        IconButton(
          icon: const Icon(Icons.check_rounded, size: 15, color: Colors.green),
          onPressed: () => _acceptOrder(order.id, provider),
          tooltip: 'قبول',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
        ),
      );
    }

    if (!isDeliveryDispatched) {
      actions.add(
        IconButton(
          icon: const Icon(
            Icons.edit_outlined,
            size: 15,
            color: AppTheme.accentColor,
          ),
          onPressed: () => _showEditOrderDialog(order),
          tooltip: 'تعديل',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
        ),
      );
    }

    if (orderCount > 1) {
      actions.add(
        IconButton(
          icon: const Icon(
            Icons.delete_outline,
            size: 15,
            color: AppTheme.errorColor,
          ),
          onPressed: () => _deleteOrder(order, provider),
          tooltip: 'حذف',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
        ),
      );
    }

    return actions;
  }

  // ─── Actions ─────────────────────────────────────────────────

  Future<void> _acceptOrder(String orderId, OrdersProvider provider) async {
    final success = await provider.acceptOrder(orderId);
    if (!mounted) return;
    if (!success) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('فشل قبول الطلب'),
          backgroundColor: Colors.red,
        ),
      );
    } else {
      _loadData();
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
    if (!mounted) return;
    if (!success) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('فشل رفض الطلب'),
          backgroundColor: Colors.red,
        ),
      );
    } else {
      _loadData();
    }
  }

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
              Text('هل أنت متأكد من حذف الطلب ${order.displayOrderNumber}؟'),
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

    await provider.deleteOrder(order.id);
    if (!mounted) return;

    // After ANY order deletion, check ALL shifts for emptiness — only count
    // orders with an exact shift_id match (NOT time-range orphans).
    try {
      final branchId = context.read<BranchProvider>().currentBranchId;
      final db = await OfflineDatabaseService.database;
      if (branchId != null && branchId.isNotEmpty) {
        final allShifts = await db.query(
          'cashier_shifts',
          where: 'branch_id = ?',
          whereArgs: [branchId],
          columns: ['id'],
        );
        for (final row in allShifts) {
          final sid = row['id'] as String;
          final remaining = await db.rawQuery(
            '''
            SELECT COUNT(*) as cnt FROM "order"
            WHERE shift_id = ? AND (deleted IS NULL OR deleted = 0)
          ''',
            [sid],
          );
          final cnt = (remaining.first['cnt'] as int?) ?? 0;
          if (cnt == 0) {
            await LocalDatabase.deleteShiftWithOrders(sid);
            Log.d(
              'DELETE_ORDER',
              'deleted empty shift $sid (after order deletion)',
            );
          }
        }
      }
    } catch (e) {
      Log.e('DELETE_ORDER', 'error checking shifts after delete: $e');
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('تم حذف الطلب'),
        backgroundColor: Colors.green,
        duration: Duration(seconds: 2),
      ),
    );
    _loadData();
  }

  // ─── Order Details Dialog ─────────────────────────────────────

  Future<Order> _fetchOrderWithDetails(Order order) async {
    try {
      final rawOrder = await OfflineDatabaseService.getOrderById(order.id);
      if (rawOrder == null) return order;

      final enriched = Map<String, dynamic>.from(rawOrder);
      final db = await OfflineDatabaseService.database;

      final areaId = enriched['area_id'] as String?;
      if (areaId != null && areaId.isNotEmpty) {
        final rows = await db.query(
          'area',
          where: 'id = ?',
          whereArgs: [areaId],
          limit: 1,
        );
        if (rows.isNotEmpty) {
          enriched['area'] = {
            'name': rows.first['name_ar'] ?? rows.first['name'] ?? '',
          };
        }
      }

      final driverId = enriched['driver_id'] as String?;
      if (driverId != null && driverId.isNotEmpty) {
        final rows = await db.query(
          'driver',
          where: 'id = ?',
          whereArgs: [driverId],
          limit: 1,
        );
        if (rows.isNotEmpty) {
          enriched['driverDelivery'] = {
            'driver': {
              'id': driverId,
              'name': rows.first['name'] as String? ?? '',
              'phone': rows.first['phone'] as String? ?? '',
            },
          };
        }
      }

      return Order.fromJson(enriched);
    } catch (_) {
      return order;
    }
  }

  Future<void> _showOrderDetailsDialog(Order order) async {
    if (!mounted) return;
    final fullOrder = await _fetchOrderWithDetails(order);
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          titlePadding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  'تفاصيل الطلب  ${fullOrder.displayOrderNumber}',
                  style: const TextStyle(fontSize: 16),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: _getStatusColor(fullOrder.status).withAlpha(30),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  fullOrder.statusLabel,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: _getStatusColor(fullOrder.status),
                  ),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 720,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _sectionCard(
                          icon: Icons.receipt_long,
                          title: 'معلومات الطلب',
                          children: [
                            _infoRow('رقم الطلب', '#${fullOrder.orderNumber}'),
                            if (fullOrder.simpleOrderNumber.isNotEmpty)
                              _infoRow(
                                'الرقم التسلسلي',
                                fullOrder.simpleOrderNumber,
                              ),
                            _infoRow('نوع الطلب', fullOrder.typeLabel),
                            _infoRow(
                              'المصدر',
                              fullOrder.source == 'POS' ? 'كاشير' : 'ويب',
                            ),
                            _infoRow(
                              'التاريخ',
                              Formatters.formatDateTime(fullOrder.createdAt),
                            ),
                            _infoRow(
                              'الدفع',
                              fullOrder.isPaid
                                  ? 'مدفوع${fullOrder.paymentMethod != null ? ' (${_paymentMethodLabel(fullOrder.paymentMethod!)})' : ''}'
                                  : 'غير مدفوع',
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _sectionCard(
                          icon: Icons.person,
                          title: 'بيانات العميل',
                          children: [
                            _infoRow(
                              'الاسم',
                              fullOrder.customerName ?? 'غير محدد',
                            ),
                            _infoRow(
                              'الهاتف',
                              Formatters.formatPhoneNumber(
                                fullOrder.customerPhone,
                              ),
                            ),
                            if (fullOrder.type == 'DELIVERY') ...[
                              if (fullOrder.areaName != null)
                                _infoRow('المنطقة', fullOrder.areaName!),
                              if (fullOrder.deliveryAddress != null)
                                _infoRow('العنوان', fullOrder.deliveryAddress!),
                              if ((fullOrder.driverDelivery?['driver']?['name']
                                          as String?)
                                      ?.isNotEmpty ==
                                  true)
                                _infoRow(
                                  'السائق',
                                  fullOrder.driverDelivery!['driver']['name']
                                      .toString(),
                                ),
                            ],
                            if (fullOrder.type == 'DINE_IN' &&
                                fullOrder.tableNumber != null)
                              _infoRow('رقم الطاولة', fullOrder.tableNumber!),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _sectionCard(
                    icon: Icons.shopping_bag,
                    title: 'المنتجات (${fullOrder.items.length})',
                    children: fullOrder.items.isEmpty
                        ? [
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                'لا توجد منتجات مسجلة',
                                style: TextStyle(
                                  color: Colors.grey[500],
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ]
                        : fullOrder.items.map((item) {
                            return Container(
                              padding: const EdgeInsets.symmetric(vertical: 7),
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(
                                    color: Colors.grey.withAlpha(20),
                                  ),
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    width: 28,
                                    height: 28,
                                    decoration: BoxDecoration(
                                      color: AppTheme.primaryColor.withAlpha(
                                        20,
                                      ),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      '${item.quantity}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.productName,
                                          style: const TextStyle(fontSize: 13),
                                        ),
                                        if (item.sizeName != null)
                                          Text(
                                            item.sizeName!,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.grey[500],
                                            ),
                                          ),
                                        ...item.extras.map(
                                          (e) => Text(
                                            '+ ${e.extraName}'
                                            '${e.quantity > 1 ? ' ×${e.quantity}' : ''}'
                                            '  +${e.totalPrice.toStringAsFixed(0)} ج.م',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.orange[700],
                                            ),
                                          ),
                                        ),
                                        if (item.notes != null &&
                                            item.notes!.isNotEmpty)
                                          Text(
                                            'ملاحظة: ${item.notes}',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.orange[700],
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        Formatters.formatCurrency(
                                          item.totalPrice,
                                        ),
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                      ),
                                      Text(
                                        '${Formatters.formatCurrency(item.unitPrice)} / حبة',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.grey[500],
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                  ),
                  const SizedBox(height: 12),
                  _sectionCard(
                    icon: Icons.calculate,
                    title: 'الإجماليات',
                    children: [
                      _totalRow('المجموع الفرعي', fullOrder.subtotal),
                      if (fullOrder.deliveryFee > 0)
                        _totalRow('رسوم التوصيل', fullOrder.deliveryFee),
                      if (fullOrder.discount > 0)
                        _totalRow(
                          'الخصم',
                          fullOrder.discount,
                          isNegative: true,
                        ),
                      if (fullOrder.tax > 0)
                        _totalRow('الضريبة', fullOrder.tax),
                      const Divider(height: 10),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: [
                            const Text(
                              'الإجمالي الكلي',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              Formatters.formatCurrency(fullOrder.total),
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                color: AppTheme.primaryColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _buildCashierAttribution(fullOrder),
                  const SizedBox(height: 12),
                  _sectionCard(
                    icon: Icons.schedule,
                    title: 'التوقيتات',
                    children: [
                      _infoRow(
                        'الإنشاء',
                        Formatters.formatDateTime(fullOrder.createdAt),
                      ),
                      if (fullOrder.acceptedAt != null)
                        _infoRow(
                          'القبول',
                          Formatters.formatDateTime(fullOrder.acceptedAt!),
                        ),
                      if (fullOrder.rejectedAt != null)
                        _infoRow(
                          'الرفض',
                          Formatters.formatDateTime(fullOrder.rejectedAt!),
                        ),
                      if (fullOrder.handedToDriverAt != null)
                        _infoRow(
                          'التسليم للسائق',
                          Formatters.formatDateTime(
                            fullOrder.handedToDriverAt!,
                          ),
                        ),
                      if (fullOrder.paidAt != null)
                        _infoRow(
                          'الدفع',
                          Formatters.formatDateTime(fullOrder.paidAt!),
                        ),
                      if (fullOrder.completedAt != null)
                        _infoRow(
                          'الاكتمال',
                          Formatters.formatDateTime(fullOrder.completedAt!),
                        ),
                    ],
                  ),
                  if (fullOrder.notes != null &&
                      fullOrder.notes!.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _sectionCard(
                      icon: Icons.notes,
                      title: 'ملاحظات',
                      children: [
                        Text(
                          fullOrder.notes!,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 4),
                ],
              ),
            ),
          ),
          actionsAlignment: MainAxisAlignment.spaceBetween,
          actions: [
            TextButton.icon(
              icon: const Icon(Icons.history, size: 16),
              label: const Text('سجل الإجراءات'),
              onPressed: () {
                Navigator.pop(ctx);
                _showActionLogsDialog(fullOrder);
              },
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.print, size: 16),
                  label: const Text('طباعة'),
                  onPressed: () => _showPrintDialog(fullOrder),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('إغلاق'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ─── Edit Order Dialog ────────────────────────────────────────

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
              title: Text('تعديل الطلب ${order.displayOrderNumber}'),
              content: SizedBox(
                width: 640,
                height: 520,
                child: Form(
                  key: formKey,
                  child: ListView(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.grey.withAlpha(13),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Column(
                          children: [
                            _infoRow('رقم الطلب', order.displayOrderNumber),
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
                      DropdownButtonFormField<String>(
                        initialValue: selectedType,
                        decoration: const InputDecoration(
                          labelText: 'نوع الطلب',
                        ),
                        items: [
                          const DropdownMenuItem(
                            value: 'DINE_IN',
                            child: Text('🍽️ صالة'),
                          ),
                          const DropdownMenuItem(
                            value: 'PICKUP_UNPAID',
                            child: Text('🍔 استلام'),
                          ),
                          const DropdownMenuItem(
                            value: 'DELIVERY',
                            child: Text('🚚 توصيل'),
                          ),
                          if (!const {
                            'DINE_IN',
                            'PICKUP_UNPAID',
                            'DELIVERY',
                          }.contains(selectedType))
                            DropdownMenuItem(
                              value: selectedType,
                              child: Text(order.typeLabel),
                            ),
                        ],
                        onChanged: (v) =>
                            setDialogState(() => selectedType = v!),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: selectedStatus,
                        decoration: const InputDecoration(labelText: 'الحالة'),
                        items: [
                          if (order.source == 'POS') ...const [
                            DropdownMenuItem(value: 'NEW', child: Text('جديد')),
                            DropdownMenuItem(
                              value: 'COMPLETED',
                              child: Text('مكتمل'),
                            ),
                            DropdownMenuItem(
                              value: 'CANCELLED',
                              child: Text('ملغي'),
                            ),
                          ] else ...const [
                            DropdownMenuItem(value: 'NEW', child: Text('جديد')),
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
                          if (!(order.source == 'POS'
                                  ? const ['NEW', 'COMPLETED', 'CANCELLED']
                                  : const [
                                      'NEW',
                                      'ACCEPTED',
                                      'PREPARING',
                                      'READY',
                                      'COMPLETED',
                                      'CANCELLED',
                                    ])
                              .contains(selectedStatus))
                            DropdownMenuItem(
                              value: selectedStatus,
                              child: Text(order.statusLabel),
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
                              initialValue: selectedIsPaid,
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
                              initialValue: selectedPaymentMethod,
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
                                onPressed: () => setDialogState(
                                  () => editableItems.removeAt(idx),
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                      const Divider(height: 24),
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

                    final deliveryFee =
                        double.tryParse(deliveryFeeController.text) ?? 0;
                    final discount =
                        double.tryParse(discountController.text) ?? 0;
                    final tax = double.tryParse(taxController.text) ?? 0;
                    final newSubtotal = editableItems.fold<double>(
                      0,
                      (s, i) =>
                          s + (i['unitPrice'] as num) * (i['quantity'] as int),
                    );
                    final newTotal = newSubtotal + deliveryFee + tax - discount;

                    // ── Cancellation confirmation ──────────────────
                    final isCancelling =
                        (selectedStatus == 'CANCELLED' ||
                            selectedStatus == 'REJECTED') &&
                        order.status != 'CANCELLED' &&
                        order.status != 'REJECTED';

                    if (isCancelling) {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (innerCtx) => Directionality(
                          textDirection: TextDirection.rtl,
                          child: AlertDialog(
                            title: const Row(
                              children: [
                                Icon(
                                  Icons.warning_amber_rounded,
                                  color: Colors.orange,
                                ),
                                SizedBox(width: 8),
                                Flexible(child: Text('تأكيد إلغاء الطلب')),
                              ],
                            ),
                            content: Text(
                              'هل تريد إلغاء الطلب '
                              '${order.displayOrderNumber}؟\n\n'
                              'سيتم خصم ${order.total.toInt()} ج.م من إيرادات الشيفت.\n\n'
                              'لا يمكن التراجع عن هذا الإجراء.',
                            ),
                            actionsAlignment: MainAxisAlignment.spaceBetween,
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(innerCtx, false),
                                child: const Text('رجوع'),
                              ),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.red,
                                ),
                                onPressed: () => Navigator.pop(innerCtx, true),
                                child: const Text(
                                  'تأكيد الإلغاء',
                                  style: TextStyle(color: Colors.white),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                      if (ok != true) return; // stay in dialog
                    } else if ((newTotal - order.total).abs() > 0.5) {
                      // ── Total-change confirmation ────────────────
                      final diff = newTotal - order.total;
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (innerCtx) => Directionality(
                          textDirection: TextDirection.rtl,
                          child: AlertDialog(
                            title: const Text('تغيير في إجمالي الطلب'),
                            content: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      '${order.total.toInt()} ج.م',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    const Text(
                                      'قبل:',
                                      style: TextStyle(color: Colors.grey),
                                    ),
                                  ],
                                ),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      '${newTotal.toInt()} ج.م',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    const Text(
                                      'بعد:',
                                      style: TextStyle(color: Colors.grey),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Center(
                                  child: Text(
                                    '${diff > 0 ? '+' : ''}${diff.toInt()} ج.م '
                                    '${diff > 0 ? 'ستُضاف للإيرادات' : 'ستُخصم من الإيرادات'}',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: diff > 0
                                          ? Colors.green.shade700
                                          : Colors.red.shade700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            actionsAlignment: MainAxisAlignment.spaceBetween,
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(innerCtx, false),
                                child: const Text('رجوع'),
                              ),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.successColor,
                                ),
                                onPressed: () => Navigator.pop(innerCtx, true),
                                child: const Text('حفظ التغييرات'),
                              ),
                            ],
                          ),
                        ),
                      );
                      if (ok != true) return; // stay in dialog
                    }

                    if (!ctx.mounted) return;
                    Navigator.pop(ctx);
                    await _saveOrderEdit(
                      order,
                      selectedType,
                      selectedStatus,
                      selectedIsPaid,
                      selectedPaymentMethod,
                      selectedAreaId,
                      addressController.text,
                      deliveryFee,
                      discount,
                      tax,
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
          builder: (ctx2, innerSetState) => AlertDialog(
            title: const Text('إضافة منتج'),
            content: SizedBox(
              width: 300,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<Product>(
                    initialValue: selectedProduct,
                    decoration: const InputDecoration(labelText: 'المنتج'),
                    items: products
                        .map(
                          (p) =>
                              DropdownMenuItem(value: p, child: Text(p.nameAr)),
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
                      initialValue: selectedSizeId,
                      decoration: const InputDecoration(labelText: 'المقاس'),
                      items: selectedProduct!.sizes
                          .map(
                            (s) => DropdownMenuItem(
                              value: s.id,
                              child: Text(s.nameAr),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => innerSetState(() => selectedSizeId = v),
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
          ),
        ),
      ),
    );

    if (result != null) setDialogState(() => items.add(result));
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
    if (updated == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('فشل تحديث الطلب'),
          backgroundColor: Colors.red,
        ),
      );
    } else {
      _loadData();
    }
  }

  // ─── Print ────────────────────────────────────────────────────

  Future<void> _showPrintDialog(Order order) async {
    if (!mounted) return;
    final type = await showDialog<String>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: SimpleDialog(
          title: const Text('اختر نوع الطباعة'),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, 'kitchen'),
              child: const Row(
                children: [
                  Icon(Icons.restaurant, size: 18),
                  SizedBox(width: 8),
                  Text('طبخ'),
                ],
              ),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, 'invoice'),
              child: const Row(
                children: [
                  Icon(Icons.receipt_long, size: 18),
                  SizedBox(width: 8),
                  Text('فاتورة'),
                ],
              ),
            ),
            if (order.type == 'DELIVERY')
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, 'delivery'),
                child: const Row(
                  children: [
                    Icon(Icons.delivery_dining, size: 18),
                    SizedBox(width: 8),
                    Text('توصيل'),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
    if (type == null || !mounted) return;
    await _executePrint(order, type);
  }

  Future<void> _executePrint(Order order, String type) async {
    try {
      final printService = context.read<PrintService>();
      switch (type) {
        case 'kitchen':
          await printService.printKitchenReceiptFromOrder(order);
        case 'invoice':
          await printService.printCustomerInvoice(order);
        case 'delivery':
          if (order.type == 'DELIVERY') {
            await printService.printDeliveryReceiptFromOrder(order, copies: 2);
          }
      }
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

  // ─── Action Logs ─────────────────────────────────────────────

  Future<void> _showActionLogsDialog(Order order) async {
    if (!mounted) return;
    final api = context.read<RestaurantApiService>();

    // Open the dialog immediately — fetch logs in background inside the dialog
    await showDialog(
      context: context,
      builder: (ctx) => _ActionLogsDialog(order: order, api: api),
    );
  }

  // ─── Helpers ─────────────────────────────────────────────────

  Widget _buildCashierAttribution(Order order) {
    final rows = <Widget>[];

    void addRow(IconData icon, String label, String? value, {Color? color}) {
      if (value == null || value.isEmpty) return;
      rows.add(
        Padding(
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
                  style: TextStyle(
                    fontSize: 12,
                    color: color ?? Colors.grey[800],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final createdBy = order.createdByName ?? order.cashierName;
    addRow(
      Icons.person_add_outlined,
      'أنشأه',
      createdBy,
      color: Colors.blueGrey[600],
    );

    if (order.source == 'WEB') {
      if (order.status != 'REJECTED' && order.acceptedByName != null) {
        addRow(
          Icons.check_circle_outline,
          'قبله',
          order.acceptedByName,
          color: Colors.green[700],
        );
      }
      if (order.status == 'REJECTED' || order.status == 'CANCELLED') {
        addRow(
          Icons.cancel_outlined,
          'رفضه',
          order.rejectedByName ?? order.cashierName,
          color: Colors.red[700],
        );
        if (order.rejectionReason != null) {
          addRow(
            Icons.info_outline,
            'السبب',
            order.rejectionReason,
            color: Colors.red[600],
          );
        }
      }
    }

    if (order.isPaid && order.paidByName != null) {
      addRow(
        Icons.payments_outlined,
        'استلم الدفع',
        order.paidByName,
        color: Colors.green[700],
      );
    }

    if (order.handedToDriverByName != null) {
      addRow(
        Icons.delivery_dining,
        'سلّمه للسواق',
        order.handedToDriverByName,
        color: Colors.orange[700],
      );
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
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Colors.blue[700],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ...rows,
        ],
      ),
    );
  }

  Widget _sectionCard({
    required IconData icon,
    required String title,
    required List<Widget> children,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.grey.withAlpha(10),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey.withAlpha(30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: Colors.grey[600]),
              const SizedBox(width: 6),
              Text(
                title,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: Colors.grey[700],
                ),
              ),
            ],
          ),
          const Divider(height: 10),
          ...children,
        ],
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

  String _paymentMethodLabel(String method) {
    switch (method) {
      case 'CASH':
        return 'كاش';
      case 'CARD':
        return 'بطاقة';
      case 'ONLINE':
        return 'أونلاين';
      default:
        return method;
    }
  }

  Color _getStatusColor(String status) {
    switch (status.toUpperCase()) {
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
      case 'REJECTED':
        return AppTheme.errorColor;
      default:
        return Colors.grey;
    }
  }
}

// ─── Action Logs Dialog ───────────────────────────────────────────────────────

class _ActionLogsDialog extends StatefulWidget {
  final Order order;
  final RestaurantApiService api;
  const _ActionLogsDialog({required this.order, required this.api});

  @override
  State<_ActionLogsDialog> createState() => _ActionLogsDialogState();
}

class _ActionLogsDialogState extends State<_ActionLogsDialog> {
  List<OrderActionLog>? _logs;

  @override
  void initState() {
    super.initState();
    _fetchLogs();
  }

  Future<void> _fetchLogs() async {
    try {
      final logs = await widget.api.getOrderActionLogs(widget.order.id);
      if (mounted) setState(() => _logs = logs);
    } catch (_) {
      if (mounted) setState(() => _logs = []);
    }
  }

  Widget _actionIcon(String action) {
    switch (action) {
      case 'created':
        return const Icon(
          Icons.add_circle_outline,
          color: Colors.blue,
          size: 20,
        );
      case 'accepted':
        return const Icon(
          Icons.check_circle_outline,
          color: Colors.green,
          size: 20,
        );
      case 'rejected':
        return const Icon(Icons.cancel_outlined, color: Colors.red, size: 20);
      case 'paid':
        return const Icon(
          Icons.payments_outlined,
          color: Colors.green,
          size: 20,
        );
      case 'handed_to_driver':
        return const Icon(
          Icons.delivery_dining,
          color: Colors.orange,
          size: 20,
        );
      case 'completed':
        return const Icon(Icons.done_all, color: Colors.grey, size: 20);
      default:
        return const Icon(Icons.info_outline, color: Colors.grey, size: 20);
    }
  }

  @override
  Widget build(BuildContext context) {
    final logs = _logs;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        title: Text('سجل إجراءات الطلب ${widget.order.displayOrderNumber}'),
        content: SizedBox(
          width: 480,
          child: logs == null
              ? const SizedBox(
                  height: 80,
                  child: Center(child: CircularProgressIndicator()),
                )
              : logs.isEmpty
              ? const Center(child: Text('لا توجد سجلات'))
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: logs.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final log = logs[i];
                    return ListTile(
                      dense: true,
                      leading: _actionIcon(log.action),
                      title: Text(
                        log.actionLabel,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      subtitle: log.cashierName != null
                          ? Text(
                              'بواسطة: ${log.cashierName}',
                              style: const TextStyle(fontSize: 12),
                            )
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
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إغلاق'),
          ),
        ],
      ),
    );
  }
}

// ─── Small Widgets ────────────────────────────────────────────────────────────

class _ShiftStat extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _ShiftStat({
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
          value,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.bold,
            fontSize: 13,
          ),
        ),
        const SizedBox(width: 3),
        Text(
          label,
          style: TextStyle(color: Colors.grey.shade500, fontSize: 11),
        ),
      ],
    );
  }
}

class _TypeBadge extends StatelessWidget {
  final String type;
  const _TypeBadge(this.type);

  @override
  Widget build(BuildContext context) {
    final t = type.toUpperCase();
    final (label, color) = switch (t) {
      'DELIVERY' => ('توصيل', Colors.blue),
      'PICKUP' || 'PICKUP_UNPAID' => ('استلام', Colors.orange),
      'DINE_IN' => ('صالة', Colors.purple),
      'WEB' => ('ويب', Colors.teal),
      _ => (type, Colors.grey),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withAlpha(26),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final String status;
  final String label;
  const _StatusBadge(this.status, this.label);

  @override
  Widget build(BuildContext context) {
    final color = switch (status.toUpperCase()) {
      'COMPLETED' => Colors.green.shade600,
      'CANCELLED' || 'REJECTED' => Colors.red.shade600,
      'ACCEPTED' => Colors.teal.shade600,
      'PREPARING' => Colors.orange.shade600,
      'READY' => Colors.blue.shade600,
      'NEW' => Colors.indigo.shade400,
      _ => Colors.grey.shade500,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        border: Border.all(color: color.withAlpha(180)),
        borderRadius: BorderRadius.circular(6),
        color: color.withAlpha(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:restaurant_system/services/local_auth_service.dart';
import 'package:quickserve_shared/utils/log.dart';

class DeliveryScreen extends StatefulWidget {
  const DeliveryScreen({super.key});

  @override
  State<DeliveryScreen> createState() => _DeliveryScreenState();
}

class _DeliveryScreenState extends State<DeliveryScreen> {
  List<Map<String, dynamic>> _drivers = [];
  List<Map<String, dynamic>> _deliveryOrders = [];
  // orderId → list of {product_name, quantity}
  Map<String, List<Map<String, dynamic>>> _itemsByOrderId = {};
  bool _loading = true;
  final Set<String> _expandedDrivers = {};

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    try {
      final db = await OfflineDatabaseService.database;
      final restaurantId = LocalAuthService.currentBranchId ?? '';

      // ── Active drivers ─────────────────────────────────────────────────────
      final drivers = await db.query(
        'driver',
        where: 'restaurant_id = ? AND is_active = 1',
        whereArgs: [restaurantId],
        orderBy: 'name ASC',
      );

      // ── Delivery orders (non-cancelled, non-rejected) ──────────────────────
      final orders = await db.rawQuery(
        '''
        SELECT o.id, o.order_number, o.simple_order_number,
               o.customer_name, o.customer_phone,
               o.driver_id, o.total, o.is_paid,
               o.status, o.delivery_address, o.last_modified,
               a.name AS area_name
        FROM "order" o
        LEFT JOIN area a ON a.id = o.area_id
        WHERE o.restaurant_id = ?
          AND UPPER(o.type) = 'DELIVERY'
          AND o.deleted = 0
          AND UPPER(o.status) NOT IN ('CANCELLED', 'REJECTED')
        ORDER BY o.last_modified DESC
        LIMIT 300
      ''',
        [restaurantId],
      );

      // ── Batch-load order items (for product summary) ───────────────────────
      final Map<String, List<Map<String, dynamic>>> itemsMap = {};
      if (orders.isNotEmpty) {
        final ids = orders.map((o) => o['id'] as String).toList();
        final placeholders = List.filled(ids.length, '?').join(',');
        final itemRows = await db.rawQuery(
          'SELECT order_id, product_name, quantity '
          'FROM order_item WHERE order_id IN ($placeholders)',
          ids,
        );
        for (final row in itemRows) {
          final oid = row['order_id'] as String;
          itemsMap
              .putIfAbsent(oid, () => [])
              .add(Map<String, dynamic>.from(row));
        }
      }

      if (!mounted) return;
      setState(() {
        _drivers = drivers.map((d) => Map<String, dynamic>.from(d)).toList();
        _deliveryOrders = orders
            .map((o) => Map<String, dynamic>.from(o))
            .toList();
        _itemsByOrderId = itemsMap;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      Log.e('Delivery', 'DeliveryScreen load error: $e');
    }
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  List<Map<String, dynamic>> _ordersForDriver(String driverId) =>
      _deliveryOrders.where((o) => o['driver_id'] == driverId).toList();

  List<Map<String, dynamic>> get _unassignedOrders => _deliveryOrders
      .where(
        (o) => o['driver_id'] == null || (o['driver_id'] as String).isEmpty,
      )
      .toList();

  bool _isCompleted(Map<String, dynamic> order) {
    final s = (order['status'] as String? ?? '').toUpperCase();
    return s == 'COMPLETED';
  }

  List<Map<String, dynamic>> _getItems(String orderId) =>
      _itemsByOrderId[orderId] ?? [];

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: Directionality(
        textDirection: TextDirection.rtl,
        child: Column(
          children: [
            _buildHeader(),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: Colors.orange),
                    )
                  : RefreshIndicator(
                      onRefresh: _loadData,
                      color: Colors.orange,
                      child: _buildContent(),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Header ────────────────────────────────────────────────────────────────

  Widget _buildHeader() {
    final activeOrders = _deliveryOrders.where((o) => !_isCompleted(o)).length;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: const BoxDecoration(
        color: Color(0xFF1E293B),
        border: Border(bottom: BorderSide(color: Color(0xFF334155))),
      ),
      child: Row(
        children: [
          // Close button
          IconButton(
            icon: const Icon(Icons.close, color: Colors.white70),
            onPressed: () => Navigator.of(context).pop(),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
          const SizedBox(width: 8),
          // Refresh
          IconButton(
            icon: const Icon(Icons.refresh, color: Colors.white70),
            onPressed: _loadData,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
          const Spacer(),
          // Stats chips
          _statChip('$activeOrders', 'طلب نشط', Colors.orange),
          const SizedBox(width: 8),
          _statChip('${_drivers.length}', 'سائق', Colors.blue),
          const SizedBox(width: 12),
          // Title
          const Text(
            'التوصيل',
            style: TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(width: 8),
          const Icon(Icons.delivery_dining, color: Colors.orange, size: 24),
        ],
      ),
    );
  }

  Widget _statChip(String value, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withAlpha(25),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withAlpha(76), width: 0.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(color: color.withAlpha(204), fontSize: 11),
          ),
          const SizedBox(width: 4),
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  // ── Content ───────────────────────────────────────────────────────────────

  Widget _buildContent() {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        // Unassigned orders section
        if (_unassignedOrders.isNotEmpty) ...[
          _buildSectionHeader(
            'طلبات بدون سائق',
            '${_unassignedOrders.length}',
            Colors.red,
          ),
          const SizedBox(height: 6),
          ..._unassignedOrders.map((o) => _buildOrderCard(o)),
          const SizedBox(height: 16),
        ],

        // Drivers section
        _buildSectionHeader('السائقين', '${_drivers.length}', Colors.blue),
        const SizedBox(height: 6),

        if (_drivers.isEmpty)
          _buildEmptyDrivers()
        else
          ..._drivers.map(_buildDriverRow),

        const SizedBox(height: 16),
      ],
    );
  }

  Widget _buildSectionHeader(String title, String count, Color color) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: color.withAlpha(38),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            count,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  // ── Driver Row (Expandable) ───────────────────────────────────────────────

  Widget _buildDriverRow(Map<String, dynamic> driver) {
    final driverId = driver['id'] as String;
    final name = driver['name'] as String? ?? '—';
    final phone = driver['phone'] as String? ?? '—';
    final orders = _ordersForDriver(driverId);
    final active = orders.where((o) => !_isCompleted(o)).toList();
    final completed = orders.where((o) => _isCompleted(o)).toList();
    final isExpanded = _expandedDrivers.contains(driverId);
    final isBusy = active.isNotEmpty;

    final totalAmount = active.fold<double>(
      0,
      (s, o) => s + ((o['total'] as num?) ?? 0),
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isBusy ? Colors.orange.withAlpha(76) : Colors.transparent,
          width: 1,
        ),
      ),
      child: Column(
        children: [
          // ── Driver header row ──────────────────────────────────────────────
          InkWell(
            onTap: orders.isEmpty
                ? null
                : () => setState(() {
                    if (isExpanded) {
                      _expandedDrivers.remove(driverId);
                    } else {
                      _expandedDrivers.add(driverId);
                    }
                  }),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  // Expand arrow
                  if (orders.isNotEmpty)
                    Icon(
                      isExpanded
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                      color: Colors.grey.shade400,
                      size: 18,
                    )
                  else
                    const SizedBox(width: 18),

                  const SizedBox(width: 8),

                  // Active orders badge
                  if (active.isNotEmpty) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.orange.withAlpha(38),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${active.length} طلب',
                        style: TextStyle(
                          color: Colors.orange.shade400,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],

                  // Total amount
                  if (totalAmount > 0)
                    Text(
                      '${totalAmount.toInt()} ج.م',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),

                  const Spacer(),

                  // Status badge
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: isBusy
                          ? Colors.orange.withAlpha(25)
                          : Colors.green.withAlpha(25),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: isBusy
                            ? Colors.orange.withAlpha(102)
                            : Colors.green.withAlpha(102),
                        width: 0.5,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          isBusy ? 'مشغول' : 'متاح',
                          style: TextStyle(
                            color: isBusy
                                ? Colors.orange.shade400
                                : Colors.green.shade400,
                            fontSize: 10,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: isBusy ? Colors.orange : Colors.green,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(width: 10),

                  // Driver name + phone
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      if (phone != '—')
                        Text(
                          phone,
                          style: TextStyle(
                            color: Colors.grey.shade400,
                            fontSize: 11,
                          ),
                        ),
                    ],
                  ),

                  const SizedBox(width: 10),

                  // Avatar
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: isBusy
                        ? Colors.orange.withAlpha(51)
                        : Colors.blue.withAlpha(51),
                    child: Text(
                      name.isNotEmpty ? name[0] : '?',
                      style: TextStyle(
                        color: isBusy ? Colors.orange : Colors.blue,
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // ── Expanded orders ────────────────────────────────────────────────
          if (isExpanded && orders.isNotEmpty) ...[
            Divider(color: Colors.white.withAlpha(15), height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (active.isNotEmpty) ...[
                    Text(
                      'طلبات جارية',
                      style: TextStyle(
                        color: Colors.orange.shade400,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                      textAlign: TextAlign.right,
                    ),
                    const SizedBox(height: 6),
                    ...active.map((o) => _buildOrderCard(o, compact: true)),
                  ],
                  if (completed.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      'مكتملة (${completed.length})',
                      style: TextStyle(
                        color: Colors.green.shade400,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                      textAlign: TextAlign.right,
                    ),
                    const SizedBox(height: 6),
                    ...completed.map((o) => _buildOrderCard(o, compact: true)),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── Order Card ────────────────────────────────────────────────────────────

  Widget _buildOrderCard(Map<String, dynamic> order, {bool compact = false}) {
    final orderId = order['id'] as String? ?? '';
    final orderNum =
        (order['simple_order_number'] as String?)?.isNotEmpty == true
        ? order['simple_order_number'] as String
        : (order['order_number'] as String? ?? '#');
    final customerName =
        order['customer_name'] as String? ??
        order['customer_phone'] as String? ??
        'عميل';
    final total = (order['total'] as num?)?.toDouble() ?? 0;
    final status = (order['status'] as String? ?? '').toLowerCase();
    final areaName = order['area_name'] as String? ?? '';

    // Product summary from pre-loaded items
    final items = _getItems(orderId);
    final productsSummary = items
        .take(2)
        .map((i) => '${i['product_name']} ×${i['quantity']}')
        .join('، ');

    // Status styling
    final Color statusColor;
    final String statusLabel;
    final IconData statusIcon;

    if (status == 'completed') {
      statusColor = Colors.green;
      statusLabel = 'مكتمل';
      statusIcon = Icons.check_circle_outline;
    } else if (status == 'handed_to_driver' || status == 'out_for_delivery') {
      statusColor = Colors.blue;
      statusLabel = 'في الطريق';
      statusIcon = Icons.delivery_dining;
    } else if (status == 'accepted' || status == 'preparing') {
      statusColor = Colors.orange;
      statusLabel = 'قيد التحضير';
      statusIcon = Icons.restaurant;
    } else if (status == 'pending') {
      statusColor = Colors.amber;
      statusLabel = 'قيد الانتظار';
      statusIcon = Icons.hourglass_top_outlined;
    } else {
      statusColor = Colors.grey;
      statusLabel = status.isNotEmpty ? status : 'غير معروف';
      statusIcon = Icons.circle_outlined;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: EdgeInsets.all(compact ? 8 : 12),
      decoration: BoxDecoration(
        color: compact ? Colors.black.withAlpha(51) : const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: statusColor.withAlpha(51), width: 0.5),
      ),
      child: Row(
        children: [
          // Status icon
          Icon(statusIcon, color: statusColor, size: compact ? 16 : 18),
          const SizedBox(width: 8),

          // Total
          Text(
            '${total.toInt()} ج.م',
            style: TextStyle(
              color: statusColor,
              fontWeight: FontWeight.bold,
              fontSize: compact ? 12 : 13,
            ),
          ),

          const Spacer(),

          // Order info (RTL: customer right, status left)
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    // Status badge
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: statusColor.withAlpha(25),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        statusLabel,
                        style: TextStyle(color: statusColor, fontSize: 9),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '$customerName  $orderNum',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
                if (productsSummary.isNotEmpty)
                  Text(
                    productsSummary +
                        (items.length > 2 ? ' +${items.length - 2}' : ''),
                    style: TextStyle(color: Colors.grey.shade400, fontSize: 10),
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                if (areaName.isNotEmpty)
                  Text(
                    '📍 $areaName',
                    style: TextStyle(color: Colors.blue.shade300, fontSize: 10),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Empty State ───────────────────────────────────────────────────────────

  Widget _buildEmptyDrivers() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          children: [
            Icon(Icons.delivery_dining, color: Colors.grey.shade600, size: 48),
            const SizedBox(height: 12),
            Text(
              'لا يوجد سائقين مضافين',
              style: TextStyle(color: Colors.grey.shade500, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}

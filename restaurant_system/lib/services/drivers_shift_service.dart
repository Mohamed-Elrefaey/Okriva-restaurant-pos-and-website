import 'package:quickserve_shared/services/offline_database_service.dart';
import 'shift_service.dart';

class DriversShiftService {
  /// All drivers who had assigned delivery orders in the current/last shift.
  static Future<List<DriverShiftSummary>> getDriversInShift(
    String branchId,
  ) async {
    if (branchId.isEmpty) return [];
    final shiftRange = await ShiftService.getDisplayShiftRange(branchId);
    if (shiftRange == null) return [];

    final db = await OfflineDatabaseService.database;
    final startMs = shiftRange.start.millisecondsSinceEpoch;
    final endMs = shiftRange.isActive
        ? DateTime.now().millisecondsSinceEpoch
        : shiftRange.end.millisecondsSinceEpoch;

    final rows = await db.rawQuery(
      '''
      SELECT
        o.id,
        o.order_number,
        o.simple_order_number,
        o.customer_name,
        o.total,
        o.is_paid,
        o.status,
        o.last_modified,
        o.driver_id,
        d.name AS driver_name
      FROM "order" o
      LEFT JOIN driver d ON d.id = o.driver_id
      WHERE o.restaurant_id = ?
        AND o.type = 'DELIVERY'
        AND o.driver_id IS NOT NULL
        AND o.deleted = 0
        AND o.last_modified >= ?
        AND o.last_modified <= ?
        AND o.status NOT IN ('CANCELLED', 'REJECTED')
      ORDER BY o.last_modified ASC
    ''',
      [branchId, startMs, endMs],
    );

    if (rows.isEmpty) return [];

    final Map<String, DriverShiftSummary> map = {};
    for (final row in rows) {
      final driverId = row['driver_id'] as String;
      final driverName = row['driver_name'] as String? ?? 'سائق غير محدد';
      final isPaid = (row['is_paid'] as int? ?? 0) == 1;
      final total = (row['total'] as num? ?? 0).toDouble();
      final orderNumber =
          (row['simple_order_number'] as String?)?.isNotEmpty == true
          ? row['simple_order_number'] as String
          : (row['order_number'] as String? ?? '');
      final createdMs = row['last_modified'] as int? ?? 0;

      map.putIfAbsent(
        driverId,
        () => DriverShiftSummary(
          driverId: driverId,
          driverName: driverName,
          orders: [],
        ),
      );

      map[driverId]!.orders.add(
        DriverOrder(
          orderId: row['id'] as String,
          orderNumber: orderNumber,
          customerName: row['customer_name'] as String? ?? '',
          total: total,
          isPaid: isPaid,
          createdAt: DateTime.fromMillisecondsSinceEpoch(createdMs),
        ),
      );
    }

    return map.values.toList()
      ..sort((a, b) => b.unpaidCount.compareTo(a.unpaidCount));
  }

  /// Number of unpaid delivery orders in the current/last shift (for badge).
  static Future<int> getUnpaidDeliveryCount(String branchId) async {
    final drivers = await getDriversInShift(branchId);
    return drivers.fold<int>(0, (sum, d) => sum + d.unpaidCount);
  }
}

// ── Models ────────────────────────────────────────────────────────────────────

class DriverShiftSummary {
  final String driverId;
  final String driverName;
  final List<DriverOrder> orders;

  DriverShiftSummary({
    required this.driverId,
    required this.driverName,
    required this.orders,
  });

  int get totalOrders => orders.length;
  int get paidCount => orders.where((o) => o.isPaid).length;
  int get unpaidCount => orders.where((o) => !o.isPaid).length;
  double get totalRevenue => orders.fold(0.0, (s, o) => s + o.total);
  double get paidRevenue =>
      orders.where((o) => o.isPaid).fold(0.0, (s, o) => s + o.total);
  double get unpaidRevenue =>
      orders.where((o) => !o.isPaid).fold(0.0, (s, o) => s + o.total);
}

class DriverOrder {
  final String orderId;
  final String orderNumber;
  final String customerName;
  final double total;
  final bool isPaid;
  final DateTime createdAt;

  const DriverOrder({
    required this.orderId,
    required this.orderNumber,
    required this.customerName,
    required this.total,
    required this.isPaid,
    required this.createdAt,
  });
}

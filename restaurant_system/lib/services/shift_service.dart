import 'package:uuid/uuid.dart';
import 'local_database.dart';
import 'sync/sync_push_service.dart';

class ShiftRange {
  final String? shiftId;
  final DateTime start;
  final DateTime end;
  final bool isActive;
  const ShiftRange({this.shiftId, required this.start, required this.end, required this.isActive});
}

class ShiftService {
  static Future<Map<String, dynamic>?> getActiveShift(String branchId) =>
      LocalDatabase.getActiveShift(branchId);

  static Future<Map<String, dynamic>?> getLastEndedShift(String branchId) =>
      LocalDatabase.getLastEndedShift(branchId);

  /// Returns the date range to use for the All Orders screen.
  /// Active shift → [started_at, now]. Last ended shift → its full range. No shift → null.
  /// Returns the next sequential order number for the current shift.
  /// POS orders get '#N', web orders get '*N'. Resets to 1 on each new shift.
  /// Falls back to legacy per-branch counters when no shift is active.
  static Future<String> getNextOrderNumber(String branchId, {bool isWeb = false}) async {
    final shift = await getActiveShift(branchId);
    if (shift != null) {
      return LocalDatabase.getNextShiftOrderNumber(shift['id'] as String, isWeb: isWeb);
    }
    // No active shift — fall back to legacy counters with prefix
    if (isWeb) {
      final legacy = await LocalDatabase.getNextWebOrderNumber(branchId);
      return '*${legacy.replaceAll('WEB-', '')}';
    }
    final legacy = await LocalDatabase.getNextLocalOrderNumber(branchId);
    return '#$legacy';
  }

  static Future<ShiftRange?> getDisplayShiftRange(String branchId) async {
    final active = await getActiveShift(branchId);
    if (active != null) {
      return ShiftRange(
        shiftId: active['id'] as String?,
        start: DateTime.fromMillisecondsSinceEpoch(active['started_at'] as int),
        end: DateTime.now(),
        isActive: true,
      );
    }
    final last = await getLastEndedShift(branchId);
    if (last != null) {
      return ShiftRange(
        shiftId: last['id'] as String?,
        start: DateTime.fromMillisecondsSinceEpoch(last['started_at'] as int),
        end: DateTime.fromMillisecondsSinceEpoch(last['ended_at'] as int),
        isActive: false,
      );
    }
    return null;
  }

  static Future<Map<String, dynamic>?> getShiftById(String id) =>
      LocalDatabase.getShiftById(id);

  static Future<Map<String, dynamic>> startShift({
    required String cashierId,
    required String cashierName,
    required String branchId,
  }) async {
    final id  = const Uuid().v4();
    final now = DateTime.now();

    // Count shifts that started TODAY for this branch to get the sequence number
    final db       = await LocalDatabase.database;
    final dayStart = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
    final dayEnd   = DateTime(now.year, now.month, now.day, 23, 59, 59).millisecondsSinceEpoch;
    final rows     = await db.rawQuery('''
      SELECT COUNT(*) as count FROM cashier_shifts
      WHERE branch_id = ? AND started_at >= ? AND started_at <= ?
    ''', [branchId, dayStart, dayEnd]);
    final todayCount  = (rows.first['count'] as int?) ?? 0;
    final shiftNumber = todayCount + 1;
    final d = now.day.toString().padLeft(2, '0');
    final m = now.month.toString().padLeft(2, '0');
    final y = now.year.toString();
    final shiftName = 'شيفت$shiftNumber $d/$m/$y';

    await LocalDatabase.startShift(
      id:           id,
      cashierId:    cashierId,
      cashierName:  cashierName,
      branchId:     branchId,
      shiftName:    shiftName,
    );
    final shift = await LocalDatabase.getShiftById(id);
    return shift!;
  }

  static Future<void> deleteShiftWithOrders(String shiftId) =>
      LocalDatabase.deleteShiftWithOrders(shiftId);

  static Future<Map<String, dynamic>> endShift({
    required String id,
    required String reason,
  }) async {
    await LocalDatabase.endShift(id: id, reason: reason);
    final shift = await LocalDatabase.getShiftById(id);
    // Push the ended shift (and its orders) to the server buffer.
    SyncPushService.triggerAfterShift();
    return shift!;
  }

  /// Returns data needed for the shift report.
  static Future<ShiftReportData> getShiftReport(Map<String, dynamic> shift) async {
    final branchId    = shift['branch_id'] as String;
    final startedAtMs = shift['started_at'] as int;
    final endedAtMs   = shift['ended_at'] as int?;

    final orders   = await LocalDatabase.getOrdersInShiftRange(
      branchId:    branchId,
      startedAtMs: startedAtMs,
      endedAtMs:   endedAtMs,
      shiftId:     shift['id'] as String?,
    );
    final expenses = await LocalDatabase.getExpensesInShiftRange(
      branchId:    branchId,
      startedAtMs: startedAtMs,
      endedAtMs:   endedAtMs,
      shiftId:     shift['id'] as String?,
    );

    final orderIds = orders.map((o) => o['id'] as String).toList();
    final itemRows = await LocalDatabase.getItemsForOrders(orderIds);

    return ShiftReportData(shift: shift, orders: orders, expenses: expenses, itemRows: itemRows);
  }
}

class ShiftReportData {
  final Map<String, dynamic>        shift;
  final List<Map<String, dynamic>>  orders;
  final List<Map<String, dynamic>>  expenses;
  final List<Map<String, dynamic>>  itemRows;

  const ShiftReportData({
    required this.shift,
    required this.orders,
    required this.expenses,
    required this.itemRows,
  });

  int get orderCount => orders.length;

  double get totalRevenue => orders.fold<double>(
    0.0,
    (sum, o) {
      final isPaid   = (o['is_paid'] as int?) == 1;
      final status   = o['status'] as String? ?? '';
      if (['CANCELLED', 'REJECTED'].contains(status)) return sum;
      if (!isPaid) return sum;
      return sum + (o['total'] as num? ?? 0).toDouble();
    },
  );

  double get totalExpenses => expenses.fold<double>(
    0.0,
    (sum, e) => sum + (e['amount'] as num).toDouble(),
  );

  double get netProfit => totalRevenue - totalExpenses;

  /// Product name → total quantity sold during the shift.
  List<Map<String, dynamic>> get topProducts => itemRows;
}

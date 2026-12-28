import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'local_database.dart';
import 'package:quickserve_shared/utils/log.dart';

class ShiftRange {
  final String? shiftId;
  final DateTime start;
  final DateTime end;
  final bool isActive;
  const ShiftRange({
    this.shiftId,
    required this.start,
    required this.end,
    required this.isActive,
  });
}

class ShiftService extends ChangeNotifier {
  static final ShiftService _instance = ShiftService._();
  ShiftService._();
  factory ShiftService() => _instance;

  static bool _hasActiveShift = false;

  static bool isShiftActiveSync() => _hasActiveShift;

  static void _notifyShiftChanged() {
    _instance.notifyListeners();
  }

  static void updateSyncStatus(bool active) {
    if (_hasActiveShift != active) {
      _hasActiveShift = active;
      _notifyShiftChanged();
    }
  }

  /// Force all [ShiftService] listeners to re-evaluate their state.
  /// Used after hot reload or when the cached value may already be correct
  /// but downstream widgets (PosLayout, ShiftButton) need to re-sync.
  static void broadcastState() {
    _notifyShiftChanged();
  }

  /// Initialize shift state cache from the database at app startup.
  /// Queries for any active shift across all branches and updates the
  /// synchronous cache so [isShiftActiveSync] returns a meaningful value
  /// before any widget is built.
  static Future<void> init() async {
    try {
      final db = await LocalDatabase.database;
      final rows = await db.query(
        'cashier_shifts',
        where: 'ended_at IS NULL',
        limit: 1,
      );
      _hasActiveShift = rows.isNotEmpty;
    } catch (e) {
      Log.e('Shift', 'ShiftService.init error: $e');
      _hasActiveShift = false;
    }
  }

  static Future<Map<String, dynamic>?> getActiveShift(String branchId) async {
    final shift = await LocalDatabase.getActiveShift(branchId);
    final active = shift != null;
    if (_hasActiveShift != active) {
      _hasActiveShift = active;
      _notifyShiftChanged();
    }
    return shift;
  }

  static Future<Map<String, dynamic>?> getLastEndedShift(String branchId) =>
      LocalDatabase.getLastEndedShift(branchId);

  static Future<String> getNextOrderNumber(
    String branchId, {
    bool isWeb = false,
  }) async {
    final shift = await getActiveShift(branchId);
    if (shift != null) {
      return LocalDatabase.getNextShiftOrderNumber(
        shift['id'] as String,
        isWeb: isWeb,
      );
    }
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

  /// Returns the currently active shift for [branchId], or null if none.
  static Future<Map<String, dynamic>?> getCurrentShift(String branchId) =>
      getActiveShift(branchId);

  static Future<Map<String, dynamic>> startShift({
    required String cashierId,
    required String cashierName,
    required String branchId,
  }) async {
    // If an active shift already exists for this branch, return it instead
    // of creating a new one.  This preserves the shift across user sessions
    // (logouts, user switches, app restarts) and prevents a second active
    // shift from accumulating when the UI temporarily shows "no shift".
    final existing = await getActiveShift(branchId);
    if (existing != null) {
      _hasActiveShift = true;
      _notifyShiftChanged();
      return existing;
    }

    // Close any orphaned open shifts for this branch (e.g. from a crash during
    // closure, or a previous session that never properly ended).
    try {
      final db = await LocalDatabase.database;
      await db.update(
        'cashier_shifts',
        {
          'ended_at': DateTime.now().millisecondsSinceEpoch,
          'end_reason': 'تم الإغلاق تلقائياً',
        },
        where: 'branch_id = ? AND ended_at IS NULL',
        whereArgs: [branchId],
      );
    } catch (e) {
      Log.w('Shift', 'getDisplayShiftRange failed', e);
    }

    final id = const Uuid().v4();
    final now = DateTime.now();

    final db = await LocalDatabase.database;
    final dayStart = DateTime(
      now.year,
      now.month,
      now.day,
    ).millisecondsSinceEpoch;
    final dayEnd = DateTime(
      now.year,
      now.month,
      now.day,
      23,
      59,
      59,
    ).millisecondsSinceEpoch;
    final rows = await db.rawQuery(
      '''
      SELECT COUNT(*) as count FROM cashier_shifts
      WHERE branch_id = ? AND started_at >= ? AND started_at <= ?
    ''',
      [branchId, dayStart, dayEnd],
    );
    final todayCount = (rows.first['count'] as int?) ?? 0;
    final shiftNumber = todayCount + 1;
    final d = now.day.toString().padLeft(2, '0');
    final m = now.month.toString().padLeft(2, '0');
    final y = now.year.toString();
    final shiftName = 'شيفت$shiftNumber $d/$m/$y';

    await LocalDatabase.startShift(
      id: id,
      cashierId: cashierId,
      cashierName: cashierName,
      branchId: branchId,
      shiftName: shiftName,
    );
    final shift = await LocalDatabase.getShiftById(id);
    _hasActiveShift = true;
    _notifyShiftChanged();
    return shift!;
  }

  static Future<void> deleteShiftWithOrders(String shiftId) =>
      LocalDatabase.deleteShiftWithOrders(shiftId);

  /// Archives a shift (marks as closed, preserves orders).
  static Future<void> archiveShift(String shiftId, {String? reason}) =>
      LocalDatabase.archiveShift(shiftId, reason: reason);

  static Future<Map<String, dynamic>> endShift({
    required String id,
    required String reason,
  }) async {
    await LocalDatabase.endShift(id: id, reason: reason);
    final shift = await LocalDatabase.getShiftById(id);
    _hasActiveShift = false;
    _notifyShiftChanged();
    return shift!;
  }

  static Future<ShiftReportData> getShiftReport(
    Map<String, dynamic> shift,
  ) async {
    final branchId = shift['branch_id'] as String;
    final startedAtMs = shift['started_at'] as int;
    final endedAtMs = shift['ended_at'] as int?;

    final orders = await LocalDatabase.getOrdersInShiftRange(
      branchId: branchId,
      startedAtMs: startedAtMs,
      endedAtMs: endedAtMs,
      shiftId: shift['id'] as String?,
    );
    final expenses = await LocalDatabase.getExpensesInShiftRange(
      branchId: branchId,
      startedAtMs: startedAtMs,
      endedAtMs: endedAtMs,
      shiftId: shift['id'] as String?,
    );

    final orderIds = orders.map((o) => o['id'] as String).toList();
    final itemRows = await LocalDatabase.getItemsForOrders(orderIds);

    return ShiftReportData(
      shift: shift,
      orders: orders,
      expenses: expenses,
      itemRows: itemRows,
    );
  }
}

class ShiftReportData {
  final Map<String, dynamic> shift;
  final List<Map<String, dynamic>> orders;
  final List<Map<String, dynamic>> expenses;
  final List<Map<String, dynamic>> itemRows;

  const ShiftReportData({
    required this.shift,
    required this.orders,
    required this.expenses,
    required this.itemRows,
  });

  int get orderCount => orders.length;

  double get totalRevenue => orders.fold<double>(0.0, (sum, o) {
    final isPaid = (o['is_paid'] as int?) == 1;
    final status = o['status'] as String? ?? '';
    if (['CANCELLED', 'REJECTED'].contains(status)) return sum;
    if (!isPaid) return sum;
    return sum + (o['total'] as num? ?? 0).toDouble();
  });

  double get totalExpenses => expenses.fold<double>(
    0.0,
    (sum, e) => sum + (e['amount'] as num).toDouble(),
  );

  double get netProfit => totalRevenue - totalExpenses;

  List<Map<String, dynamic>> get topProducts => itemRows;
}

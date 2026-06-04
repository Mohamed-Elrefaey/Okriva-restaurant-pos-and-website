import 'package:uuid/uuid.dart';
import 'local_database.dart';
import 'sync/sync_push_service.dart';

class ExpenseCategory {
  static const rawMaterials = 'خامات';
  static const rent         = 'إيجار';
  static const maintenance  = 'صيانة';
  static const salaries     = 'رواتب';
  static const utilities    = 'فواتير';
  static const other        = 'أخرى';

  static const all = [
    rawMaterials,
    rent,
    maintenance,
    salaries,
    utilities,
    other,
  ];
}

class ExpenseService {
  static Future<void> addExpense({
    required String branchId,
    required String name,
    required double amount,
    required String category,
    String? shiftId,
  }) async {
    await LocalDatabase.addExpense(
      id:       const Uuid().v4(),
      branchId: branchId,
      name:     name,
      amount:   amount,
      category: category,
      shiftId:  shiftId,
    );
    // Push the new expense to the server buffer (fire-and-forget).
    SyncPushService.triggerAfterExpense();
  }

  static Future<List<Map<String, dynamic>>> getExpenses({
    required String branchId,
    DateTime? startDate,
    DateTime? endDate,
    String? category,
  }) =>
      LocalDatabase.getExpenses(
        branchId:  branchId,
        startDate: startDate,
        endDate:   endDate,
        category:  category,
      );

  /// For date-range reports (اليوم / أسبوع / شهر / مخصص).
  static Future<List<Map<String, dynamic>>> getExpensesByDateRange({
    required String branchId,
    required DateTime startDate,
    required DateTime endDate,
    bool allBranches = false,
  }) =>
      LocalDatabase.getExpenses(
        branchId:  branchId,
        startDate: startDate,
        endDate:   endDate,
        allBranches: allBranches,
      );

  /// For shift-specific reports — uses shift_id for exact match.
  static Future<List<Map<String, dynamic>>> getExpensesByShift({
    required String branchId,
    required String shiftId,
    required int startedAtMs,
    int? endedAtMs,
  }) =>
      LocalDatabase.getExpensesInShiftRange(
        branchId:    branchId,
        startedAtMs: startedAtMs,
        endedAtMs:   endedAtMs,
        shiftId:     shiftId,
      );

  static Future<void> updateExpense({
    required String id,
    required String name,
    required double amount,
    required String category,
  }) =>
      LocalDatabase.updateExpense(id: id, name: name, amount: amount, category: category);

  static Future<void> deleteExpense(String id) => LocalDatabase.deleteExpense(id);
}

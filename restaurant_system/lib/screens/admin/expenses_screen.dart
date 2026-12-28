import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/utils/formatters.dart';
import 'package:restaurant_system/services/expense_service.dart';
import 'package:restaurant_system/services/shift_service.dart';
import 'package:restaurant_system/widgets/branch_tab_wrapper.dart';
import 'package:quickserve_shared/widgets/branch_aware_state.dart';

class ExpensesScreen extends StatefulWidget {
  const ExpensesScreen({super.key});

  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen>
    with BranchAwareState<ExpensesScreen> {
  List<Map<String, dynamic>> _expenses = [];
  bool _isLoading = false;
  String? _selectedCategory; // null = all

  // The old didChangeDependencies loaded on first attach via
  // `if (_expenses.isEmpty && !_isLoading) _loadExpenses();`; the mixin's
  // first-attach hook covers the same case.
  @override
  bool get reloadOnFirstAttach => true;

  @override
  void onBranchChanged(String branchId) {
    if (_isLoading) return;
    _loadExpenses();
  }

  String get _branchId => currentBranchId ?? '';

  Future<void> _loadExpenses() async {
    if (_branchId.isEmpty) return;
    setState(() => _isLoading = true);
    try {
      final data = await ExpenseService.getExpenses(
        branchId: _branchId,
        category: _selectedCategory,
      );
      if (mounted) setState(() => _expenses = data);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  double get _totalShown =>
      _expenses.fold(0.0, (sum, e) => sum + (e['amount'] as num).toDouble());

  // ── Dialogs ────────────────────────────────────────────────────────────────

  void _showAddExpenseDialog([Map<String, dynamic>? existing]) {
    final nameCtrl = TextEditingController(text: existing?['name'] as String?);
    final amountCtrl = TextEditingController(
      text: existing != null ? '${existing['amount']}' : '',
    );
    String selectedCat =
        existing?['category'] as String? ?? ExpenseCategory.other;
    final screenCtx = context;

    showDialog<void>(
      context: screenCtx,
      builder: (_) => StatefulBuilder(
        builder: (dlgCtx, setDs) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(existing == null ? 'إضافة مصروف' : 'تعديل مصروف'),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    textAlign: TextAlign.right,
                    decoration: const InputDecoration(
                      labelText: 'اسم المصروف',
                      hintText: 'مثال: مواد تنظيف',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: amountCtrl,
                    textAlign: TextAlign.right,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'المبلغ (ج.م)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: selectedCat,
                    decoration: const InputDecoration(labelText: 'التصنيف'),
                    items: ExpenseCategory.all
                        .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDs(() => selectedCat = v);
                    },
                  ),
                ],
              ),
            ),
            actionsAlignment: MainAxisAlignment.spaceBetween,
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dlgCtx),
                child: const Text('إلغاء'),
              ),
              ElevatedButton(
                onPressed: () async {
                  final name = nameCtrl.text.trim();
                  final amount = double.tryParse(amountCtrl.text.trim());

                  if (name.isEmpty) {
                    ScaffoldMessenger.of(screenCtx).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'أدخل اسم المصروف',
                          textAlign: TextAlign.right,
                        ),
                        backgroundColor: Colors.red,
                      ),
                    );
                    return;
                  }
                  if (amount == null || amount <= 0) {
                    ScaffoldMessenger.of(screenCtx).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'أدخل مبلغ صحيح',
                          textAlign: TextAlign.right,
                        ),
                        backgroundColor: Colors.red,
                      ),
                    );
                    return;
                  }

                  if (existing == null) {
                    final activeShift = await ShiftService.getActiveShift(
                      _branchId,
                    );
                    await ExpenseService.addExpense(
                      branchId: _branchId,
                      name: name,
                      amount: amount,
                      category: selectedCat,
                      shiftId: activeShift?['id'] as String?,
                    );
                  } else {
                    await ExpenseService.updateExpense(
                      id: existing['id'] as String,
                      name: name,
                      amount: amount,
                      category: selectedCat,
                    );
                  }

                  if (dlgCtx.mounted) Navigator.pop(dlgCtx);
                  _loadExpenses();
                },
                child: Text(existing == null ? 'إضافة' : 'حفظ'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _deleteExpense(Map<String, dynamic> expense) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('حذف المصروف'),
          content: Text(
            'هل تريد حذف "${expense['name']}" — ${expense['amount']} ج.م؟',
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
              child: const Text('حذف', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      await ExpenseService.deleteExpense(expense['id'] as String);
      _loadExpenses();
    }
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return BranchTabWrapper(builder: (_) => _buildContent());
  }

  Widget _buildContent() {
    return Column(
      children: [
        _buildActionBar(),
        const Divider(height: 1),
        _buildCategoryFilter(),
        const Divider(height: 1),
        Expanded(child: _buildExpensesList()),
        _buildTotalBar(),
      ],
    );
  }

  Widget _buildActionBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: Theme.of(context).colorScheme.surface,
      child: Row(
        children: [
          Text(
            'المصروفات',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          const Spacer(),
          FilledButton.icon(
            onPressed: _showAddExpenseDialog,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('إضافة مصروف'),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryFilter() {
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          _filterChip('الكل', null),
          const SizedBox(width: 8),
          ...ExpenseCategory.all.map(
            (c) => Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _filterChip(c, c),
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterChip(String label, String? category) {
    final selected = _selectedCategory == category;
    return FilterChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: selected,
      onSelected: (_) {
        setState(() => _selectedCategory = category);
        _loadExpenses();
      },
      selectedColor: AppTheme.primaryColor.withAlpha(40),
      checkmarkColor: AppTheme.primaryColor,
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _buildExpensesList() {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    if (_expenses.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.money_off, size: 64, color: Colors.grey[300]),
            const SizedBox(height: 16),
            Text(
              _selectedCategory == null
                  ? 'لا توجد مصروفات'
                  : 'لا توجد مصروفات في هذا التصنيف',
              style: const TextStyle(color: Colors.grey),
            ),
          ],
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      itemCount: _expenses.length,
      separatorBuilder: (_, _) => const SizedBox(height: 4),
      itemBuilder: (_, i) => _buildExpenseRow(_expenses[i]),
    );
  }

  Widget _buildExpenseRow(Map<String, dynamic> expense) {
    final dt = DateTime.fromMillisecondsSinceEpoch(
      expense['created_at'] as int,
    );
    final date = DateFormat('dd/MM HH:mm').format(dt);
    final amount = (expense['amount'] as num).toDouble();
    final cat = expense['category'] as String? ?? '';
    final name = expense['name'] as String? ?? '';
    final color = _categoryColor(cat);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: color.withAlpha(30),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                cat,
                style: TextStyle(
                  fontSize: 11,
                  color: color,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  Text(
                    date,
                    style: const TextStyle(color: Colors.grey, fontSize: 11),
                  ),
                ],
              ),
            ),
            Text(
              Formatters.formatCurrency(amount),
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14,
                color: Colors.red,
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              icon: const Icon(Icons.edit_outlined, size: 18),
              tooltip: 'تعديل',
              onPressed: () => _showAddExpenseDialog(expense),
              style: IconButton.styleFrom(
                padding: const EdgeInsets.all(4),
                minimumSize: const Size(32, 32),
              ),
            ),
            IconButton(
              icon: const Icon(
                Icons.delete_outline,
                size: 18,
                color: Colors.red,
              ),
              tooltip: 'حذف',
              onPressed: () => _deleteExpense(expense),
              style: IconButton.styleFrom(
                padding: const EdgeInsets.all(4),
                minimumSize: const Size(32, 32),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color _categoryColor(String cat) {
    switch (cat) {
      case ExpenseCategory.rawMaterials:
        return Colors.orange;
      case ExpenseCategory.rent:
        return Colors.blue;
      case ExpenseCategory.maintenance:
        return Colors.purple;
      case ExpenseCategory.salaries:
        return Colors.teal;
      case ExpenseCategory.utilities:
        return Colors.indigo;
      default:
        return Colors.grey;
    }
  }

  Widget _buildTotalBar() {
    final label = _selectedCategory == null
        ? 'إجمالي المصروفات'
        : 'إجمالي ($_selectedCategory)';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        border: Border(top: BorderSide(color: Colors.grey.shade300)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          Text(
            Formatters.formatCurrency(_totalShown),
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 16,
              color: Colors.red,
            ),
          ),
        ],
      ),
    );
  }
}

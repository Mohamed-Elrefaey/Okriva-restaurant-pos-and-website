import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/utils/formatters.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:restaurant_system/services/expense_service.dart';
import 'package:restaurant_system/services/local_database.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'package:restaurant_system/services/shift_service.dart';
import 'package:restaurant_system/services/print_service.dart';
import 'package:restaurant_system/services/report_excel_service.dart';
import 'package:restaurant_system/services/report_receipt_builder.dart';
import 'package:restaurant_system/providers/branch_provider.dart';
import 'package:restaurant_system/widgets/branch_tab_wrapper.dart';
import 'package:quickserve_shared/widgets/branch_aware_state.dart';
import 'package:quickserve_shared/utils/log.dart';

enum _ExportTimeFilter {
  currentShift,
  today,
  week,
  month,
  custom;

  String get label => switch (this) {
    currentShift => 'الشيفت الحالي',
    today => 'اليوم',
    week => 'الأسبوع',
    month => 'الشهر',
    custom => 'تاريخ مخصص',
  };
}

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});
  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen>
    with SingleTickerProviderStateMixin, BranchAwareState<ReportsScreen> {
  late final TabController _tabController;
  DateTime _startDate = DateTime.now().subtract(const Duration(days: 30));
  DateTime _endDate = DateTime.now();
  bool _compareMode = false;
  bool _isLoading = false;

  Map<String, dynamic>? _dashboardData;
  Map<String, dynamic>? _productsData;
  Map<String, dynamic>? _customersData;
  Map<String, dynamic>? _areasData;

  List<Map<String, dynamic>> _expenses = [];
  double _totalExpenses = 0;
  double _netProfit = 0;

  String? _error;

  final List<String> _reportTypes = [
    'المبيعات',
    'المنتجات',
    'العملاء',
    'المناطق',
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) _loadCurrentTab();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadCurrentTab());
  }

  // Note: the previous code seeded its saved value with the raw branch id but
  // compared it against this composite key, so the first notification in
  // "All branches" mode always looked like a change and forced a reload.
  // Using one key function for both seed and compare fixes that.
  @override
  String branchKeyOf(BranchProvider bp) =>
      bp.isAllSelected ? '__all__' : (bp.currentBranchId ?? '');

  @override
  void onBranchChanged(String branchId) => _loadCurrentTab();

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  String get _branchId => branchProvider?.currentBranchId ?? '';
  bool get _allBranches => branchProvider?.isAllSelected ?? false;

  Future<void> _loadCurrentTab() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      await _syncServerOrders();
      switch (_tabController.index) {
        case 0:
          await _loadDashboard();
        case 1:
          await _loadProducts();
        case 2:
          await _loadCustomers();
        case 3:
          await _loadAreas();
      }
    } catch (e) {
      _error = e.toString();
    }
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _syncServerOrders() async {
    try {
      final api = context.read<RestaurantApiService>();
      final fmt = DateFormat('yyyy-MM-dd');
      final serverOrders = await api.getOrders(
        startDate: fmt.format(_startDate),
        endDate: fmt.format(_endDate),
        limit: 5000,
      );
      for (final o in serverOrders) {
        await OfflineDatabaseService.saveOrder(o.toJson());
      }
      Log.d('REPORTS', 'synced ${serverOrders.length} orders from server');
    } catch (e) {
      Log.e('REPORTS', 'server sync failed (non-fatal): $e');
    }
  }

  Future<void> _loadDashboard() async {
    final id = _branchId;
    final allBranches = _allBranches || id.isEmpty;
    final api = context.read<RestaurantApiService>();

    // Load orders from local DB directly (same pattern as Dashboard screen)
    final db = await OfflineDatabaseService.database;
    final orderRows = await db.query(
      '"order"',
      where: allBranches
          ? 'created_at >= ? AND created_at <= ? AND (deleted IS NULL OR deleted = 0)'
          : 'restaurant_id = ? AND created_at >= ? AND created_at <= ? AND (deleted IS NULL OR deleted = 0)',
      whereArgs: allBranches
          ? [_startDate.toIso8601String(), _endDate.toIso8601String()]
          : [id, _startDate.toIso8601String(), _endDate.toIso8601String()],
      orderBy: 'created_at ASC',
    );
    final orderIds = orderRows.map((o) => o['id'] as String).toList();
    final itemsByOrderId = await LocalDatabase.getItemsByOrderIds(orderIds);

    final allOrders = <Order>[];
    for (final raw in orderRows) {
      final map = Map<String, dynamic>.from(raw);
      final orderId = map['id'] as String;
      final items = itemsByOrderId[orderId];
      if (items != null && items.isNotEmpty) {
        map['items'] = items;
      }
      allOrders.add(Order.fromJson(map));
    }

    // Supplement with server orders in date range (dedup by id)
    try {
      final fmt = DateFormat('yyyy-MM-dd');
      final serverOrders = await api.getOrders(
        startDate: fmt.format(_startDate),
        endDate: fmt.format(_endDate),
        limit: 5000,
      );
      final localIds = allOrders.map((o) => o.id).toSet();
      for (final so in serverOrders) {
        if (!localIds.contains(so.id)) {
          allOrders.add(so);
        }
      }
      Log.d(
        'REPORTS',
        'loaded ${allOrders.length} orders (${orderRows.length} local + ${serverOrders.length} server)',
      );
    } catch (e) {
      Log.e('REPORTS', 'server supplement failed (non-fatal): $e');
    }

    // Filter by status to revenue-generating only
    final completedOrders = allOrders
        .where((o) => o.contributesToRevenue)
        .toList();
    final totalRevenue = completedOrders.fold<double>(
      0,
      (sum, o) => sum + o.total,
    );
    final totalDeliveryFees = completedOrders.fold<double>(
      0,
      (sum, o) => sum + o.deliveryFee,
    );
    final totalPaid = completedOrders
        .where((o) => o.isPaid)
        .fold<double>(0, (sum, o) => sum + o.total);
    final totalUnpaid = completedOrders
        .where((o) => !o.isPaid)
        .fold<double>(0, (sum, o) => sum + o.total);

    final hourlyMap = <String, double>{};
    final dailyMap = <String, double>{};
    final typeCount = <String, int>{};
    final statusInfo = <String, Map<String, dynamic>>{};

    for (final o in completedOrders) {
      final raw = o.createdAt.toIso8601String();
      final hour = raw.length >= 13 ? raw.substring(11, 13) : '00';
      final date = raw.length >= 10 ? raw.substring(0, 10) : '';
      hourlyMap[hour] = (hourlyMap[hour] ?? 0) + o.total;
      dailyMap[date] = (dailyMap[date] ?? 0) + o.total;
    }
    for (final o in allOrders) {
      final type = o.type.toUpperCase();
      typeCount[type] = (typeCount[type] ?? 0) + 1;
      final status = o.status.toUpperCase();
      statusInfo.putIfAbsent(status, () => {'count': 0, 'total': 0.0});
      statusInfo[status]!['count'] = (statusInfo[status]!['count'] as int) + 1;
      statusInfo[status]!['total'] =
          (statusInfo[status]!['total'] as double) + o.total;
    }

    // Load expenses
    final expenses = await ExpenseService.getExpensesByDateRange(
      branchId: id,
      startDate: _startDate,
      endDate: _endDate,
      allBranches: allBranches,
    );
    final totalExpenses = expenses.fold<double>(
      0,
      (sum, e) => sum + (e['amount'] as num).toDouble(),
    );
    final netProfit = totalRevenue - totalExpenses - totalDeliveryFees;

    _dashboardData = {
      'summary': {
        'totalOrders': allOrders.length,
        'totalRevenue': totalRevenue,
        'totalPaid': totalPaid,
        'totalUnpaid': totalUnpaid,
        'totalDeliveryFees': totalDeliveryFees,
        'avgOrderValue': completedOrders.isNotEmpty
            ? totalRevenue / completedOrders.length
            : 0.0,
      },
      'hourlySales': (hourlyMap.keys.toList()..sort())
          .map((h) => {'hour': h, 'revenue': hourlyMap[h]})
          .toList(),
      'dailySales': (dailyMap.keys.toList()..sort())
          .map((d) => {'date': d, 'revenue': dailyMap[d]})
          .toList(),
      'ordersByType': typeCount.entries
          .map((e) => {'type': e.key, '_count': e.value})
          .toList(),
      'ordersByStatus': statusInfo.entries
          .map(
            (e) => {
              'status': e.key,
              '_count': e.value['count'],
              '_sum': {'total': e.value['total']},
            },
          )
          .toList(),
    };
    _expenses = expenses;
    _totalExpenses = totalExpenses;
    _netProfit = netProfit;
  }

  Future<void> _loadProducts() async {
    final id = _branchId;
    final allBranches = _allBranches || id.isEmpty;
    _productsData = await LocalDatabase.getReportsProducts(
      id.isEmpty ? 'all' : id,
      _startDate,
      _endDate,
      allBranches: allBranches,
    );
  }

  Future<void> _loadCustomers() async {
    final id = _branchId;
    final allBranches = _allBranches || id.isEmpty;
    _customersData = await LocalDatabase.getReportsCustomers(
      id.isEmpty ? 'all' : id,
      _startDate,
      _endDate,
      allBranches: allBranches,
    );
  }

  Future<void> _loadAreas() async {
    final id = _branchId;
    final allBranches = _allBranches || id.isEmpty;
    _areasData = await LocalDatabase.getReportsAreas(
      id.isEmpty ? 'all' : id,
      _startDate,
      _endDate,
      allBranches: allBranches,
    );
  }

  Future<void> _pickDateRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      initialDateRange: DateTimeRange(start: _startDate, end: _endDate),
      locale: const Locale('ar'),
    );
    if (picked == null) return;
    setState(() {
      _startDate = picked.start;
      _endDate = DateTime(
        picked.end.year,
        picked.end.month,
        picked.end.day,
        23,
        59,
        59,
        999,
      );
    });
    await _loadCurrentTab();
  }

  void _setQuickPeriod(String period) {
    final now = DateTime.now();
    setState(() {
      switch (period) {
        case 'today':
          _startDate = now;
          _endDate = now;
        case 'yesterday':
          _startDate = now.subtract(const Duration(days: 1));
          _endDate = now.subtract(const Duration(days: 1));
        case 'week':
          _startDate = now.subtract(Duration(days: now.weekday - 1));
          _endDate = now;
        case 'month':
          _startDate = DateTime(now.year, now.month, 1);
          _endDate = now;
        case 'lastMonth':
          _startDate = DateTime(now.year, now.month - 1, 1);
          _endDate = DateTime(now.year, now.month, 0);
      }
    });
    _loadCurrentTab();
  }

  @override
  Widget build(BuildContext context) {
    return BranchTabWrapper(
      showAllTab: true,
      builder: (branchId) => _buildContent(branchId),
    );
  }

  // ── Unified Export & Print Dialog ─────────────────────────────

  Future<void> _showExportDialog() async {
    if (!mounted) return;
    final screenCtx = context;
    final branchId = _branchId;

    _ExportTimeFilter timeFilter = _ExportTimeFilter.currentShift;
    DateTime? customStart;
    DateTime? customEnd;
    bool includeOrders = true;
    bool includeProducts = true;
    bool includeRevenue = true;
    bool includeExpenses = true;
    bool isWorking = false;
    String? workingAction; // 'excel' | 'print'

    void showErr(String msg) {
      if (screenCtx.mounted) {
        ScaffoldMessenger.of(screenCtx).showSnackBar(
          SnackBar(content: Text(msg), backgroundColor: Colors.red),
        );
      }
    }

    await showDialog<void>(
      context: screenCtx,
      barrierDismissible: true,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (_, setDs) {
          final dateFmt = DateFormat('dd/MM/yyyy');

          Future<({DateTime start, DateTime end})?> resolveRange() async {
            final now = DateTime.now();
            switch (timeFilter) {
              case _ExportTimeFilter.currentShift:
                final sr = await ShiftService.getDisplayShiftRange(branchId);
                if (sr == null) {
                  showErr('لا يوجد شيفت حالي — اختر فترة أخرى');
                  return null;
                }
                return (start: sr.start, end: sr.end);
              case _ExportTimeFilter.today:
                return (
                  start: DateTime(now.year, now.month, now.day),
                  end: DateTime(now.year, now.month, now.day, 23, 59, 59),
                );
              case _ExportTimeFilter.week:
                return (
                  start: now.subtract(const Duration(days: 6)),
                  end: DateTime(now.year, now.month, now.day, 23, 59, 59),
                );
              case _ExportTimeFilter.month:
                return (
                  start: DateTime(now.year, now.month, 1),
                  end: DateTime(now.year, now.month, now.day, 23, 59, 59),
                );
              case _ExportTimeFilter.custom:
                if (customStart == null || customEnd == null) {
                  showErr('حدد تاريخ البداية والنهاية أولاً');
                  return null;
                }
                return (start: customStart!, end: customEnd!);
            }
          }

          Future<void> doExcel() async {
            setDs(() {
              isWorking = true;
              workingAction = 'excel';
            });
            try {
              final range = await resolveRange();
              if (range == null) {
                setDs(() {
                  isWorking = false;
                  workingAction = null;
                });
                return;
              }
              if (dialogCtx.mounted) Navigator.pop(dialogCtx);
              await ReportExcelService.exportExcel(
                branchId: branchId,
                startDate: range.start,
                endDate: range.end,
                includeOrders: includeOrders,
                includeProducts: includeProducts,
                includeRevenue: includeRevenue,
                includeExpenses: includeExpenses,
              );
            } catch (e) {
              setDs(() {
                isWorking = false;
                workingAction = null;
              });
              showErr('فشل التصدير: $e');
            }
          }

          Future<void> doPrint() async {
            setDs(() {
              isWorking = true;
              workingAction = 'print';
            });
            try {
              final range = await resolveRange();
              if (range == null) {
                setDs(() {
                  isWorking = false;
                  workingAction = null;
                });
                return;
              }
              // Load dashboard + expenses for print
              final db = await OfflineDatabaseService.database;
              final orderRows = await db.query(
                '"order"',
                where:
                    'created_at >= ? AND created_at <= ? AND (deleted IS NULL OR deleted = 0)',
                whereArgs: [
                  range.start.toIso8601String(),
                  range.end.toIso8601String(),
                ],
                orderBy: 'created_at ASC',
              );
              final orderIds = orderRows.map((o) => o['id'] as String).toList();
              final itemsByOrderId = await LocalDatabase.getItemsByOrderIds(
                orderIds,
              );
              final allOrders = <Order>[];
              for (final raw in orderRows) {
                final map = Map<String, dynamic>.from(raw);
                final orderId = map['id'] as String;
                final items = itemsByOrderId[orderId];
                if (items != null && items.isNotEmpty) map['items'] = items;
                allOrders.add(Order.fromJson(map));
              }
              final completedOrders = allOrders
                  .where((o) => o.contributesToRevenue)
                  .toList();
              final totalRevenue = completedOrders.fold<double>(
                0,
                (sum, o) => sum + o.total,
              );
              final totalDeliveryFees = completedOrders.fold<double>(
                0,
                (sum, o) => sum + o.deliveryFee,
              );
              final totalPaid = completedOrders
                  .where((o) => o.isPaid)
                  .fold<double>(0, (sum, o) => sum + o.total);
              final totalUnpaid = completedOrders
                  .where((o) => !o.isPaid)
                  .fold<double>(0, (sum, o) => sum + o.total);
              final dashboard = {
                'summary': {
                  'totalOrders': allOrders.length,
                  'totalRevenue': totalRevenue,
                  'totalPaid': totalPaid,
                  'totalUnpaid': totalUnpaid,
                  'totalDeliveryFees': totalDeliveryFees,
                  'avgOrderValue': completedOrders.isNotEmpty
                      ? totalRevenue / completedOrders.length
                      : 0.0,
                },
              };
              final expenseList = await ExpenseService.getExpensesByDateRange(
                branchId: branchId,
                startDate: range.start,
                endDate: range.end,
              );
              final totalExp = expenseList.fold<double>(
                0.0,
                (s, e) => s + (e['amount'] as num).toDouble(),
              );
              final revenue =
                  (dashboard['summary']?['totalRevenue'] as double?) ?? 0.0;
              final deliveryFees =
                  (dashboard['summary']?['totalDeliveryFees'] as double?) ??
                  0.0;
              final netProfit = revenue - totalExp - deliveryFees;
              if (dialogCtx.mounted) Navigator.pop(dialogCtx);
              if (!screenCtx.mounted) return;
              await ReportReceiptBuilder.printReport(
                printService: screenCtx.read<PrintService>(),
                branchId: branchId,
                startDate: range.start,
                endDate: range.end,
                dashboardData: dashboard,
                expenses: expenseList,
                totalExpenses: totalExp,
                netProfit: netProfit,
                includeOrders: includeOrders,
                includeProducts: includeProducts,
                includeRevenue: includeRevenue,
                includeExpenses: includeExpenses,
              );
            } catch (e) {
              setDs(() {
                isWorking = false;
                workingAction = null;
              });
              showErr('فشل الطباعة: $e');
            }
          }

          Widget checkRow(
            String label,
            bool value,
            ValueChanged<bool?> onChanged,
          ) => CheckboxListTile(
            title: Text(label, textAlign: TextAlign.right),
            value: value,
            onChanged: isWorking ? null : onChanged,
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            dense: true,
          );

          return Directionality(
            textDirection: TextDirection.rtl,
            child: Dialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 480,
                  maxHeight: 680,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // ── Header ────────────────────────────────────
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.blue.shade700,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(12),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.ios_share, color: Colors.white),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'تصدير وطباعة التقرير',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                              textAlign: TextAlign.right,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close, color: Colors.white),
                            onPressed: isWorking
                                ? null
                                : () => Navigator.pop(dialogCtx),
                            padding: EdgeInsets.zero,
                          ),
                        ],
                      ),
                    ),

                    // ── Scrollable body ───────────────────────────
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            // Time filter chips
                            const Text(
                              'الفترة الزمنية',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                              textAlign: TextAlign.right,
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: _ExportTimeFilter.values
                                  .map(
                                    (f) => ChoiceChip(
                                      label: Text(f.label),
                                      selected: timeFilter == f,
                                      onSelected: isWorking
                                          ? null
                                          : (_) => setDs(() {
                                              timeFilter = f;
                                              customStart = null;
                                              customEnd = null;
                                            }),
                                    ),
                                  )
                                  .toList(),
                            ),

                            // Custom date pickers
                            if (timeFilter == _ExportTimeFilter.custom) ...[
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      icon: const Icon(
                                        Icons.calendar_today,
                                        size: 16,
                                      ),
                                      label: Text(
                                        customEnd != null
                                            ? dateFmt.format(customEnd!)
                                            : 'تاريخ النهاية',
                                      ),
                                      onPressed: isWorking
                                          ? null
                                          : () async {
                                              final d = await showDatePicker(
                                                context: screenCtx,
                                                initialDate:
                                                    customEnd ?? DateTime.now(),
                                                firstDate: DateTime(2024),
                                                lastDate: DateTime.now(),
                                                locale: const Locale('ar'),
                                              );
                                              if (d != null) {
                                                setDs(
                                                  () => customEnd = DateTime(
                                                    d.year,
                                                    d.month,
                                                    d.day,
                                                    23,
                                                    59,
                                                    59,
                                                  ),
                                                );
                                              }
                                            },
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      icon: const Icon(
                                        Icons.calendar_today,
                                        size: 16,
                                      ),
                                      label: Text(
                                        customStart != null
                                            ? dateFmt.format(customStart!)
                                            : 'تاريخ البداية',
                                      ),
                                      onPressed: isWorking
                                          ? null
                                          : () async {
                                              final d = await showDatePicker(
                                                context: screenCtx,
                                                initialDate:
                                                    customStart ??
                                                    DateTime.now(),
                                                firstDate: DateTime(2024),
                                                lastDate: DateTime.now(),
                                                locale: const Locale('ar'),
                                              );
                                              if (d != null) {
                                                setDs(
                                                  () => customStart = DateTime(
                                                    d.year,
                                                    d.month,
                                                    d.day,
                                                  ),
                                                );
                                              }
                                            },
                                    ),
                                  ),
                                ],
                              ),
                            ],

                            const SizedBox(height: 20),
                            const Divider(),
                            const SizedBox(height: 8),

                            // Content checkboxes
                            const Text(
                              'محتوى التقرير',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                              textAlign: TextAlign.right,
                            ),
                            const SizedBox(height: 4),
                            checkRow(
                              'الطلبات (تفاصيل كل طلب)',
                              includeOrders,
                              (v) => setDs(() => includeOrders = v!),
                            ),
                            checkRow(
                              'المنتجات المباعة (كمية + إيراد)',
                              includeProducts,
                              (v) => setDs(() => includeProducts = v!),
                            ),
                            checkRow(
                              'الإيرادات (محصل / غير محصل)',
                              includeRevenue,
                              (v) => setDs(() => includeRevenue = v!),
                            ),
                            checkRow(
                              'المصروفات (تفاصيل + إجمالي)',
                              includeExpenses,
                              (v) => setDs(() => includeExpenses = v!),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                TextButton(
                                  onPressed: isWorking
                                      ? null
                                      : () => setDs(() {
                                          includeOrders = includeProducts =
                                              includeRevenue = includeExpenses =
                                                  false;
                                        }),
                                  child: const Text('إلغاء الكل'),
                                ),
                                TextButton(
                                  onPressed: isWorking
                                      ? null
                                      : () => setDs(() {
                                          includeOrders = includeProducts =
                                              includeRevenue = includeExpenses =
                                                  true;
                                        }),
                                  child: const Text('تحديد الكل'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),

                    // ── Action buttons ────────────────────────────
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                      decoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(color: Colors.grey.shade200),
                        ),
                      ),
                      child: Column(
                        children: [
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              icon: (isWorking && workingAction == 'excel')
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.table_chart),
                              label: Text(
                                (isWorking && workingAction == 'excel')
                                    ? 'جارٍ التصدير...'
                                    : 'تصدير إكسل',
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.green.shade700,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                              ),
                              onPressed: isWorking ? null : doExcel,
                            ),
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              icon: (isWorking && workingAction == 'print')
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.print),
                              label: Text(
                                (isWorking && workingAction == 'print')
                                    ? 'جارٍ الطباعة...'
                                    : 'طباعة ريسيت',
                              ),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                              ),
                              onPressed: isWorking ? null : doPrint,
                            ),
                          ),
                          const SizedBox(height: 4),
                          TextButton(
                            onPressed: isWorking
                                ? null
                                : () => Navigator.pop(dialogCtx),
                            child: const Text('إلغاء'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildContent(String branchId) {
    return Column(
      children: [
        _buildFilterBar(),
        const Divider(height: 1),
        _buildTabBar(),
        const Divider(height: 1),
        if (_isLoading)
          const Expanded(child: Center(child: CircularProgressIndicator()))
        else if (_error != null)
          Expanded(
            child: Center(
              child: Text(
                'خطأ: $_error',
                style: const TextStyle(color: Colors.red),
              ),
            ),
          )
        else
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildDashboardTab(),
                _buildProductsTab(),
                _buildCustomersTab(),
                _buildAreasTab(),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildFilterBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: Theme.of(context).colorScheme.surface,
      child: Row(
        children: [
          Text(
            'التقارير',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(width: 16),
          _quickChip('اليوم', 'today'),
          const SizedBox(width: 8),
          _quickChip('أمس', 'yesterday'),
          const SizedBox(width: 8),
          _quickChip('هذا الأسبوع', 'week'),
          const SizedBox(width: 8),
          _quickChip('هذا الشهر', 'month'),
          const SizedBox(width: 8),
          _quickChip('الشهر الماضي', 'lastMonth'),
          const SizedBox(width: 16),
          OutlinedButton.icon(
            onPressed: _pickDateRange,
            icon: const Icon(Icons.date_range, size: 18),
            label: Text(
              '${_startDate.toIso8601String().split('T')[0]} - ${_endDate.toIso8601String().split('T')[0]}',
            ),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            ),
          ),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.ios_share, size: 20),
            onPressed: _showExportDialog,
            tooltip: 'تصدير وطباعة',
          ),
          IconButton(
            icon: Icon(
              Icons.compare_arrows,
              size: 20,
              color: _compareMode ? AppTheme.primaryColor : null,
            ),
            onPressed: () => setState(() => _compareMode = !_compareMode),
            tooltip: 'مقارنة الفترات',
          ),
        ],
      ),
    );
  }

  Widget _quickChip(String label, String period) {
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: false,
      onSelected: (_) => _setQuickPeriod(period),
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 8),
    );
  }

  Widget _buildTabBar() {
    return TabBar(
      controller: _tabController,
      isScrollable: true,
      tabs: _reportTypes.map((t) => Tab(text: t)).toList(),
      labelColor: AppTheme.primaryColor,
      unselectedLabelColor: AppTheme.textSecondary,
      indicatorColor: AppTheme.primaryColor,
    );
  }

  // ============ DASHBOARD TAB ============
  Widget _buildDashboardTab() {
    if (_dashboardData == null) {
      return const Center(
        child: Text(
          'لا توجد بيانات في هذه الفترة',
          style: TextStyle(color: Colors.grey),
        ),
      );
    }
    if (_dashboardData!['error'] != null) {
      return Center(
        child: Text(
          'خطأ: ${_dashboardData!['error']}',
          style: const TextStyle(color: Colors.red),
        ),
      );
    }
    final summary = _dashboardData!['summary'] as Map<String, dynamic>?;
    final totalOrders = (summary?['totalOrders'] as int?) ?? 0;
    if (totalOrders == 0) {
      return const Center(
        child: Text(
          'لا توجد طلبات في هذه الفترة',
          style: TextStyle(color: Colors.grey),
        ),
      );
    }
    final ordersByStatus = (_dashboardData!['ordersByStatus'] as List?) ?? [];
    final ordersByType = (_dashboardData!['ordersByType'] as List?) ?? [];
    final hourlySales = (_dashboardData!['hourlySales'] as List?) ?? [];
    final dailySales = (_dashboardData!['dailySales'] as List?) ?? [];

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (summary != null) _buildSummaryCards(summary),
          const SizedBox(height: 24),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: _buildHourlyChart(hourlySales)),
              const SizedBox(width: 16),
              Expanded(flex: 2, child: _buildTypePieChart(ordersByType)),
            ],
          ),
          const SizedBox(height: 24),
          _buildDailyLineChart(dailySales),
          const SizedBox(height: 24),
          _buildStatusTable(ordersByStatus),
          const SizedBox(height: 24),
          _buildExpensesBreakdown(),
          const SizedBox(height: 16),
          _buildNetProfitSummary(),
        ],
      ),
    );
  }

  String _fmtExpenseTime(int createdAtMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(createdAtMs);
    final sameDay =
        _startDate.year == _endDate.year &&
        _startDate.month == _endDate.month &&
        _startDate.day == _endDate.day;
    return sameDay
        ? DateFormat('HH:mm').format(dt)
        : DateFormat('dd/MM HH:mm').format(dt);
  }

  Widget _buildExpensesBreakdown() {
    final rows = <Widget>[];

    if (_expenses.isEmpty) {
      rows.add(
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Text(
            'لا توجد مصروفات في هذه الفترة',
            style: TextStyle(color: Colors.grey),
            textAlign: TextAlign.center,
          ),
        ),
      );
    } else {
      // Group by category (preserve ExpenseCategory.all order, then unknown)
      final orderedCats = [
        ...ExpenseCategory.all,
        ..._expenses
            .map((e) => e['category'] as String? ?? ExpenseCategory.other)
            .where((c) => !ExpenseCategory.all.contains(c))
            .toSet(),
      ];

      for (final cat in orderedCats) {
        final catExpenses = _expenses
            .where((e) => (e['category'] as String?) == cat)
            .toList();
        if (catExpenses.isEmpty) continue;

        final catTotal = catExpenses.fold<double>(
          0.0,
          (s, e) => s + (e['amount'] as num).toDouble(),
        );

        // Category header
        rows.add(
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            color: Colors.grey.shade100,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  cat,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                Text(
                  Formatters.formatCurrency(catTotal),
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: Colors.red,
                  ),
                ),
              ],
            ),
          ),
        );

        // Individual items
        for (final e in catExpenses) {
          final name = e['name'] as String? ?? '';
          final amount = (e['amount'] as num).toDouble();
          final time = _fmtExpenseTime(e['created_at'] as int);
          rows.add(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(name, style: const TextStyle(fontSize: 13)),
                  ),
                  Text(
                    time,
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(width: 16),
                  Text(
                    Formatters.formatCurrency(amount),
                    style: const TextStyle(fontSize: 13, color: Colors.red),
                  ),
                ],
              ),
            ),
          );
        }
        rows.add(const Divider(height: 8, thickness: 0.5));
      }
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'تفاصيل المصروفات',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 8),
            ...rows,
            if (_expenses.isNotEmpty) ...[
              const Divider(thickness: 1),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'الإجمالي',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      Formatters.formatCurrency(_totalExpenses),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                        color: Colors.red,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildNetProfitSummary() {
    final summary = _dashboardData?['summary'];
    final revenue = (summary?['totalRevenue'] as num?)?.toDouble() ?? 0.0;
    final totalDeliveryFees =
        (summary?['totalDeliveryFees'] as num?)?.toDouble() ?? 0.0;

    return Card(
      color: _netProfit >= 0 ? Colors.green.shade50 : Colors.orange.shade50,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: _netProfit >= 0
              ? Colors.green.shade200
              : Colors.orange.shade200,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'ملخص الربح والخسارة',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const Divider(height: 20),
            _plRow('إجمالي الإيرادات', revenue, Colors.green.shade700),
            _plRow('إجمالي المصروفات', -_totalExpenses, Colors.red),
            _plRow('رسوم التوصيل', -totalDeliveryFees, Colors.orange),
            const Divider(thickness: 1.5, height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Text(
                      'صافي الربح',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _netProfit >= 0 ? '✅' : '⚠️',
                      style: const TextStyle(fontSize: 14),
                    ),
                  ],
                ),
                Text(
                  Formatters.formatCurrency(_netProfit),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                    color: _netProfit >= 0
                        ? Colors.green.shade700
                        : Colors.orange.shade700,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _plRow(String label, double value, Color color) {
    final display = value >= 0
        ? Formatters.formatCurrency(value)
        : '− ${Formatters.formatCurrency(-value)}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 13)),
          Text(
            display,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCards(Map<String, dynamic> summary) {
    return Wrap(
      spacing: 16,
      runSpacing: 16,
      children: [
        _summaryCard(
          'إجمالي الطلبات',
          '${summary['totalOrders'] ?? 0}',
          Icons.receipt_long,
          Colors.blue,
        ),
        _summaryCard(
          'الإيرادات',
          Formatters.formatCurrency((summary['totalRevenue'] ?? 0).toDouble()),
          Icons.currency_pound,
          Colors.green,
        ),
        _summaryCard(
          'المدفوع',
          Formatters.formatCurrency((summary['totalPaid'] ?? 0).toDouble()),
          Icons.check_circle,
          AppTheme.successColor,
        ),
        _summaryCard(
          'غير المدفوع',
          Formatters.formatCurrency((summary['totalUnpaid'] ?? 0).toDouble()),
          Icons.pending,
          Colors.orange,
        ),
        _summaryCard(
          'متوسط الطلب',
          Formatters.formatCurrency((summary['avgOrderValue'] ?? 0).toDouble()),
          Icons.trending_up,
          Colors.purple,
        ),
        _summaryCard(
          'المصروفات',
          Formatters.formatCurrency(_totalExpenses),
          Icons.trending_down,
          Colors.red,
        ),
        _summaryCard(
          'صافي الربح',
          Formatters.formatCurrency(_netProfit),
          Icons.account_balance_wallet,
          _netProfit >= 0 ? Colors.blue : Colors.orange,
        ),
      ],
    );
  }

  Widget _summaryCard(String title, String value, IconData icon, Color color) {
    return SizedBox(
      width: 200,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: color.withAlpha(26),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(icon, color: color, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                value,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                title,
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHourlyChart(List hourlySales) {
    if (hourlySales.isEmpty) {
      return const Card(child: Center(child: Text('لا توجد بيانات')));
    }
    final rawMaxY = hourlySales.fold<double>(
      0,
      (max, h) =>
          (h['revenue'] ?? 0) > max ? (h['revenue'] as num).toDouble() : max,
    );
    final maxY = rawMaxY > 0 ? rawMaxY : 1.0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'المبيعات حسب الساعة',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 250,
              child: BarChart(
                BarChartData(
                  alignment: BarChartAlignment.spaceAround,
                  maxY: maxY * 1.2,
                  barTouchData: const BarTouchData(enabled: true),
                  titlesData: FlTitlesData(
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 40,
                        getTitlesWidget: (v, _) => Text(
                          '${v.toInt()}',
                          style: const TextStyle(fontSize: 10),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        getTitlesWidget: (v, _) {
                          final idx = v.toInt();
                          if (idx < 0 || idx >= hourlySales.length) {
                            return const SizedBox();
                          }
                          return Text(
                            '${hourlySales[idx]['hour']}',
                            style: const TextStyle(fontSize: 9),
                          );
                        },
                      ),
                    ),
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  barGroups: hourlySales.asMap().entries.map((e) {
                    final revenue =
                        (e.value['revenue'] as num?)?.toDouble() ?? 0;
                    return BarChartGroupData(
                      x: e.key,
                      barRods: [
                        BarChartRodData(
                          toY: revenue,
                          color: AppTheme.primaryColor,
                          width: 14,
                          borderRadius: const BorderRadius.only(
                            topLeft: Radius.circular(4),
                            topRight: Radius.circular(4),
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTypePieChart(List ordersByType) {
    if (ordersByType.isEmpty) {
      return const Card(child: Center(child: Text('لا توجد بيانات')));
    }
    final colors = [
      AppTheme.primaryColor,
      AppTheme.successColor,
      AppTheme.accentColor,
      Colors.orange,
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'الطلبات حسب النوع',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 200,
              child: PieChart(
                PieChartData(
                  sections: ordersByType.asMap().entries.map((e) {
                    final count = (e.value['_count'] as num?)?.toDouble() ?? 1;
                    return PieChartSectionData(
                      value: count,
                      title: '${e.value['type']}\n${count.toInt()}',
                      color: colors[e.key % colors.length],
                      radius: 60,
                      titleStyle: const TextStyle(
                        fontSize: 10,
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    );
                  }).toList(),
                  centerSpaceRadius: 30,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDailyLineChart(List dailySales) {
    if (dailySales.isEmpty) {
      return const Card(child: Center(child: Text('لا توجد بيانات يومية')));
    }
    final rawMaxY = dailySales.fold<double>(
      0,
      (max, d) =>
          (d['revenue'] ?? 0) > max ? (d['revenue'] as num).toDouble() : max,
    );
    final maxY = rawMaxY > 0 ? rawMaxY : 1.0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'المبيعات اليومية',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 200,
              child: LineChart(
                LineChartData(
                  minY: 0,
                  maxY: maxY * 1.2,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: maxY / 4 > 0 ? maxY / 4 : 1.0,
                  ),
                  titlesData: FlTitlesData(
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 40,
                        getTitlesWidget: (v, _) => Text(
                          '${v.toInt()}',
                          style: const TextStyle(fontSize: 10),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: 1,
                        getTitlesWidget: (v, _) {
                          final idx = v.toInt();
                          if (idx < 0 || idx >= dailySales.length) {
                            return const SizedBox();
                          }
                          final date = dailySales[idx]['date'] as String? ?? '';
                          return Text(
                            date.length >= 5 ? date.substring(5) : date,
                            style: const TextStyle(fontSize: 9),
                          );
                        },
                      ),
                    ),
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  lineBarsData: [
                    LineChartBarData(
                      spots: dailySales
                          .asMap()
                          .entries
                          .map(
                            (e) => FlSpot(
                              e.key.toDouble(),
                              (e.value['revenue'] as num?)?.toDouble() ?? 0,
                            ),
                          )
                          .toList(),
                      isCurved: true,
                      color: AppTheme.primaryColor,
                      barWidth: 3,
                      dotData: const FlDotData(show: true),
                      belowBarData: BarAreaData(
                        show: true,
                        color: AppTheme.primaryColor.withAlpha(30),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusTable(List ordersByStatus) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'الطلبات حسب الحالة',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 12),
            DataTable(
              columnSpacing: 40,
              columns: const [
                DataColumn(label: Text('الحالة')),
                DataColumn(label: Text('العدد')),
                DataColumn(label: Text('الإجمالي')),
              ],
              rows: ordersByStatus
                  .map(
                    (s) => DataRow(
                      cells: [
                        DataCell(Text(s['status'] as String? ?? '')),
                        DataCell(Text('${s['_count'] ?? 0}')),
                        DataCell(
                          Text(
                            Formatters.formatCurrency(
                              ((s['_sum'] as Map?)?['total'] ?? 0).toDouble(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                  .toList(),
            ),
          ],
        ),
      ),
    );
  }

  // ============ PRODUCTS TAB ============
  Widget _buildProductsTab() {
    if (_productsData == null) {
      return const Center(
        child: Text(
          'لا توجد بيانات في هذه الفترة',
          style: TextStyle(color: Colors.grey),
        ),
      );
    }
    final products = (_productsData!['products'] as List?) ?? [];
    if (products.isEmpty) return const Center(child: Text('لا توجد منتجات'));
    final rawMaxQty = products.fold<int>(
      0,
      (max, p) => ((p['_sum'] as Map?)?['quantity'] ?? 0) > max
          ? ((p['_sum'] as Map?)?['quantity'] as num?)?.toInt() ?? 0
          : max,
    );
    final maxQty = rawMaxQty > 0 ? rawMaxQty : 1;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 300,
            child: BarChart(
              BarChartData(
                alignment: BarChartAlignment.spaceAround,
                maxY: maxQty * 1.2,
                barTouchData: const BarTouchData(enabled: true),
                titlesData: FlTitlesData(
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 30,
                      getTitlesWidget: (v, _) => Text(
                        '${v.toInt()}',
                        style: const TextStyle(fontSize: 10),
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      getTitlesWidget: (v, _) {
                        final idx = v.toInt();
                        if (idx < 0 || idx >= products.length) {
                          return const SizedBox();
                        }
                        final name =
                            products[idx]['productName'] as String? ?? '';
                        return Text(
                          name.length > 8 ? '${name.substring(0, 8)}..' : name,
                          style: const TextStyle(fontSize: 9),
                        );
                      },
                    ),
                  ),
                  topTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                ),
                borderData: FlBorderData(show: false),
                barGroups: products.asMap().entries.map((e) {
                  final qty = ((e.value['_sum'] as Map?)?['quantity'] ?? 0)
                      .toDouble();
                  return BarChartGroupData(
                    x: e.key,
                    barRods: [
                      BarChartRodData(
                        toY: qty,
                        color: AppTheme.accentColor,
                        width: 16,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(4),
                          topRight: Radius.circular(4),
                        ),
                      ),
                    ],
                  );
                }).toList(),
              ),
            ),
          ),
          const SizedBox(height: 24),
          DataTable(
            columnSpacing: 20,
            columns: const [
              DataColumn(label: Text('المنتج')),
              DataColumn(label: Text('الكمية')),
              DataColumn(label: Text('الإيرادات')),
            ],
            rows: products
                .map(
                  (p) => DataRow(
                    cells: [
                      DataCell(Text(p['productName'] as String? ?? '')),
                      DataCell(
                        Text('${(p['_sum'] as Map?)?['quantity'] ?? 0}'),
                      ),
                      DataCell(
                        Text(
                          Formatters.formatCurrency(
                            ((p['_sum'] as Map?)?['totalPrice'] ?? 0)
                                .toDouble(),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }

  // ============ CUSTOMERS TAB ============
  Widget _buildCustomersTab() {
    if (_customersData == null) {
      return const Center(
        child: Text(
          'لا توجد بيانات في هذه الفترة',
          style: TextStyle(color: Colors.grey),
        ),
      );
    }
    final customers = (_customersData!['customers'] as List?) ?? [];
    if (customers.isEmpty) return const Center(child: Text('لا يوجد عملاء'));
    final rawMaxSpent = customers.fold<double>(
      0,
      (max, c) => (c['totalSpent'] ?? 0) > max
          ? (c['totalSpent'] as num).toDouble()
          : max,
    );
    final maxSpent = rawMaxSpent > 0 ? rawMaxSpent : 1.0;
    final top5 = customers.take(5).toList();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (top5.isNotEmpty)
            SizedBox(
              height: 250,
              child: BarChart(
                BarChartData(
                  alignment: BarChartAlignment.spaceAround,
                  maxY: maxSpent * 1.2,
                  barTouchData: const BarTouchData(enabled: true),
                  titlesData: FlTitlesData(
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 40,
                        getTitlesWidget: (v, _) => Text(
                          '${v.toInt()}',
                          style: const TextStyle(fontSize: 10),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        getTitlesWidget: (v, _) {
                          final idx = v.toInt();
                          if (idx < 0 || idx >= top5.length) {
                            return const SizedBox();
                          }
                          final name = top5[idx]['name'] as String? ?? '';
                          return Text(
                            name.length > 6
                                ? '${name.substring(0, 6)}..'
                                : name,
                            style: const TextStyle(fontSize: 9),
                          );
                        },
                      ),
                    ),
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  barGroups: top5.asMap().entries.map((e) {
                    final spent =
                        (e.value['totalSpent'] as num?)?.toDouble() ?? 0;
                    return BarChartGroupData(
                      x: e.key,
                      barRods: [
                        BarChartRodData(
                          toY: spent,
                          color: Colors.green,
                          width: 20,
                          borderRadius: const BorderRadius.only(
                            topLeft: Radius.circular(4),
                            topRight: Radius.circular(4),
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),
          const SizedBox(height: 24),
          DataTable(
            columnSpacing: 20,
            columns: const [
              DataColumn(label: Text('العميل')),
              DataColumn(label: Text('الهاتف')),
              DataColumn(label: Text('الطلبات')),
              DataColumn(label: Text('المشتريات')),
            ],
            rows: customers
                .map(
                  (c) => DataRow(
                    cells: [
                      DataCell(Text(c['name'] as String? ?? '')),
                      DataCell(Text(c['phone'] as String? ?? '')),
                      DataCell(Text('${c['totalOrders'] ?? 0}')),
                      DataCell(
                        Text(
                          Formatters.formatCurrency(
                            (c['totalSpent'] ?? 0).toDouble(),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }

  // ============ AREAS TAB ============
  Widget _buildAreasTab() {
    if (_areasData == null) {
      return const Center(
        child: Text(
          'لا توجد بيانات في هذه الفترة',
          style: TextStyle(color: Colors.grey),
        ),
      );
    }
    final areas = (_areasData!['areas'] as List?) ?? [];
    if (areas.isEmpty) return const Center(child: Text('لا توجد مناطق'));
    final rawMaxRev = areas.fold<double>(
      0,
      (max, a) => (a['totalRevenue'] ?? 0) > max
          ? (a['totalRevenue'] as num).toDouble()
          : max,
    );
    final maxRev = rawMaxRev > 0 ? rawMaxRev : 1.0;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 250,
            child: BarChart(
              BarChartData(
                alignment: BarChartAlignment.spaceAround,
                maxY: maxRev * 1.2,
                barTouchData: const BarTouchData(enabled: true),
                titlesData: FlTitlesData(
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 40,
                      getTitlesWidget: (v, _) => Text(
                        '${v.toInt()}',
                        style: const TextStyle(fontSize: 10),
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      getTitlesWidget: (v, _) {
                        final idx = v.toInt();
                        if (idx < 0 || idx >= areas.length) {
                          return const SizedBox();
                        }
                        final name = areas[idx]['name'] as String? ?? '';
                        return Text(
                          name.length > 6 ? '${name.substring(0, 6)}..' : name,
                          style: const TextStyle(fontSize: 9),
                        );
                      },
                    ),
                  ),
                  topTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                ),
                borderData: FlBorderData(show: false),
                barGroups: areas.asMap().entries.map((e) {
                  final rev =
                      (e.value['totalRevenue'] as num?)?.toDouble() ?? 0;
                  return BarChartGroupData(
                    x: e.key,
                    barRods: [
                      BarChartRodData(
                        toY: rev,
                        color: Colors.teal,
                        width: 20,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(4),
                          topRight: Radius.circular(4),
                        ),
                      ),
                    ],
                  );
                }).toList(),
              ),
            ),
          ),
          const SizedBox(height: 24),
          DataTable(
            columnSpacing: 20,
            columns: const [
              DataColumn(label: Text('المنطقة')),
              DataColumn(label: Text('الطلبات')),
              DataColumn(label: Text('الإيرادات')),
              DataColumn(label: Text('رسوم التوصيل')),
            ],
            rows: areas
                .map(
                  (a) => DataRow(
                    cells: [
                      DataCell(Text(a['name'] as String? ?? '')),
                      DataCell(Text('${a['totalOrders'] ?? 0}')),
                      DataCell(
                        Text(
                          Formatters.formatCurrency(
                            (a['totalRevenue'] ?? 0).toDouble(),
                          ),
                        ),
                      ),
                      DataCell(
                        Text(
                          Formatters.formatCurrency(
                            (a['totalDeliveryFees'] ?? 0).toDouble(),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }
}

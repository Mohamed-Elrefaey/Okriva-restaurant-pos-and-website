import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/utils/formatters.dart';
import 'package:restaurant_system/services/local_database.dart';
import 'package:restaurant_system/services/report_export_service.dart';
import 'package:restaurant_system/services/report_excel_service.dart';
import 'package:restaurant_system/services/report_docx_service.dart';
import 'package:restaurant_system/providers/branch_provider.dart';
import 'package:restaurant_system/widgets/branch_tab_wrapper.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});
  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  DateTime _startDate = DateTime.now().subtract(const Duration(days: 30));
  DateTime _endDate = DateTime.now();
  bool _compareMode = false;
  bool _isLoading = false;

  Map<String, dynamic>? _dashboardData;
  Map<String, dynamic>? _productsData;
  Map<String, dynamic>? _customersData;
  Map<String, dynamic>? _areasData;

  String? _error;

  final List<String> _reportTypes = ['المبيعات', 'المنتجات', 'العملاء', 'المناطق'];

  BranchProvider? _branchProvider;
  String? _lastBranchId;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) _loadCurrentTab();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadCurrentTab());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bp = Provider.of<BranchProvider>(context, listen: false);
    if (_branchProvider != bp) {
      _branchProvider?.removeListener(_onBranchChanged);
      _branchProvider = bp;
      _branchProvider!.addListener(_onBranchChanged);
      _lastBranchId = bp.currentBranchId;
    }
  }

  void _onBranchChanged() {
    final id = _branchProvider?.currentBranchId;
    if (id == null || id == _lastBranchId) return;
    _lastBranchId = id;
    if (mounted) _loadCurrentTab();
  }

  @override
  void dispose() {
    _branchProvider?.removeListener(_onBranchChanged);
    _tabController.dispose();
    super.dispose();
  }

  String get _branchId => _lastBranchId ?? _branchProvider?.currentBranchId ?? '';

  Future<void> _loadCurrentTab() async {
    setState(() { _isLoading = true; _error = null; });
    try {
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

  Future<void> _loadDashboard() async {
    final id = _branchId;
    if (id.isEmpty) { _dashboardData = null; return; }
    _dashboardData = await LocalDatabase.getReportsDashboard(id, _startDate, _endDate);
  }

  Future<void> _loadProducts() async {
    final id = _branchId;
    if (id.isEmpty) { _productsData = null; return; }
    _productsData = await LocalDatabase.getReportsProducts(id, _startDate, _endDate);
  }

  Future<void> _loadCustomers() async {
    final id = _branchId;
    if (id.isEmpty) { _customersData = null; return; }
    _customersData = await LocalDatabase.getReportsCustomers(id, _startDate, _endDate);
  }

  Future<void> _loadAreas() async {
    final id = _branchId;
    if (id.isEmpty) { _areasData = null; return; }
    _areasData = await LocalDatabase.getReportsAreas(id, _startDate, _endDate);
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
      _endDate = DateTime(picked.end.year, picked.end.month, picked.end.day, 23, 59, 59, 999);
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
    return BranchTabWrapper(builder: (branchId) => _buildContent(branchId));
  }

  // ── Export Dialog ──────────────────────────────────────────────

  Future<void> _showExportDialog() async {
    if (!mounted) return;
    final screenCtx = context;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    DateTime exportStart = today.subtract(const Duration(days: 6));
    DateTime exportEnd = today;
    bool isExporting = false;
    String exportFormat = 'excel'; // 'csv' | 'excel' | 'docx'

    void applyPreset(String preset, StateSetter setDs) {
      switch (preset) {
        case 'today':
          setDs(() { exportStart = today; exportEnd = today; });
        case 'yesterday':
          final y = today.subtract(const Duration(days: 1));
          setDs(() { exportStart = y; exportEnd = y; });
        case '7days':
          setDs(() {
            exportStart = today.subtract(const Duration(days: 6));
            exportEnd = today;
          });
        case '30days':
          setDs(() {
            exportStart = today.subtract(const Duration(days: 29));
            exportEnd = today;
          });
        case 'thisMonth':
          setDs(() {
            exportStart = DateTime(now.year, now.month, 1);
            exportEnd = today;
          });
        case 'lastMonth':
          setDs(() {
            exportStart = DateTime(now.year, now.month - 1, 1);
            exportEnd = DateTime(now.year, now.month, 0);
          });
      }
    }

    await showDialog<void>(
      context: screenCtx,
      barrierDismissible: true,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (_, setDialogState) {
          final dateFmt = DateFormat('dd/MM/yyyy');
          final isValid = !exportEnd.isBefore(exportStart);
          final days = isValid
              ? exportEnd.difference(exportStart).inDays + 1
              : 0;
          final tooLarge = days > 366;

          Future<void> doExport() async {
            if (!isValid || tooLarge) return;
            final branchId =
                screenCtx.read<BranchProvider>().currentBranchId;
            if (branchId == null || branchId.isEmpty) {
              ScaffoldMessenger.of(screenCtx).showSnackBar(
                const SnackBar(
                  content: Text('لم يتم اختيار فرع'),
                  backgroundColor: Colors.red,
                ),
              );
              return;
            }
            setDialogState(() => isExporting = true);
            try {
              switch (exportFormat) {
                case 'excel':
                  await ReportExcelService.exportExcel(
                    branchId: branchId,
                    startDate: exportStart,
                    endDate: exportEnd,
                  );
                case 'docx':
                  await ReportDocxService.exportDocx(
                    branchId: branchId,
                    startDate: exportStart,
                    endDate: exportEnd,
                  );
                default:
                  await ReportExportService.exportRangeReport(
                    branchId: branchId,
                    startDate: exportStart,
                    endDate: exportEnd,
                  );
              }
              if (dialogCtx.mounted) Navigator.pop(dialogCtx);
            } catch (e) {
              setDialogState(() => isExporting = false);
              if (screenCtx.mounted) {
                ScaffoldMessenger.of(screenCtx).showSnackBar(
                  SnackBar(
                    content: Text('فشل التصدير: $e'),
                    backgroundColor: Colors.red,
                  ),
                );
              }
            }
          }

          // ── Date field widget ────────────────────────────────
          Widget datePicker({
            required String label,
            required DateTime date,
            required DateTime firstDate,
            required Future<void> Function() onTap,
          }) {
            return InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: isExporting ? null : onTap,
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.grey.shade400),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                          fontSize: 11, color: Colors.grey[600]),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(Icons.calendar_today, size: 15),
                        const SizedBox(width: 6),
                        Text(
                          dateFmt.format(date),
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 13),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }

          // ── Quick-select chip ────────────────────────────────
          Widget quickChip(String label, String preset) => ActionChip(
                label: Text(label,
                    style: const TextStyle(fontSize: 11)),
                onPressed: isExporting
                    ? null
                    : () => applyPreset(preset, setDialogState),
                visualDensity: VisualDensity.compact,
                padding:
                    const EdgeInsets.symmetric(horizontal: 4),
              );

          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Row(
                children: [
                  Icon(Icons.file_download, size: 20),
                  SizedBox(width: 8),
                  Text('تصدير التقارير'),
                ],
              ),
              content: SizedBox(
                width: 460,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── Date pickers ─────────────────────────────
                    const Text(
                      'الفترة الزمنية:',
                      style: TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: datePicker(
                            label: 'من تاريخ',
                            date: exportStart,
                            firstDate: DateTime(2020),
                            onTap: () async {
                              final picked = await showDatePicker(
                                context: screenCtx,
                                initialDate: exportStart,
                                firstDate: DateTime(2020),
                                lastDate: DateTime.now(),
                                locale: const Locale('ar'),
                              );
                              if (picked != null) {
                                setDialogState(() {
                                  exportStart = picked;
                                  if (exportEnd.isBefore(exportStart)) {
                                    exportEnd = exportStart;
                                  }
                                });
                              }
                            },
                          ),
                        ),
                        Padding(
                          padding:
                              const EdgeInsets.symmetric(horizontal: 8),
                          child: Icon(Icons.arrow_back,
                              size: 16, color: Colors.grey[400]),
                        ),
                        Expanded(
                          child: datePicker(
                            label: 'إلى تاريخ',
                            date: exportEnd,
                            firstDate: exportStart,
                            onTap: () async {
                              final init = exportEnd
                                      .isBefore(exportStart)
                                  ? exportStart
                                  : exportEnd;
                              final picked = await showDatePicker(
                                context: screenCtx,
                                initialDate: init,
                                firstDate: exportStart,
                                lastDate: DateTime.now(),
                                locale: const Locale('ar'),
                              );
                              if (picked != null) {
                                setDialogState(
                                    () => exportEnd = picked);
                              }
                            },
                          ),
                        ),
                      ],
                    ),

                    // ── Validation / range info ──────────────────
                    const SizedBox(height: 6),
                    if (!isValid)
                      Text(
                        'تاريخ الانتهاء يجب أن يكون بعد تاريخ البداية',
                        style: TextStyle(
                            color: Colors.red[700], fontSize: 12),
                      )
                    else if (tooLarge)
                      Text(
                        'الفترة الزمنية لا يمكن أن تتجاوز 366 يوماً (اخترت $days يوماً)',
                        style: TextStyle(
                            color: Colors.red[700], fontSize: 12),
                      )
                    else
                      Text(
                        'الفترة المختارة: $days ${days == 1 ? 'يوم' : 'أيام'}',
                        style: TextStyle(
                            fontSize: 11, color: Colors.grey[600]),
                      ),

                    const SizedBox(height: 14),

                    // ── Quick select ─────────────────────────────
                    const Text(
                      'اختيار سريع:',
                      style: TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        quickChip('اليوم', 'today'),
                        quickChip('أمس', 'yesterday'),
                        quickChip('آخر 7 أيام', '7days'),
                        quickChip('آخر 30 يوم', '30days'),
                        quickChip('هذا الشهر', 'thisMonth'),
                        quickChip('الشهر الماضي', 'lastMonth'),
                      ],
                    ),

                    const SizedBox(height: 14),

                    // ── Format selector ──────────────────────────
                    const Text(
                      'صيغة التصدير:',
                      style: TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        _formatRadio('Excel (.xlsx)', 'excel', exportFormat,
                            isExporting, (v) => setDialogState(() => exportFormat = v!),
                            Icons.table_chart),
                        const SizedBox(width: 8),
                        _formatRadio('Word (.docx)', 'docx', exportFormat,
                            isExporting, (v) => setDialogState(() => exportFormat = v!),
                            Icons.description),
                        const SizedBox(width: 8),
                        _formatRadio('CSV', 'csv', exportFormat,
                            isExporting, (v) => setDialogState(() => exportFormat = v!),
                            Icons.grid_on),
                      ],
                    ),

                    const SizedBox(height: 14),

                    // ── Info banner ──────────────────────────────
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.blue.withAlpha(20),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                            color: Colors.blue.withAlpha(40)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.info_outline,
                              size: 16, color: Colors.blue),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              exportFormat == 'excel'
                                  ? 'Excel: 4 أوراق (ملخص، طلبات، منتجات، تفاصيل). يعمل بدون إنترنت.'
                                  : exportFormat == 'docx'
                                      ? 'Word: تقرير احترافي مع كل تفاصيل الطلبات. يعمل بدون إنترنت.'
                                      : 'CSV: جدول بسيط يُفتح في أي برنامج. يعمل بدون إنترنت.',
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.blue),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              actionsAlignment: MainAxisAlignment.spaceBetween,
              actions: [
                TextButton(
                  onPressed: isExporting
                      ? null
                      : () => Navigator.pop(dialogCtx),
                  child: const Text('إلغاء'),
                ),
                ElevatedButton.icon(
                  onPressed:
                      (isExporting || !isValid || tooLarge)
                          ? null
                          : doExport,
                  icon: isExporting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white),
                        )
                      : const Icon(Icons.download, size: 18),
                  label: Text(
                      isExporting ? 'جارٍ التصدير...' : 'تصدير'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  static Widget _formatRadio(
    String label,
    String value,
    String groupValue,
    bool disabled,
    ValueChanged<String?> onChanged,
    IconData icon,
  ) {
    final selected = value == groupValue;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: disabled ? null : () => onChanged(value),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? Colors.blue.withAlpha(25)
                : Colors.transparent,
            border: Border.all(
              color: selected ? Colors.blue : Colors.grey.shade300,
              width: selected ? 1.5 : 1,
            ),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                size: 16,
                color: selected ? Colors.blue : Colors.grey[500],
              ),
              Icon(icon, size: 15,
                  color: selected ? Colors.blue : Colors.grey[600]),
              const SizedBox(width: 4),
              Flexible(
                child: Text(label,
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: selected
                            ? FontWeight.bold
                            : FontWeight.normal,
                        color: selected ? Colors.blue : null),
                    overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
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
          Expanded(child: Center(child: Text('خطأ: $_error', style: const TextStyle(color: Colors.red))))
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
          Text('التقارير', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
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
            label: Text('${_startDate.toIso8601String().split('T')[0]} - ${_endDate.toIso8601String().split('T')[0]}'),
            style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6)),
          ),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.file_download, size: 20),
            onPressed: _showExportDialog,
            tooltip: 'تصدير تقرير',
          ),
          IconButton(
            icon: Icon(Icons.compare_arrows, size: 20, color: _compareMode ? AppTheme.primaryColor : null),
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
    if (_dashboardData == null) return const Center(child: Text('لا توجد بيانات في هذه الفترة', style: TextStyle(color: Colors.grey)));
    if (_dashboardData!['error'] != null) return Center(child: Text('خطأ: ${_dashboardData!['error']}', style: const TextStyle(color: Colors.red)));
    final summary = _dashboardData!['summary'] as Map<String, dynamic>?;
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
        ],
      ),
    );
  }

  Widget _buildSummaryCards(Map<String, dynamic> summary) {
    return Wrap(
      spacing: 16,
      runSpacing: 16,
      children: [
        _summaryCard('إجمالي الطلبات', '${summary['totalOrders'] ?? 0}', Icons.receipt_long, Colors.blue),
        _summaryCard('الإيرادات', Formatters.formatCurrency((summary['totalRevenue'] ?? 0).toDouble()), Icons.currency_pound, Colors.green),
        _summaryCard('المدفوع', Formatters.formatCurrency((summary['totalPaid'] ?? 0).toDouble()), Icons.check_circle, AppTheme.successColor),
        _summaryCard('غير المدفوع', Formatters.formatCurrency((summary['totalUnpaid'] ?? 0).toDouble()), Icons.pending, Colors.orange),
        _summaryCard('متوسط الطلب', Formatters.formatCurrency((summary['avgOrderValue'] ?? 0).toDouble()), Icons.trending_up, Colors.purple),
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
                    decoration: BoxDecoration(color: color.withAlpha(26), borderRadius: BorderRadius.circular(8)),
                    child: Icon(icon, color: color, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: color)),
              const SizedBox(height: 4),
              Text(title, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHourlyChart(List hourlySales) {
    if (hourlySales.isEmpty) return const Card(child: Center(child: Text('لا توجد بيانات')));
    final rawMaxY = hourlySales.fold<double>(0, (max, h) => (h['revenue'] ?? 0) > max ? (h['revenue'] as num).toDouble() : max);
    final maxY = rawMaxY > 0 ? rawMaxY : 1.0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('المبيعات حسب الساعة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 16),
            SizedBox(
              height: 250,
              child: BarChart(
                BarChartData(
                  alignment: BarChartAlignment.spaceAround,
                  maxY: maxY * 1.2,
                  barTouchData: BarTouchData(enabled: true),
                  titlesData: FlTitlesData(
                    leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 40, getTitlesWidget: (v, _) => Text('${v.toInt()}', style: const TextStyle(fontSize: 10)))),
                    bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, getTitlesWidget: (v, _) {
                      final idx = v.toInt();
                      if (idx < 0 || idx >= hourlySales.length) return const SizedBox();
                      return Text('${hourlySales[idx]['hour']}', style: const TextStyle(fontSize: 9));
                    })),
                    topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  ),
                  borderData: FlBorderData(show: false),
                  barGroups: hourlySales.asMap().entries.map((e) {
                    final revenue = (e.value['revenue'] as num?)?.toDouble() ?? 0;
                    return BarChartGroupData(x: e.key, barRods: [
                      BarChartRodData(toY: revenue, color: AppTheme.primaryColor, width: 14, borderRadius: const BorderRadius.only(topLeft: Radius.circular(4), topRight: Radius.circular(4))),
                    ]);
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
    if (ordersByType.isEmpty) return const Card(child: Center(child: Text('لا توجد بيانات')));
    final colors = [AppTheme.primaryColor, AppTheme.successColor, AppTheme.accentColor, Colors.orange];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('الطلبات حسب النوع', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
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
                      titleStyle: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.bold),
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
    if (dailySales.isEmpty) return const Card(child: Center(child: Text('لا توجد بيانات يومية')));
    final rawMaxY = dailySales.fold<double>(0, (max, d) => (d['revenue'] ?? 0) > max ? (d['revenue'] as num).toDouble() : max);
    final maxY = rawMaxY > 0 ? rawMaxY : 1.0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('المبيعات اليومية', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 16),
            SizedBox(
              height: 200,
              child: LineChart(
                LineChartData(
                  minY: 0,
                  maxY: maxY * 1.2,
                  gridData: FlGridData(show: true, drawVerticalLine: false, horizontalInterval: maxY / 4 > 0 ? maxY / 4 : 1.0),
                  titlesData: FlTitlesData(
                    leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 40, getTitlesWidget: (v, _) => Text('${v.toInt()}', style: const TextStyle(fontSize: 10)))),
                    bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, interval: 1, getTitlesWidget: (v, _) {
                      final idx = v.toInt();
                      if (idx < 0 || idx >= dailySales.length) return const SizedBox();
                      final date = dailySales[idx]['date'] as String? ?? '';
                      return Text(date.length >= 5 ? date.substring(5) : date, style: const TextStyle(fontSize: 9));
                    })),
                    topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  ),
                  borderData: FlBorderData(show: false),
                  lineBarsData: [
                    LineChartBarData(
                      spots: dailySales.asMap().entries.map((e) => FlSpot(e.key.toDouble(), (e.value['revenue'] as num?)?.toDouble() ?? 0)).toList(),
                      isCurved: true,
                      color: AppTheme.primaryColor,
                      barWidth: 3,
                      dotData: const FlDotData(show: true),
                      belowBarData: BarAreaData(show: true, color: AppTheme.primaryColor.withAlpha(30)),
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
            const Text('الطلبات حسب الحالة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 12),
            DataTable(
              columnSpacing: 40,
              columns: const [
                DataColumn(label: Text('الحالة')),
                DataColumn(label: Text('العدد')),
                DataColumn(label: Text('الإجمالي')),
              ],
              rows: ordersByStatus.map((s) => DataRow(cells: [
                DataCell(Text(s['status'] as String? ?? '')),
                DataCell(Text('${s['_count'] ?? 0}')),
                DataCell(Text(Formatters.formatCurrency(((s['_sum'] as Map?)?['total'] ?? 0).toDouble()))),
              ])).toList(),
            ),
          ],
        ),
      ),
    );
  }

  // ============ PRODUCTS TAB ============
  Widget _buildProductsTab() {
    if (_productsData == null) return const Center(child: Text('لا توجد بيانات في هذه الفترة', style: TextStyle(color: Colors.grey)));
    final products = (_productsData!['products'] as List?) ?? [];
    if (products.isEmpty) return const Center(child: Text('لا توجد منتجات'));
    final rawMaxQty = products.fold<int>(0, (max, p) => ((p['_sum'] as Map?)?['quantity'] ?? 0) > max ? ((p['_sum'] as Map?)?['quantity'] as num?)?.toInt() ?? 0 : max);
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
                barTouchData: BarTouchData(enabled: true),
                titlesData: FlTitlesData(
                  leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 30, getTitlesWidget: (v, _) => Text('${v.toInt()}', style: const TextStyle(fontSize: 10)))),
                  bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, getTitlesWidget: (v, _) {
                    final idx = v.toInt();
                    if (idx < 0 || idx >= products.length) return const SizedBox();
                    final name = products[idx]['productName'] as String? ?? '';
                    return Text(name.length > 8 ? '${name.substring(0, 8)}..' : name, style: const TextStyle(fontSize: 9));
                  })),
                  topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                ),
                borderData: FlBorderData(show: false),
                barGroups: products.asMap().entries.map((e) {
                  final qty = ((e.value['_sum'] as Map?)?['quantity'] ?? 0).toDouble();
                  return BarChartGroupData(x: e.key, barRods: [
                    BarChartRodData(toY: qty, color: AppTheme.accentColor, width: 16, borderRadius: const BorderRadius.only(topLeft: Radius.circular(4), topRight: Radius.circular(4))),
                  ]);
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
            rows: products.map((p) => DataRow(cells: [
              DataCell(Text(p['productName'] as String? ?? '')),
              DataCell(Text('${(p['_sum'] as Map?)?['quantity'] ?? 0}')),
              DataCell(Text(Formatters.formatCurrency(((p['_sum'] as Map?)?['totalPrice'] ?? 0).toDouble()))),
            ])).toList(),
          ),
        ],
      ),
    );
  }

  // ============ CUSTOMERS TAB ============
  Widget _buildCustomersTab() {
    if (_customersData == null) return const Center(child: Text('لا توجد بيانات في هذه الفترة', style: TextStyle(color: Colors.grey)));
    final customers = (_customersData!['customers'] as List?) ?? [];
    if (customers.isEmpty) return const Center(child: Text('لا يوجد عملاء'));
    final rawMaxSpent = customers.fold<double>(0, (max, c) => (c['totalSpent'] ?? 0) > max ? (c['totalSpent'] as num).toDouble() : max);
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
                  barTouchData: BarTouchData(enabled: true),
                  titlesData: FlTitlesData(
                    leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 40, getTitlesWidget: (v, _) => Text('${v.toInt()}', style: const TextStyle(fontSize: 10)))),
                    bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, getTitlesWidget: (v, _) {
                      final idx = v.toInt();
                      if (idx < 0 || idx >= top5.length) return const SizedBox();
                      final name = top5[idx]['name'] as String? ?? '';
                      return Text(name.length > 6 ? '${name.substring(0, 6)}..' : name, style: const TextStyle(fontSize: 9));
                    })),
                    topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  ),
                  borderData: FlBorderData(show: false),
                  barGroups: top5.asMap().entries.map((e) {
                    final spent = (e.value['totalSpent'] as num?)?.toDouble() ?? 0;
                    return BarChartGroupData(x: e.key, barRods: [
                      BarChartRodData(toY: spent, color: Colors.green, width: 20, borderRadius: const BorderRadius.only(topLeft: Radius.circular(4), topRight: Radius.circular(4))),
                    ]);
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
            rows: customers.map((c) => DataRow(cells: [
              DataCell(Text(c['name'] as String? ?? '')),
              DataCell(Text(c['phone'] as String? ?? '')),
              DataCell(Text('${c['totalOrders'] ?? 0}')),
              DataCell(Text(Formatters.formatCurrency((c['totalSpent'] ?? 0).toDouble()))),
            ])).toList(),
          ),
        ],
      ),
    );
  }

  // ============ AREAS TAB ============
  Widget _buildAreasTab() {
    if (_areasData == null) return const Center(child: Text('لا توجد بيانات في هذه الفترة', style: TextStyle(color: Colors.grey)));
    final areas = (_areasData!['areas'] as List?) ?? [];
    if (areas.isEmpty) return const Center(child: Text('لا توجد مناطق'));
    final rawMaxRev = areas.fold<double>(0, (max, a) => (a['totalRevenue'] ?? 0) > max ? (a['totalRevenue'] as num).toDouble() : max);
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
                barTouchData: BarTouchData(enabled: true),
                titlesData: FlTitlesData(
                  leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 40, getTitlesWidget: (v, _) => Text('${v.toInt()}', style: const TextStyle(fontSize: 10)))),
                  bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, getTitlesWidget: (v, _) {
                    final idx = v.toInt();
                    if (idx < 0 || idx >= areas.length) return const SizedBox();
                    final name = areas[idx]['name'] as String? ?? '';
                    return Text(name.length > 6 ? '${name.substring(0, 6)}..' : name, style: const TextStyle(fontSize: 9));
                  })),
                  topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                ),
                borderData: FlBorderData(show: false),
                barGroups: areas.asMap().entries.map((e) {
                  final rev = (e.value['totalRevenue'] as num?)?.toDouble() ?? 0;
                  return BarChartGroupData(x: e.key, barRods: [
                    BarChartRodData(toY: rev, color: Colors.teal, width: 20, borderRadius: const BorderRadius.only(topLeft: Radius.circular(4), topRight: Radius.circular(4))),
                  ]);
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
            rows: areas.map((a) => DataRow(cells: [
              DataCell(Text(a['name'] as String? ?? '')),
              DataCell(Text('${a['totalOrders'] ?? 0}')),
              DataCell(Text(Formatters.formatCurrency((a['totalRevenue'] ?? 0).toDouble()))),
              DataCell(Text(Formatters.formatCurrency((a['totalDeliveryFees'] ?? 0).toDouble()))),
            ])).toList(),
          ),
        ],
      ),
    );
  }
}

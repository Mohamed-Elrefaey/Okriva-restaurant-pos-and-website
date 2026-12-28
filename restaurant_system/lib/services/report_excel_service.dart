import 'dart:io';
import 'package:excel/excel.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:path_provider/path_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'local_database.dart';
import 'package:quickserve_shared/utils/log.dart';

class ReportExcelService {
  static final _dateFmt = DateFormat('dd/MM/yyyy');
  static final _timeFmt = DateFormat('HH:mm');

  // ── Colours (ARGB: FF = fully opaque) ────────────────────────────
  static final _cPrimary = ExcelColor.fromHexString('FF1565C0');
  static final _cHeader = ExcelColor.fromHexString('FF1976D2');
  static final _cSubHeader = ExcelColor.fromHexString('FFE3F2FD');
  static final _cAlt = ExcelColor.fromHexString('FFF5F5F5');
  static final _cTotals = ExcelColor.fromHexString('FFBBDEFB');
  static final _cGreen = ExcelColor.fromHexString('FF2E7D32');
  static final _cRed = ExcelColor.fromHexString('FFC62828');
  static final _cGrey = ExcelColor.fromHexString('FF757575');

  // ── Public entry point ────────────────────────────────────────────

  static Future<String> exportExcel({
    required String branchId,
    required DateTime startDate,
    required DateTime endDate,
    bool includeOrders = true,
    bool includeProducts = true,
    bool includeRevenue = true,
    bool includeExpenses = true,
  }) async {
    final start = DateTime(startDate.year, startDate.month, startDate.day);
    final end = DateTime(
      endDate.year,
      endDate.month,
      endDate.day,
    ).add(const Duration(days: 1));

    final orders = await _queryOrders(branchId, start, end);
    final products = includeProducts
        ? await _queryProductSummary(branchId, start, end)
        : <Map<String, dynamic>>[];
    final expenses = await LocalDatabase.getExpenses(
      branchId: branchId,
      startDate: startDate,
      endDate: endDate,
    );

    final excel = Excel.createExcel();

    _buildSummarySheet(excel, orders, products, expenses, startDate, endDate);
    if (includeOrders) _buildRevenueDetailSheet(excel, orders);
    if (includeProducts) _buildProductsSoldSheet(excel, products);
    if (includeExpenses) _buildExpensesDetailSheet(excel, expenses);

    if (excel.sheets.containsKey('Sheet1')) excel.delete('Sheet1');

    final bytes = excel.save();
    if (bytes == null) throw Exception('فشل إنشاء ملف Excel');

    final fileFmt = DateFormat('yyyy-MM-dd');
    final filename =
        'report_${fileFmt.format(startDate)}_to_${fileFmt.format(endDate)}.xlsx';
    return _saveFile(bytes, filename);
  }

  // ── SQL Queries ───────────────────────────────────────────────────

  static Future<List<Map<String, dynamic>>> _queryOrders(
    String branchId,
    DateTime start,
    DateTime end,
  ) async {
    final db = await OfflineDatabaseService.database;
    return db.rawQuery(
      '''
      SELECT id, order_number, type, status, source,
             customer_name, customer_phone, delivery_address,
             subtotal, delivery_fee, total,
             is_paid, created_at, table_number, notes
      FROM "order"
      WHERE restaurant_id = ?
        AND (deleted IS NULL OR deleted = 0)
        AND created_at >= ?
        AND created_at < ?
      ORDER BY created_at ASC
    ''',
      [branchId, start.toIso8601String(), end.toIso8601String()],
    );
  }

  static Future<List<Map<String, dynamic>>> _queryProductSummary(
    String branchId,
    DateTime start,
    DateTime end,
  ) async {
    final db = await OfflineDatabaseService.database;
    return db.rawQuery(
      '''
      SELECT oi.product_name, oi.size_name,
             SUM(oi.quantity)    AS total_quantity,
             AVG(oi.unit_price)  AS avg_unit_price,
             SUM(oi.total_price) AS total_revenue
      FROM order_item oi
      INNER JOIN "order" o ON oi.order_id = o.id
      WHERE o.restaurant_id = ?
        AND (o.deleted IS NULL OR o.deleted = 0)
        AND UPPER(COALESCE(o.status, '')) NOT IN ('CANCELLED', 'REJECTED')
        AND o.created_at >= ?
        AND o.created_at < ?
      GROUP BY oi.product_name, oi.size_name
      ORDER BY total_revenue DESC
    ''',
      [branchId, start.toIso8601String(), end.toIso8601String()],
    );
  }

  // ── Sheet 1: ملخص ─────────────────────────────────────────────────

  static void _buildSummarySheet(
    Excel excel,
    List<Map<String, dynamic>> orders,
    List<Map<String, dynamic>> products,
    List<Map<String, dynamic>> expenses,
    DateTime startDate,
    DateTime endDate,
  ) {
    final sheet = excel['ملخص'];

    final revenueOrders = orders.where((o) {
      final status = (o['status'] as String? ?? '').trim().toUpperCase();
      return status != 'CANCELLED' && status != 'REJECTED';
    }).toList();
    final totalOrders = orders.length;
    final totalRevenue = revenueOrders.fold<double>(
      0,
      (s, o) => s + ((o['total'] as num?) ?? 0).toDouble(),
    );
    final totalDelivery = revenueOrders.fold<double>(
      0,
      (s, o) => s + ((o['delivery_fee'] as num?) ?? 0).toDouble(),
    );
    final avgOrder = revenueOrders.isNotEmpty
        ? totalRevenue / revenueOrders.length
        : 0.0;
    final paidCount = revenueOrders.where((o) => o['is_paid'] == 1).length;
    final deliveryCount = orders.where((o) => o['type'] == 'DELIVERY').length;
    final dineInCount = orders.where((o) => o['type'] == 'DINE_IN').length;
    final pickupCount = orders
        .where((o) => (o['type'] as String? ?? '').contains('PICKUP'))
        .length;
    final posCount = orders.where((o) => o['source'] == 'POS').length;
    final webCount = orders.where((o) => o['source'] == 'WEB').length;
    final completedCount = orders
        .where((o) => o['status'] == 'COMPLETED')
        .length;
    final cancelledCount = orders
        .where((o) => o['status'] == 'CANCELLED' || o['status'] == 'REJECTED')
        .length;

    final titleStyle = CellStyle(
      bold: true,
      fontSize: 18,
      fontColorHex: _cPrimary,
      horizontalAlign: HorizontalAlign.Center,
    );
    final subtitleStyle = CellStyle(
      fontSize: 11,
      fontColorHex: _cGrey,
      horizontalAlign: HorizontalAlign.Center,
    );
    final sectionStyle = CellStyle(
      bold: true,
      fontSize: 12,
      fontColorHex: ExcelColor.white,
      backgroundColorHex: _cHeader,
      horizontalAlign: HorizontalAlign.Center,
      leftBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: _cHeader,
      ),
      rightBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: _cHeader,
      ),
      topBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: _cHeader,
      ),
      bottomBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: _cHeader,
      ),
    );
    final labelStyle = CellStyle(
      bold: true,
      backgroundColorHex: _cSubHeader,
      leftBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
      ),
      rightBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
      ),
      topBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
      ),
      bottomBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
      ),
    );
    final valueStyle = CellStyle(
      leftBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
      ),
      rightBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
      ),
      topBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
      ),
      bottomBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
      ),
    );

    int r = 0;

    // Title block
    _cell(sheet, r, 0, 'تقرير المبيعات', titleStyle);
    sheet.merge(_idx(r, 0), _idx(r, 2));
    r++;
    _cell(
      sheet,
      r,
      0,
      'الفترة: ${_dateFmt.format(startDate)} – ${_dateFmt.format(endDate)}',
      subtitleStyle,
    );
    sheet.merge(_idx(r, 0), _idx(r, 2));
    r++;
    _cell(
      sheet,
      r,
      0,
      'تاريخ الإنشاء: ${DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now())}',
      subtitleStyle,
    );
    sheet.merge(_idx(r, 0), _idx(r, 2));
    r += 2;

    void section(String title) {
      _cell(sheet, r, 0, title, sectionStyle);
      _cell(sheet, r, 1, '', sectionStyle);
      _cell(sheet, r, 2, '', sectionStyle);
    }

    void row(String label, String value, {bool alt = false}) {
      final vs = alt
          ? CellStyle(
              backgroundColorHex: _cAlt,
              leftBorder: Border(
                borderStyle: BorderStyle.Thin,
                borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
              ),
              rightBorder: Border(
                borderStyle: BorderStyle.Thin,
                borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
              ),
              topBorder: Border(
                borderStyle: BorderStyle.Thin,
                borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
              ),
              bottomBorder: Border(
                borderStyle: BorderStyle.Thin,
                borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
              ),
            )
          : valueStyle;
      final ls = alt
          ? CellStyle(
              bold: true,
              backgroundColorHex: _cAlt,
              leftBorder: Border(
                borderStyle: BorderStyle.Thin,
                borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
              ),
              rightBorder: Border(
                borderStyle: BorderStyle.Thin,
                borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
              ),
              topBorder: Border(
                borderStyle: BorderStyle.Thin,
                borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
              ),
              bottomBorder: Border(
                borderStyle: BorderStyle.Thin,
                borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
              ),
            )
          : labelStyle;
      _cell(sheet, r, 0, label, ls);
      _cell(sheet, r, 1, value, vs);
    }

    // ملخص الفترة
    section('ملخص الفترة');
    r++;
    row('إجمالي الطلبات', '$totalOrders');
    r++;
    row(
      'إجمالي الإيرادات',
      '${totalRevenue.toStringAsFixed(2)} ج.م',
      alt: true,
    );
    r++;
    row('متوسط قيمة الطلب', '${avgOrder.toStringAsFixed(2)} ج.م');
    r++;
    row(
      'إجمالي رسوم التوصيل',
      '${totalDelivery.toStringAsFixed(2)} ج.م',
      alt: true,
    );
    r++;
    row('الطلبات المدفوعة', '$paidCount');
    r++;
    row('الطلبات غير المدفوعة', '${totalOrders - paidCount}', alt: true);
    r += 2;

    // حسب النوع
    section('الطلبات حسب النوع');
    r++;
    row('توصيل', '$deliveryCount');
    r++;
    row('صالة', '$dineInCount', alt: true);
    r++;
    row('استلام', '$pickupCount');
    r += 2;

    // حسب المصدر
    section('الطلبات حسب المصدر');
    r++;
    row('كاشير (POS)', '$posCount');
    r++;
    row('ويب', '$webCount', alt: true);
    r += 2;

    // حسب الحالة
    section('الطلبات حسب الحالة');
    r++;
    row('مكتملة', '$completedCount');
    r++;
    row('ملغية / مرفوضة', '$cancelledCount', alt: true);
    r++;
    row('أخرى', '${totalOrders - completedCount - cancelledCount}');
    r += 2;

    // الربح والخسارة
    final totalExpenses = expenses.fold<double>(
      0,
      (s, e) => s + ((e['amount'] as num?) ?? 0).toDouble(),
    );
    final netProfit = totalRevenue - totalExpenses;
    section('ملخص الربح والخسارة');
    r++;
    row('إجمالي الإيرادات', '${totalRevenue.toStringAsFixed(2)} ج.م');
    r++;
    row(
      'إجمالي المصروفات',
      '${totalExpenses.toStringAsFixed(2)} ج.م',
      alt: true,
    );
    r++;
    // Net profit row with colour
    final netLabel = 'صافي الربح';
    final netValue = '${netProfit.toStringAsFixed(2)} ج.م';
    final netColor = netProfit >= 0 ? _cGreen : _cRed;
    _cell(
      sheet,
      r,
      0,
      netLabel,
      CellStyle(
        bold: true,
        backgroundColorHex: _cSubHeader,
        fontColorHex: netColor,
        leftBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
        ),
        rightBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
        ),
        topBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
        ),
        bottomBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
        ),
      ),
    );
    _cell(
      sheet,
      r,
      1,
      netValue,
      CellStyle(
        bold: true,
        fontColorHex: netColor,
        leftBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
        ),
        rightBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
        ),
        topBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
        ),
        bottomBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: ExcelColor.fromHexString('FFBDBDBD'),
        ),
      ),
    );

    sheet.setColumnWidth(0, 32.0);
    sheet.setColumnWidth(1, 24.0);
    sheet.setColumnWidth(2, 20.0);
  }

  // ── Sheet 2: تفاصيل الإيرادات ────────────────────────────────────

  static void _buildRevenueDetailSheet(
    Excel excel,
    List<Map<String, dynamic>> orders,
  ) {
    final sheet = excel['تفاصيل الإيرادات'];
    final thin = ExcelColor.fromHexString('FFBDBDBD');

    const headers = [
      'رقم الطلب',
      'النوع',
      'حالة الدفع',
      'الإجمالي (ج.م)',
      'التاريخ',
      'الوقت',
    ];
    final hStyle = CellStyle(
      bold: true,
      fontColorHex: ExcelColor.white,
      backgroundColorHex: _cHeader,
      horizontalAlign: HorizontalAlign.Center,
      leftBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: _cHeader,
      ),
      rightBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: _cHeader,
      ),
      topBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: _cHeader,
      ),
      bottomBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: _cHeader,
      ),
    );
    for (int i = 0; i < headers.length; i++) {
      _cell(sheet, 0, i, headers[i], hStyle);
    }

    if (orders.isEmpty) {
      _cell(
        sheet,
        1,
        0,
        'لا توجد طلبات في هذه الفترة',
        CellStyle(fontColorHex: _cGrey),
      );
      sheet.merge(_idx(1, 0), _idx(1, 5));
    } else {
      for (int i = 0; i < orders.length; i++) {
        final o = orders[i];
        final bg = i.isOdd ? _cAlt : ExcelColor.none;
        final cs = CellStyle(
          backgroundColorHex: bg,
          leftBorder: Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: thin,
          ),
          rightBorder: Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: thin,
          ),
          topBorder: Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: thin,
          ),
          bottomBorder: Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: thin,
          ),
        );
        final numCs = CellStyle(
          backgroundColorHex: bg,
          horizontalAlign: HorizontalAlign.Center,
          leftBorder: Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: thin,
          ),
          rightBorder: Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: thin,
          ),
          topBorder: Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: thin,
          ),
          bottomBorder: Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: thin,
          ),
          numberFormat: NumFormat.standard_2,
        );

        DateTime? dt;
        try {
          dt = DateTime.parse(o['created_at'] as String? ?? '').toLocal();
        } catch (e) {
          Log.w('ReportExcel', '_buildRevenueDetailSheet failed', e);
        }

        _cell(sheet, i + 1, 0, o['order_number']?.toString() ?? '', cs);
        _cell(sheet, i + 1, 1, _typeLabel(o['type'] as String? ?? ''), cs);
        _cell(sheet, i + 1, 2, o['is_paid'] == 1 ? 'مدفوع' : 'غير مدفوع', cs);
        _numCell(
          sheet,
          i + 1,
          3,
          ((o['total'] as num?) ?? 0).toDouble(),
          numCs,
        );
        _cell(sheet, i + 1, 4, dt != null ? _dateFmt.format(dt) : '', cs);
        _cell(sheet, i + 1, 5, dt != null ? _timeFmt.format(dt) : '', cs);
      }

      // Total row
      final totRow = orders.length + 1;
      final grandTotal = orders.fold<double>(
        0.0,
        (s, o) => s + ((o['total'] as num?) ?? 0).toDouble(),
      );
      final totStyle = CellStyle(
        bold: true,
        backgroundColorHex: _cTotals,
        leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        rightBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: thin,
        ),
        topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        bottomBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: thin,
        ),
      );
      final totNumStyle = CellStyle(
        bold: true,
        backgroundColorHex: _cTotals,
        horizontalAlign: HorizontalAlign.Center,
        leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        rightBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: thin,
        ),
        topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        bottomBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: thin,
        ),
        numberFormat: NumFormat.standard_2,
      );
      _cell(sheet, totRow, 0, 'الإجمالي', totStyle);
      _cell(sheet, totRow, 1, '${orders.length} طلب', totStyle);
      _cell(sheet, totRow, 2, '', totStyle);
      _numCell(sheet, totRow, 3, grandTotal, totNumStyle);
      _cell(sheet, totRow, 4, '', totStyle);
      _cell(sheet, totRow, 5, '', totStyle);
    }

    sheet.setColumnWidth(0, 16.0);
    sheet.setColumnWidth(1, 12.0);
    sheet.setColumnWidth(2, 14.0);
    sheet.setColumnWidth(3, 16.0);
    sheet.setColumnWidth(4, 13.0);
    sheet.setColumnWidth(5, 10.0);
  }

  // ── Sheet 3: المنتجات المباعة (aggregated by product name) ───────────

  static void _buildProductsSoldSheet(
    Excel excel,
    List<Map<String, dynamic>> productRows,
  ) {
    // Aggregate product_name across sizes
    final Map<String, Map<String, dynamic>> byName = {};
    for (final p in productRows) {
      final name = p['product_name'] as String? ?? '';
      final qty = (p['total_quantity'] as num?)?.toInt() ?? 0;
      final rev = (p['total_revenue'] as num?)?.toDouble() ?? 0.0;
      if (byName.containsKey(name)) {
        byName[name]!['qty'] = (byName[name]!['qty'] as int) + qty;
        byName[name]!['rev'] = (byName[name]!['rev'] as double) + rev;
      } else {
        byName[name] = {'name': name, 'qty': qty, 'rev': rev};
      }
    }

    final sorted = byName.values.toList()
      ..sort((a, b) => (b['qty'] as int).compareTo(a['qty'] as int));

    final sheet = excel['المنتجات المباعة'];
    final thin = ExcelColor.fromHexString('FFBDBDBD');
    final hStyle = CellStyle(
      bold: true,
      fontColorHex: ExcelColor.white,
      backgroundColorHex: ExcelColor.fromHexString('FF1E8449'),
      horizontalAlign: HorizontalAlign.Center,
      leftBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: ExcelColor.fromHexString('FF1E8449'),
      ),
      rightBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: ExcelColor.fromHexString('FF1E8449'),
      ),
      topBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: ExcelColor.fromHexString('FF1E8449'),
      ),
      bottomBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: ExcelColor.fromHexString('FF1E8449'),
      ),
    );

    const headers = ['المنتج', 'الكمية المباعة', 'الإيراد (ج.م)'];
    for (int i = 0; i < headers.length; i++) {
      _cell(sheet, 0, i, headers[i], hStyle);
    }

    for (int i = 0; i < sorted.length; i++) {
      final p = sorted[i];
      final bg = i.isOdd ? _cAlt : ExcelColor.none;
      final cs = CellStyle(
        backgroundColorHex: bg,
        leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        rightBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: thin,
        ),
        topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        bottomBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: thin,
        ),
      );
      final numCs = CellStyle(
        backgroundColorHex: bg,
        horizontalAlign: HorizontalAlign.Center,
        leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        rightBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: thin,
        ),
        topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        bottomBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: thin,
        ),
        numberFormat: NumFormat.standard_2,
      );
      _cell(sheet, i + 1, 0, p['name'] as String, cs);
      sheet.cell(_idx(i + 1, 1))
        ..value = IntCellValue(p['qty'] as int)
        ..cellStyle = cs;
      _numCell(sheet, i + 1, 2, p['rev'] as double, numCs);
    }

    // Totals row
    final totalQty = sorted.fold<int>(0, (s, p) => s + (p['qty'] as int));
    final totalRev = sorted.fold<double>(
      0.0,
      (s, p) => s + (p['rev'] as double),
    );
    final totRow = sorted.length + 1;
    final totStyle = CellStyle(
      bold: true,
      backgroundColorHex: _cTotals,
      leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
      rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
      topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
      bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
    );
    final totNumStyle = CellStyle(
      bold: true,
      backgroundColorHex: _cTotals,
      horizontalAlign: HorizontalAlign.Center,
      leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
      rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
      topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
      bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
      numberFormat: NumFormat.standard_2,
    );
    _cell(sheet, totRow, 0, 'الإجمالي', totStyle);
    sheet.cell(_idx(totRow, 1))
      ..value = IntCellValue(totalQty)
      ..cellStyle = totStyle;
    _numCell(sheet, totRow, 2, totalRev, totNumStyle);

    sheet.setColumnWidth(0, 30.0);
    sheet.setColumnWidth(1, 16.0);
    sheet.setColumnWidth(2, 18.0);
  }

  // ── Sheet 4: تفاصيل المصروفات ────────────────────────────────────

  static void _buildExpensesDetailSheet(
    Excel excel,
    List<Map<String, dynamic>> expenses,
  ) {
    final sheet = excel['تفاصيل المصروفات'];
    final thin = ExcelColor.fromHexString('FFBDBDBD');
    final expBlue = ExcelColor.fromHexString('FF1B4F8A');
    final hStyle = CellStyle(
      bold: true,
      fontColorHex: ExcelColor.white,
      backgroundColorHex: expBlue,
      horizontalAlign: HorizontalAlign.Center,
      leftBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: expBlue,
      ),
      rightBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: expBlue,
      ),
      topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: expBlue),
      bottomBorder: Border(
        borderStyle: BorderStyle.Thin,
        borderColorHex: expBlue,
      ),
    );

    const headers = ['الاسم', 'التصنيف', 'المبلغ (ج.م)', 'التاريخ', 'الوقت'];
    for (int i = 0; i < headers.length; i++) {
      _cell(sheet, 0, i, headers[i], hStyle);
    }

    if (expenses.isEmpty) {
      _cell(
        sheet,
        1,
        0,
        'لا توجد مصروفات في هذه الفترة',
        CellStyle(fontColorHex: _cGrey),
      );
      sheet.merge(_idx(1, 0), _idx(1, 4));
    } else {
      for (int i = 0; i < expenses.length; i++) {
        final e = expenses[i];
        final bg = i.isOdd ? _cAlt : ExcelColor.none;
        final cs = CellStyle(
          backgroundColorHex: bg,
          leftBorder: Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: thin,
          ),
          rightBorder: Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: thin,
          ),
          topBorder: Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: thin,
          ),
          bottomBorder: Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: thin,
          ),
        );
        final numCs = CellStyle(
          backgroundColorHex: bg,
          horizontalAlign: HorizontalAlign.Center,
          leftBorder: Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: thin,
          ),
          rightBorder: Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: thin,
          ),
          topBorder: Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: thin,
          ),
          bottomBorder: Border(
            borderStyle: BorderStyle.Thin,
            borderColorHex: thin,
          ),
          numberFormat: NumFormat.standard_2,
        );

        final dt = DateTime.fromMillisecondsSinceEpoch(
          (e['created_at'] as int),
        ).toLocal();
        _cell(sheet, i + 1, 0, e['name'] as String? ?? '', cs);
        _cell(sheet, i + 1, 1, e['category'] as String? ?? '', cs);
        _numCell(sheet, i + 1, 2, (e['amount'] as num).toDouble(), numCs);
        _cell(sheet, i + 1, 3, _dateFmt.format(dt), cs);
        _cell(sheet, i + 1, 4, _timeFmt.format(dt), cs);
      }

      // Total row
      final totRow = expenses.length + 1;
      final totalExpenses = expenses.fold<double>(
        0,
        (s, e) => s + ((e['amount'] as num?) ?? 0).toDouble(),
      );
      final totStyle = CellStyle(
        bold: true,
        backgroundColorHex: _cTotals,
        leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        rightBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: thin,
        ),
        topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        bottomBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: thin,
        ),
      );
      final totNumStyle = CellStyle(
        bold: true,
        backgroundColorHex: _cTotals,
        horizontalAlign: HorizontalAlign.Center,
        leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        rightBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: thin,
        ),
        topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        bottomBorder: Border(
          borderStyle: BorderStyle.Thin,
          borderColorHex: thin,
        ),
        numberFormat: NumFormat.standard_2,
      );
      _cell(sheet, totRow, 0, 'الإجمالي', totStyle);
      _cell(sheet, totRow, 1, '', totStyle);
      _numCell(sheet, totRow, 2, totalExpenses, totNumStyle);
      _cell(sheet, totRow, 3, '', totStyle);
      _cell(sheet, totRow, 4, '', totStyle);
    }

    sheet.setColumnWidth(0, 25.0);
    sheet.setColumnWidth(1, 15.0);
    sheet.setColumnWidth(2, 14.0);
    sheet.setColumnWidth(3, 15.0);
    sheet.setColumnWidth(4, 10.0);
  }

  // ── Helpers ───────────────────────────────────────────────────────

  static CellIndex _idx(int row, int col) =>
      CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row);

  static void _cell(
    Sheet sheet,
    int row,
    int col,
    String value,
    CellStyle style,
  ) {
    sheet.cell(_idx(row, col))
      ..value = TextCellValue(value)
      ..cellStyle = style;
  }

  static void _numCell(
    Sheet sheet,
    int row,
    int col,
    double value,
    CellStyle style,
  ) {
    sheet.cell(_idx(row, col))
      ..value = DoubleCellValue(value)
      ..cellStyle = style;
  }

  static Future<String> _saveFile(List<int> bytes, String filename) async {
    Directory? dir;
    try {
      dir = await getDownloadsDirectory();
    } catch (e) {
      Log.w('ReportExcel', '_saveFile failed', e);
    }
    dir ??= await getApplicationDocumentsDirectory();
    final file = File('${dir.path}\\$filename');
    await file.writeAsBytes(bytes);
    return file.path;
  }

  static String _typeLabel(String type) {
    switch (type) {
      case 'DELIVERY':
        return 'توصيل';
      case 'DINE_IN':
        return 'صالة';
      case 'PICKUP':
      case 'PICKUP_PAID':
      case 'PICKUP_UNPAID':
        return 'استلام';
      default:
        return type;
    }
  }
}

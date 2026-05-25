import 'dart:io';
import 'package:excel/excel.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:path_provider/path_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';

class ReportExcelService {
  static final _dateFmt = DateFormat('dd/MM/yyyy');
  static final _timeFmt = DateFormat('HH:mm');

  // ── Colours (ARGB: FF = fully opaque) ────────────────────────────
  static final _cPrimary = ExcelColor.fromHexString('FF1565C0');
  static final _cHeader = ExcelColor.fromHexString('FF1976D2');
  static final _cSubHeader = ExcelColor.fromHexString('FFE3F2FD');
  static final _cAlt = ExcelColor.fromHexString('FFF5F5F5');
  static final _cTotals = ExcelColor.fromHexString('FFBBDEFB');
  static final _cNote = ExcelColor.fromHexString('FFFFF9C4');
  static final _cGreen = ExcelColor.fromHexString('FF2E7D32');
  static final _cRed = ExcelColor.fromHexString('FFC62828');
  static final _cGrey = ExcelColor.fromHexString('FF757575');

  // ── Public entry point ────────────────────────────────────────────

  static Future<String> exportExcel({
    required String branchId,
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    final start = DateTime(startDate.year, startDate.month, startDate.day);
    final end = DateTime(endDate.year, endDate.month, endDate.day)
        .add(const Duration(days: 1));

    final orders = await _queryOrders(branchId, start, end);
    final products = await _queryProductSummary(branchId, start, end);
    final itemsByOrder = await _queryAllItems(branchId, start, end);

    final excel = Excel.createExcel();

    _buildSummarySheet(excel, orders, products, startDate, endDate);
    _buildOrdersSheet(excel, orders);
    _buildProductsSheet(excel, products, orders);
    _buildDetailsSheet(excel, orders, itemsByOrder);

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
      String branchId, DateTime start, DateTime end) async {
    final db = await OfflineDatabaseService.database;
    return db.rawQuery('''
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
    ''', [branchId, start.toIso8601String(), end.toIso8601String()]);
  }

  static Future<List<Map<String, dynamic>>> _queryProductSummary(
      String branchId, DateTime start, DateTime end) async {
    final db = await OfflineDatabaseService.database;
    return db.rawQuery('''
      SELECT oi.product_name, oi.size_name,
             SUM(oi.quantity)    AS total_quantity,
             AVG(oi.unit_price)  AS avg_unit_price,
             SUM(oi.total_price) AS total_revenue
      FROM order_item oi
      INNER JOIN "order" o ON oi.order_id = o.id
      WHERE o.restaurant_id = ?
        AND (o.deleted IS NULL OR o.deleted = 0)
        AND o.created_at >= ?
        AND o.created_at < ?
      GROUP BY oi.product_name, oi.size_name
      ORDER BY total_revenue DESC
    ''', [branchId, start.toIso8601String(), end.toIso8601String()]);
  }

  static Future<Map<String, List<Map<String, dynamic>>>> _queryAllItems(
      String branchId, DateTime start, DateTime end) async {
    final db = await OfflineDatabaseService.database;
    final rows = await db.rawQuery('''
      SELECT oi.order_id, oi.product_name, oi.size_name,
             oi.quantity, oi.unit_price, oi.total_price, oi.notes
      FROM order_item oi
      INNER JOIN "order" o ON oi.order_id = o.id
      WHERE o.restaurant_id = ?
        AND (o.deleted IS NULL OR o.deleted = 0)
        AND o.created_at >= ?
        AND o.created_at < ?
      ORDER BY o.created_at ASC
    ''', [branchId, start.toIso8601String(), end.toIso8601String()]);

    final result = <String, List<Map<String, dynamic>>>{};
    for (final row in rows) {
      result.putIfAbsent(row['order_id'] as String, () => []).add(row);
    }
    return result;
  }

  // ── Sheet 1: ملخص ─────────────────────────────────────────────────

  static void _buildSummarySheet(
    Excel excel,
    List<Map<String, dynamic>> orders,
    List<Map<String, dynamic>> products,
    DateTime startDate,
    DateTime endDate,
  ) {
    final sheet = excel['ملخص'];

    final totalOrders = orders.length;
    final totalRevenue = orders.fold<double>(
        0, (s, o) => s + ((o['total'] as num?) ?? 0).toDouble());
    final totalDelivery = orders.fold<double>(
        0, (s, o) => s + ((o['delivery_fee'] as num?) ?? 0).toDouble());
    final avgOrder = totalOrders > 0 ? totalRevenue / totalOrders : 0.0;
    final paidCount = orders.where((o) => o['is_paid'] == 1).length;
    final deliveryCount = orders.where((o) => o['type'] == 'DELIVERY').length;
    final dineInCount = orders.where((o) => o['type'] == 'DINE_IN').length;
    final pickupCount = orders.where((o) =>
        (o['type'] as String? ?? '').contains('PICKUP')).length;
    final posCount = orders.where((o) => o['source'] == 'POS').length;
    final webCount = orders.where((o) => o['source'] == 'WEB').length;
    final completedCount = orders.where((o) => o['status'] == 'COMPLETED').length;
    final cancelledCount = orders.where((o) =>
        o['status'] == 'CANCELLED' || o['status'] == 'REJECTED').length;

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
      leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: _cHeader),
      rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: _cHeader),
      topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: _cHeader),
      bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: _cHeader),
    );
    final labelStyle = CellStyle(
      bold: true,
      backgroundColorHex: _cSubHeader,
      leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('FFBDBDBD')),
      rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('FFBDBDBD')),
      topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('FFBDBDBD')),
      bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('FFBDBDBD')),
    );
    final valueStyle = CellStyle(
      leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('FFBDBDBD')),
      rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('FFBDBDBD')),
      topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('FFBDBDBD')),
      bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('FFBDBDBD')),
    );

    int r = 0;

    // Title block
    _cell(sheet, r, 0, 'تقرير المبيعات', titleStyle);
    sheet.merge(_idx(r, 0), _idx(r, 2));
    r++;
    _cell(sheet, r, 0,
        'الفترة: ${_dateFmt.format(startDate)} – ${_dateFmt.format(endDate)}',
        subtitleStyle);
    sheet.merge(_idx(r, 0), _idx(r, 2));
    r++;
    _cell(sheet, r, 0,
        'تاريخ الإنشاء: ${DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now())}',
        subtitleStyle);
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
              leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('FFBDBDBD')),
              rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('FFBDBDBD')),
              topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('FFBDBDBD')),
              bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('FFBDBDBD')),
            )
          : valueStyle;
      final ls = alt
          ? CellStyle(
              bold: true,
              backgroundColorHex: _cAlt,
              leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('FFBDBDBD')),
              rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('FFBDBDBD')),
              topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('FFBDBDBD')),
              bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('FFBDBDBD')),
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
    row('إجمالي الإيرادات', '${totalRevenue.toStringAsFixed(2)} ج.م', alt: true);
    r++;
    row('متوسط قيمة الطلب', '${avgOrder.toStringAsFixed(2)} ج.م');
    r++;
    row('إجمالي رسوم التوصيل', '${totalDelivery.toStringAsFixed(2)} ج.م', alt: true);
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

    sheet.setColumnWidth(0, 32.0);
    sheet.setColumnWidth(1, 24.0);
    sheet.setColumnWidth(2, 20.0);
  }

  // ── Sheet 2: الطلبات ──────────────────────────────────────────────

  static void _buildOrdersSheet(Excel excel, List<Map<String, dynamic>> orders) {
    final sheet = excel['الطلبات'];

    final headers = [
      'رقم الطلب', 'التاريخ', 'الوقت', 'اسم العميل', 'الهاتف',
      'نوع الطلب', 'المصدر', 'الحالة', 'الدفع',
      'المجموع الفرعي', 'رسوم التوصيل', 'الإجمالي',
    ];
    final hStyle = CellStyle(
      bold: true,
      fontColorHex: ExcelColor.white,
      backgroundColorHex: _cHeader,
      horizontalAlign: HorizontalAlign.Center,
      leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: _cHeader),
      rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: _cHeader),
      topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: _cHeader),
      bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: _cHeader),
    );
    for (int i = 0; i < headers.length; i++) _cell(sheet, 0, i, headers[i], hStyle);

    final thin = ExcelColor.fromHexString('FFBDBDBD');
    for (int i = 0; i < orders.length; i++) {
      final o = orders[i];
      final bg = i.isOdd ? _cAlt : ExcelColor.none;
      final cs = CellStyle(
        backgroundColorHex: bg,
        leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
      );

      DateTime? dt;
      try { dt = DateTime.parse(o['created_at'] as String? ?? '').toLocal(); } catch (_) {}

      _cell(sheet, i + 1, 0, o['order_number']?.toString() ?? '', cs);
      _cell(sheet, i + 1, 1, dt != null ? _dateFmt.format(dt) : '', cs);
      _cell(sheet, i + 1, 2, dt != null ? _timeFmt.format(dt) : '', cs);
      _cell(sheet, i + 1, 3, o['customer_name']?.toString() ?? '', cs);
      _cell(sheet, i + 1, 4, o['customer_phone']?.toString() ?? '', cs);
      _cell(sheet, i + 1, 5, _typeLabel(o['type'] as String? ?? ''), cs);
      _cell(sheet, i + 1, 6, o['source'] == 'WEB' ? 'ويب' : 'كاشير', cs);
      _cell(sheet, i + 1, 7, _statusLabel(o['status'] as String? ?? ''), cs);
      _cell(sheet, i + 1, 8, o['is_paid'] == 1 ? 'مدفوع' : 'غير مدفوع', cs);

      // Numeric cells
      final numCs = CellStyle(
        backgroundColorHex: bg,
        horizontalAlign: HorizontalAlign.Center,
        leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        numberFormat: NumFormat.standard_2,
      );
      _numCell(sheet, i + 1, 9, ((o['subtotal'] as num?) ?? 0).toDouble(), numCs);
      _numCell(sheet, i + 1, 10, ((o['delivery_fee'] as num?) ?? 0).toDouble(), numCs);
      _numCell(sheet, i + 1, 11, ((o['total'] as num?) ?? 0).toDouble(), numCs);
    }

    final widths = [16.0, 12.0, 8.0, 20.0, 15.0, 10.0, 8.0, 14.0, 12.0, 16.0, 16.0, 16.0];
    for (int i = 0; i < widths.length; i++) sheet.setColumnWidth(i, widths[i]);
  }

  // ── Sheet 3: المنتجات ─────────────────────────────────────────────

  static void _buildProductsSheet(
      Excel excel, List<Map<String, dynamic>> products, List<Map<String, dynamic>> orders) {
    final sheet = excel['المنتجات'];
    final totalRevenue = orders.fold<double>(
        0, (s, o) => s + ((o['total'] as num?) ?? 0).toDouble());

    final headers = ['اسم المنتج', 'الحجم', 'الكمية المباعة', 'متوسط السعر (ج.م)', 'الإيرادات (ج.م)', 'نسبة المبيعات'];
    final hStyle = CellStyle(
      bold: true,
      fontColorHex: ExcelColor.white,
      backgroundColorHex: _cHeader,
      horizontalAlign: HorizontalAlign.Center,
      leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: _cHeader),
      rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: _cHeader),
      topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: _cHeader),
      bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: _cHeader),
    );
    for (int i = 0; i < headers.length; i++) _cell(sheet, 0, i, headers[i], hStyle);

    final thin = ExcelColor.fromHexString('FFBDBDBD');
    for (int i = 0; i < products.length; i++) {
      final p = products[i];
      final bg = i.isOdd ? _cAlt : ExcelColor.none;
      final cs = CellStyle(
        backgroundColorHex: bg,
        leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
      );
      final rev = ((p['total_revenue'] as num?) ?? 0).toDouble();
      final pct = totalRevenue > 0
          ? '${(rev / totalRevenue * 100).toStringAsFixed(1)}%'
          : '0.0%';

      _cell(sheet, i + 1, 0, p['product_name']?.toString() ?? '', cs);
      _cell(sheet, i + 1, 1, p['size_name']?.toString() ?? '-', cs);

      final numCs = CellStyle(
        backgroundColorHex: bg,
        horizontalAlign: HorizontalAlign.Center,
        leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        numberFormat: NumFormat.standard_2,
      );
      sheet.cell(_idx(i + 1, 2))
        ..value = IntCellValue((p['total_quantity'] as num?)?.toInt() ?? 0)
        ..cellStyle = cs;
      _numCell(sheet, i + 1, 3, ((p['avg_unit_price'] as num?) ?? 0).toDouble(), numCs);
      _numCell(sheet, i + 1, 4, rev, numCs);
      _cell(sheet, i + 1, 5, pct, CellStyle(
        backgroundColorHex: bg,
        horizontalAlign: HorizontalAlign.Center,
        leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
      ));
    }

    final widths = [28.0, 14.0, 16.0, 20.0, 20.0, 16.0];
    for (int i = 0; i < widths.length; i++) sheet.setColumnWidth(i, widths[i]);
  }

  // ── Sheet 4: تفاصيل الطلبات ───────────────────────────────────────

  static void _buildDetailsSheet(
    Excel excel,
    List<Map<String, dynamic>> orders,
    Map<String, List<Map<String, dynamic>>> itemsByOrderId,
  ) {
    final sheet = excel['تفاصيل الطلبات'];
    final thin = ExcelColor.fromHexString('FFBDBDBD');

    int r = 0;
    for (final o in orders) {
      DateTime? dt;
      try { dt = DateTime.parse(o['created_at'] as String? ?? '').toLocal(); } catch (_) {}

      // ── Order header ──
      final orderHdr = CellStyle(
        bold: true,
        fontColorHex: ExcelColor.white,
        backgroundColorHex: _cPrimary,
        leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: _cPrimary),
        rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: _cPrimary),
        topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: _cPrimary),
        bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: _cPrimary),
      );
      _cell(sheet, r, 0,
          'طلب #${o['order_number']} — '
          '${dt != null ? _dateFmt.format(dt) : ''} '
          '${dt != null ? _timeFmt.format(dt) : ''}',
          orderHdr);
      sheet.merge(_idx(r, 0), _idx(r, 4));
      r++;

      // ── Customer row ──
      final infoStyle = CellStyle(
        bold: true,
        backgroundColorHex: _cSubHeader,
        leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
      );
      _cell(sheet, r, 0,
          'العميل: ${o['customer_name'] ?? ''} | الهاتف: ${o['customer_phone'] ?? ''}',
          infoStyle);
      _cell(sheet, r, 2,
          'النوع: ${_typeLabel(o['type'] as String? ?? '')} | الحالة: ${_statusLabel(o['status'] as String? ?? '')}',
          infoStyle);
      _cell(sheet, r, 4,
          o['is_paid'] == 1 ? 'مدفوع' : 'غير مدفوع',
          CellStyle(
            bold: true,
            fontColorHex: o['is_paid'] == 1 ? _cGreen : _cRed,
            backgroundColorHex: _cSubHeader,
            leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
            rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
            topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
            bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
          ));
      sheet.merge(_idx(r, 0), _idx(r, 1));
      sheet.merge(_idx(r, 2), _idx(r, 3));
      r++;

      // Address line (delivery only)
      final addr = o['delivery_address'] as String?;
      if (addr != null && addr.isNotEmpty) {
        _cell(sheet, r, 0, 'العنوان: $addr',
            CellStyle(
              backgroundColorHex: _cNote,
              leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
              rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
              topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
              bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
            ));
        sheet.merge(_idx(r, 0), _idx(r, 4));
        r++;
      }

      // ── Items header ──
      final itmHdr = CellStyle(
        bold: true,
        backgroundColorHex: _cTotals,
        leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
      );
      for (final (col, label) in [
        (0, 'المنتج'), (1, 'الحجم'), (2, 'الكمية'), (3, 'سعر الوحدة'), (4, 'الإجمالي'),
      ]) {
        _cell(sheet, r, col, label, itmHdr);
      }
      r++;

      // ── Items ──
      final items = itemsByOrderId[o['id'] as String] ?? [];
      for (int i = 0; i < items.length; i++) {
        final item = items[i];
        final bg = i.isOdd ? _cAlt : ExcelColor.none;
        final cs = CellStyle(
          backgroundColorHex: bg,
          leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
          rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
          topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
          bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        );
        _cell(sheet, r, 0, item['product_name']?.toString() ?? '', cs);
        _cell(sheet, r, 1, item['size_name']?.toString() ?? '-', cs);
        sheet.cell(_idx(r, 2))
          ..value = IntCellValue((item['quantity'] as num?)?.toInt() ?? 0)
          ..cellStyle = CellStyle(
            backgroundColorHex: bg,
            horizontalAlign: HorizontalAlign.Center,
            leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
            rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
            topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
            bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
          );
        final numCs = CellStyle(
          backgroundColorHex: bg,
          horizontalAlign: HorizontalAlign.Center,
          leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
          rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
          topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
          bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
          numberFormat: NumFormat.standard_2,
        );
        _numCell(sheet, r, 3, ((item['unit_price'] as num?) ?? 0).toDouble(), numCs);
        _numCell(sheet, r, 4, ((item['total_price'] as num?) ?? 0).toDouble(), numCs);
        r++;

        final notes = item['notes'] as String?;
        if (notes != null && notes.isNotEmpty) {
          _cell(sheet, r, 0, '  ملاحظة: $notes',
              CellStyle(
                fontColorHex: ExcelColor.fromHexString('FFE65100'),
                leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
                rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
                topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
                bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
              ));
          sheet.merge(_idx(r, 0), _idx(r, 4));
          r++;
        }
      }

      // ── Totals ──
      final subtotal = ((o['subtotal'] as num?) ?? 0).toDouble();
      final deliveryFee = ((o['delivery_fee'] as num?) ?? 0).toDouble();
      final total = ((o['total'] as num?) ?? 0).toDouble();
      final totStyle = CellStyle(
        bold: true,
        backgroundColorHex: _cSubHeader,
        leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
      );
      final totNumCs = CellStyle(
        bold: true,
        backgroundColorHex: _cSubHeader,
        horizontalAlign: HorizontalAlign.Center,
        leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
        numberFormat: NumFormat.standard_2,
      );

      _cell(sheet, r, 3, 'المجموع الفرعي', totStyle);
      _numCell(sheet, r, 4, subtotal, totNumCs);
      r++;
      if (deliveryFee > 0) {
        _cell(sheet, r, 3, 'رسوم التوصيل', totStyle);
        _numCell(sheet, r, 4, deliveryFee, totNumCs);
        r++;
      }
      _cell(sheet, r, 3, 'الإجمالي الكلي',
          CellStyle(
            bold: true,
            fontColorHex: _cPrimary,
            backgroundColorHex: _cTotals,
            leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
            rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
            topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
            bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
          ));
      _numCell(sheet, r, 4, total,
          CellStyle(
            bold: true,
            fontColorHex: _cPrimary,
            backgroundColorHex: _cTotals,
            horizontalAlign: HorizontalAlign.Center,
            leftBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
            rightBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
            topBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
            bottomBorder: Border(borderStyle: BorderStyle.Thin, borderColorHex: thin),
            numberFormat: NumFormat.standard_2,
          ));
      r += 2; // spacer between orders
    }

    final widths = [28.0, 14.0, 10.0, 20.0, 20.0];
    for (int i = 0; i < widths.length; i++) sheet.setColumnWidth(i, widths[i]);
  }

  // ── Helpers ───────────────────────────────────────────────────────

  static CellIndex _idx(int row, int col) =>
      CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row);

  static void _cell(Sheet sheet, int row, int col, String value, CellStyle style) {
    sheet.cell(_idx(row, col))
      ..value = TextCellValue(value)
      ..cellStyle = style;
  }

  static void _numCell(Sheet sheet, int row, int col, double value, CellStyle style) {
    sheet.cell(_idx(row, col))
      ..value = DoubleCellValue(value)
      ..cellStyle = style;
  }

  static Future<String> _saveFile(List<int> bytes, String filename) async {
    Directory? dir;
    try { dir = await getDownloadsDirectory(); } catch (_) {}
    dir ??= await getApplicationDocumentsDirectory();
    final file = File('${dir.path}\\$filename');
    await file.writeAsBytes(bytes);
    return file.path;
  }

  static String _typeLabel(String type) {
    switch (type) {
      case 'DELIVERY': return 'توصيل';
      case 'DINE_IN': return 'صالة';
      case 'PICKUP': case 'PICKUP_PAID': case 'PICKUP_UNPAID': return 'استلام';
      default: return type;
    }
  }

  static String _statusLabel(String status) {
    switch (status) {
      case 'NEW': return 'جديد';
      case 'ACCEPTED': return 'مقبول';
      case 'PREPARING': return 'قيد التحضير';
      case 'READY': return 'جاهز';
      case 'COMPLETED': return 'مكتمل';
      case 'CANCELLED': return 'ملغي';
      case 'REJECTED': return 'مرفوض';
      default: return status;
    }
  }
}

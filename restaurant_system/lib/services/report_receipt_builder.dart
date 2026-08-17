import 'dart:typed_data';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:restaurant_system/services/local_database.dart';
import 'package:restaurant_system/services/print_service.dart';
import 'package:restaurant_system/services/receipt_fonts.dart';
import 'package:quickserve_shared/utils/log.dart';

class ReportReceiptBuilder {
  static pw.Font? _regular;
  static pw.Font? _bold;

  static Future<pw.ThemeData> _theme() async {
    _regular ??= await ReceiptFonts.regular();
    _bold    ??= await ReceiptFonts.bold();
    return pw.ThemeData.withFont(base: _regular!, bold: _bold!);
  }

  // ── Public entry point ───────────────────────────────────────────

  static Future<void> printReport({
    required PrintService printService,
    required String branchId,
    required DateTime startDate,
    required DateTime endDate,
    required Map<String, dynamic> dashboardData,
    required List<Map<String, dynamic>> expenses,
    required double totalExpenses,
    required double netProfit,
    bool includeOrders   = true,
    bool includeProducts = true,
    bool includeRevenue  = true,
    bool includeExpenses = true,
  }) async {
    final productsResult = includeProducts
        ? await LocalDatabase.getReportsProducts(branchId, startDate, endDate)
        : <String, dynamic>{};
    final products = List<Map<String, dynamic>>.from(
        (productsResult['products'] as List?) ?? []);

    final summary = (dashboardData['summary'] as Map<String, dynamic>?) ?? {};
    final ordersByType = List<Map<String, dynamic>>.from(
        (dashboardData['ordersByType'] as List?) ?? []);
    final ordersByStatus = List<Map<String, dynamic>>.from(
        (dashboardData['ordersByStatus'] as List?) ?? []);

    final pdfBytes = await _buildPdf(
      startDate:       startDate,
      endDate:         endDate,
      summary:         summary,
      ordersByType:    ordersByType,
      ordersByStatus:  ordersByStatus,
      products:        products,
      expenses:        expenses,
      totalExpenses:   totalExpenses,
      netProfit:       netProfit,
      includeOrders:   includeOrders,
      includeProducts: includeProducts,
      includeRevenue:  includeRevenue,
      includeExpenses: includeExpenses,
    );

    await printService.printReportPdf(pdfBytes);
  }

  // ── PDF builder ──────────────────────────────────────────────────

  static Future<Uint8List> _buildPdf({
    required DateTime startDate,
    required DateTime endDate,
    required Map<String, dynamic> summary,
    required List<Map<String, dynamic>> ordersByType,
    required List<Map<String, dynamic>> ordersByStatus,
    required List<Map<String, dynamic>> products,
    required List<Map<String, dynamic>> expenses,
    required double totalExpenses,
    required double netProfit,
    bool includeOrders   = true,
    bool includeProducts = true,
    bool includeRevenue  = true,
    bool includeExpenses = true,
  }) async {
    final doc = pw.Document(theme: await _theme());
    // MultiPage with a finite page height — a single double.infinity Page gets
    // rasterised into one oversized bitmap that the Windows thermal driver
    // clips to a single physical page, silently dropping everything below the
    // fold (e.g. a long products-sold list). MultiPage paginates so nothing
    // is lost.
    doc.addPage(pw.MultiPage(
      pageFormat: const PdfPageFormat(72.1 * PdfPageFormat.mm, 200 * PdfPageFormat.mm),
      margin: const pw.EdgeInsets.only(left: 2, right: 2, bottom: 6),
      textDirection: pw.TextDirection.rtl,
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      build: (_) => [
        _buildHeader(startDate, endDate),
        if (includeOrders)   _buildOrdersSummary(summary, ordersByType, ordersByStatus),
        if (includeProducts) _buildProductsSold(products),
        if (includeRevenue)  _buildRevenueSummary(summary),
        if (includeExpenses) _buildExpensesSection(expenses, totalExpenses),
        if (includeRevenue && includeExpenses)
          _buildNetProfitSection(summary, totalExpenses, netProfit),
        _buildFooter(),
      ],
    ));
    final bytes = await doc.save();
    Log.d('ReportReceiptBuild', '🖨️ Sales report PDF: ${bytes.length} bytes (MultiPage, paginated)');
    return bytes;
  }

  // ── Section: Header ──────────────────────────────────────────────

  static pw.Widget _buildHeader(DateTime startDate, DateTime endDate) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Center(
          child: pw.Text(
            'تقرير المبيعات',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
            textDirection: pw.TextDirection.rtl,
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Center(
          child: pw.Text(
            '${_fmtDate(startDate)} — ${_fmtDate(endDate)}',
            style: const pw.TextStyle(fontSize: 10),
          ),
        ),
        pw.Center(
          child: pw.Text(
            'طُبع: ${_fmtDateTime(DateTime.now())}',
            style: const pw.TextStyle(fontSize: 9),
            textDirection: pw.TextDirection.rtl,
          ),
        ),
        pw.SizedBox(height: 4),
        _thickSep(),
        pw.SizedBox(height: 3),
      ],
    );
  }

  // ── Section: Orders Summary ──────────────────────────────────────

  static pw.Widget _buildOrdersSummary(
    Map<String, dynamic> summary,
    List<Map<String, dynamic>> ordersByType,
    List<Map<String, dynamic>> ordersByStatus,
  ) {
    final totalOrders = (summary['totalOrders'] as num?)?.toInt() ?? 0;

    int completed = 0, cancelled = 0;
    for (final s in ordersByStatus) {
      final status = (s['status'] as String? ?? '').toUpperCase();
      final count  = (s['_count'] as num?)?.toInt() ?? 0;
      if (status == 'COMPLETED') completed += count;
      if (status == 'CANCELLED' || status == 'REJECTED') cancelled += count;
    }

    int delivery = 0, pickup = 0, dineIn = 0;
    for (final t in ordersByType) {
      final type  = (t['type'] as String? ?? '').toUpperCase();
      final count = (t['_count'] as num?)?.toInt() ?? 0;
      if (type == 'DELIVERY') delivery += count;
      if (type.contains('PICKUP')) pickup += count;
      if (type == 'DINE_IN') dineIn += count;
    }

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        _sectionTitle('ملخص الطلبات'),
        _thinSep(),
        pw.SizedBox(height: 2),
        _infoRow('إجمالي الطلبات', '$totalOrders'),
        _infoRow('مكتمل',          '$completed'),
        _infoRow('ملغي / مرفوض',   '$cancelled'),
        _infoRow('توصيل',          '$delivery'),
        _infoRow('استلام',         '$pickup'),
        _infoRow('صالة',           '$dineIn'),
        pw.SizedBox(height: 4),
        _thickSep(),
        pw.SizedBox(height: 3),
      ],
    );
  }

  // ── Section: Products Sold ───────────────────────────────────────

  static pw.Widget _buildProductsSold(List<Map<String, dynamic>> products) {
    if (products.isEmpty) return pw.SizedBox.shrink();

    final totalQty = products.fold<int>(0,
        (s, p) => s + (((p['_sum'] as Map?)?['quantity'] as num?)?.toInt() ?? 0));
    final totalRev = products.fold<double>(0.0,
        (s, p) => s + (((p['_sum'] as Map?)?['totalPrice'] as num?)?.toDouble() ?? 0.0));

    pw.TextStyle hStyle() =>
        pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold);
    pw.TextStyle dStyle() => const pw.TextStyle(fontSize: 9);

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        _sectionTitle('المنتجات المباعة'),
        pw.Table(
          border: pw.TableBorder(
            top:              const pw.BorderSide(width: 0.8),
            bottom:           const pw.BorderSide(width: 0.8),
            left:             pw.BorderSide.none,
            right:            pw.BorderSide.none,
            horizontalInside: const pw.BorderSide(width: 0.4, color: PdfColors.grey400),
            verticalInside:   const pw.BorderSide(width: 0.4),
          ),
          columnWidths: const {
            0: pw.FlexColumnWidth(),     // المنتج
            1: pw.FixedColumnWidth(18),  // كم
            2: pw.FixedColumnWidth(38),  // إيراد
          },
          children: [
            pw.TableRow(
              decoration: const pw.BoxDecoration(
                border: pw.Border(bottom: pw.BorderSide(width: 0.8)),
              ),
              children: [
                _tCell('المنتج', hStyle(), pw.TextAlign.right),
                _tCell('كم',    hStyle(), pw.TextAlign.center),
                _tCell('إيراد', hStyle(), pw.TextAlign.left),
              ],
            ),
            ...products.map((p) {
              final name = p['productName'] as String? ?? '';
              final qty  = ((p['_sum'] as Map?)?['quantity']   as num?)?.toInt()    ?? 0;
              final rev  = ((p['_sum'] as Map?)?['totalPrice'] as num?)?.toDouble() ?? 0.0;
              return pw.TableRow(children: [
                _tCell(name,         dStyle(), pw.TextAlign.right),
                _tCell('$qty',       dStyle(), pw.TextAlign.center),
                _tCell(_fmtNum(rev), dStyle(), pw.TextAlign.left),
              ]);
            }),
            pw.TableRow(
              decoration: const pw.BoxDecoration(
                border: pw.Border(top: pw.BorderSide(width: 0.8)),
              ),
              children: [
                _tCell('الإجمالي',       hStyle(), pw.TextAlign.right),
                _tCell('$totalQty',      hStyle(), pw.TextAlign.center),
                _tCell(_fmtNum(totalRev), hStyle(), pw.TextAlign.left),
              ],
            ),
          ],
        ),
        pw.SizedBox(height: 4),
        _thickSep(),
        pw.SizedBox(height: 3),
      ],
    );
  }

  // ── Section: Revenue Summary ─────────────────────────────────────

  static pw.Widget _buildRevenueSummary(Map<String, dynamic> summary) {
    final totalRevenue = (summary['totalRevenue'] as num?)?.toDouble() ?? 0.0;
    final totalPaid    = (summary['totalPaid']    as num?)?.toDouble() ?? 0.0;
    final totalUnpaid  = (summary['totalUnpaid']  as num?)?.toDouble() ?? 0.0;

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        _sectionTitle('الإيرادات'),
        _thinSep(),
        pw.SizedBox(height: 2),
        _infoRow('محصّل',              _fmtNum(totalPaid)),
        _infoRow('غير محصّل',          _fmtNum(totalUnpaid)),
        _infoRow('إجمالي الإيرادات',   _fmtNum(totalRevenue), bold: true),
        pw.SizedBox(height: 4),
        _thickSep(),
        pw.SizedBox(height: 3),
      ],
    );
  }

  // ── Section: Expenses ────────────────────────────────────────────

  static pw.Widget _buildExpensesSection(
    List<Map<String, dynamic>> expenses,
    double totalExpenses,
  ) {
    if (expenses.isEmpty) {
      return pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          _sectionTitle('المصروفات'),
          _thinSep(),
          pw.SizedBox(height: 2),
          pw.Center(
            child: pw.Text(
              'لا توجد مصروفات في هذه الفترة',
              style: pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
              textDirection: pw.TextDirection.rtl,
            ),
          ),
          pw.SizedBox(height: 4),
          _thickSep(),
          pw.SizedBox(height: 3),
        ],
      );
    }

    pw.TextStyle hStyle() =>
        pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold);
    pw.TextStyle dStyle() => const pw.TextStyle(fontSize: 9);

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        _sectionTitle('المصروفات'),
        pw.Table(
          border: pw.TableBorder(
            top:              const pw.BorderSide(width: 0.8),
            bottom:           const pw.BorderSide(width: 0.8),
            left:             pw.BorderSide.none,
            right:            pw.BorderSide.none,
            horizontalInside: const pw.BorderSide(width: 0.4, color: PdfColors.grey400),
            verticalInside:   const pw.BorderSide(width: 0.4),
          ),
          columnWidths: const {
            0: pw.FlexColumnWidth(),     // الاسم
            1: pw.FixedColumnWidth(28),  // التصنيف
            2: pw.FixedColumnWidth(30),  // المبلغ
          },
          children: [
            pw.TableRow(
              decoration: const pw.BoxDecoration(
                border: pw.Border(bottom: pw.BorderSide(width: 0.8)),
              ),
              children: [
                _tCell('الاسم',   hStyle(), pw.TextAlign.right),
                _tCell('التصنيف', hStyle(), pw.TextAlign.right),
                _tCell('المبلغ',  hStyle(), pw.TextAlign.left),
              ],
            ),
            ...expenses.map((e) {
              final name     = e['name']     as String? ?? '';
              final category = e['category'] as String? ?? '';
              final amount   = (e['amount']  as num).toDouble();
              return pw.TableRow(children: [
                _tCell(name,            dStyle(), pw.TextAlign.right),
                _tCell(category,        dStyle(), pw.TextAlign.right),
                _tCell(_fmtNum(amount), dStyle(), pw.TextAlign.left),
              ]);
            }),
            pw.TableRow(
              decoration: const pw.BoxDecoration(
                border: pw.Border(top: pw.BorderSide(width: 0.8)),
              ),
              children: [
                _tCell('الإجمالي',           hStyle(), pw.TextAlign.right),
                _tCell('',                   hStyle(), pw.TextAlign.right),
                _tCell(_fmtNum(totalExpenses), hStyle(), pw.TextAlign.left),
              ],
            ),
          ],
        ),
        pw.SizedBox(height: 4),
        _thickSep(),
        pw.SizedBox(height: 3),
      ],
    );
  }

  // ── Section: Net Profit ──────────────────────────────────────────

  static pw.Widget _buildNetProfitSection(
    Map<String, dynamic> summary,
    double totalExpenses,
    double netProfit,
  ) {
    final totalRevenue = (summary['totalRevenue'] as num?)?.toDouble() ?? 0.0;
    final netColor = netProfit >= 0 ? PdfColors.green800 : PdfColors.red700;

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        _sectionTitle('صافي الربح'),
        _thinSep(),
        pw.SizedBox(height: 2),
        _infoRow('إجمالي الإيرادات',  _fmtNum(totalRevenue)),
        _infoRow('إجمالي المصروفات',  '− ${_fmtNum(totalExpenses)}'),
        pw.SizedBox(height: 2),
        _thickSep(),
        pw.SizedBox(height: 3),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              _fmtNum(netProfit),
              style: pw.TextStyle(
                fontSize: 13,
                fontWeight: pw.FontWeight.bold,
                color: netColor,
              ),
            ),
            pw.Text(
              'صافي الربح',
              style: pw.TextStyle(
                fontSize: 13,
                fontWeight: pw.FontWeight.bold,
                color: netColor,
              ),
              textDirection: pw.TextDirection.rtl,
            ),
          ],
        ),
        pw.SizedBox(height: 3),
        _thickSep(),
        pw.SizedBox(height: 4),
      ],
    );
  }

  // ── Section: Footer ──────────────────────────────────────────────

  static pw.Widget _buildFooter() {
    return pw.Center(
      child: pw.Text(
        '--- نهاية التقرير ---',
        style: const pw.TextStyle(fontSize: 9),
        textDirection: pw.TextDirection.rtl,
      ),
    );
  }

  // ── Shared widget helpers ────────────────────────────────────────

  static pw.Widget _sectionTitle(String title) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 3, bottom: 2),
        child: pw.Text(
          title,
          style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.right,
        ),
      );

  static pw.Widget _thinSep() => pw.Container(
        height: 0.8,
        decoration: const pw.BoxDecoration(color: PdfColors.grey500),
      );

  static pw.Widget _thickSep() => pw.Container(
        height: 1.5,
        decoration: const pw.BoxDecoration(color: PdfColors.black),
      );

  static pw.Widget _infoRow(String label, String value, {bool bold = false}) {
    final style = pw.TextStyle(
      fontSize: 9,
      fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(value, style: style),
          pw.Text(label, style: style, textDirection: pw.TextDirection.rtl),
        ],
      ),
    );
  }

  static pw.Widget _tCell(
      String text, pw.TextStyle style, pw.TextAlign align) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2, horizontal: 2),
      child: pw.Text(
        text,
        style: style,
        textAlign: align,
        textDirection: align == pw.TextAlign.right
            ? pw.TextDirection.rtl
            : pw.TextDirection.ltr,
      ),
    );
  }

  // ── Number / date helpers ────────────────────────────────────────

  static String _fmtDate(DateTime dt) =>
      '${dt.day.toString().padLeft(2, '0')}/'
      '${dt.month.toString().padLeft(2, '0')}/'
      '${dt.year}';

  static String _fmtDateTime(DateTime dt) =>
      '${_fmtDate(dt)} '
      '${dt.hour.toString().padLeft(2, '0')}:'
      '${dt.minute.toString().padLeft(2, '0')}';

  static String _fmtNum(double n) =>
      n == n.truncateToDouble() ? n.toInt().toString() : n.toStringAsFixed(2);
}

import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:restaurant_system/services/print_service.dart';

class ShiftReceiptBuilder {
  static pw.Font? _regular;
  static pw.Font? _bold;

  static Future<pw.ThemeData> _theme() async {
    _regular ??= await PdfGoogleFonts.cairoRegular();
    _bold ??= await PdfGoogleFonts.cairoBold();
    return pw.ThemeData.withFont(base: _regular!, bold: _bold!);
  }

  // ── Public entry point ───────────────────────────────────────────

  static Future<void> printShiftReport({
    required PrintService printService,
    required String shiftName,
    required DateTime startedAt,
    DateTime? endedAt,
    required int totalOrders,
    required int cashierTotal,
    required int cashierPickup,
    required int cashierPickupUnpaid,
    required int cashierHall,
    required int cashierDelivery,
    required int webTotal,
    required int webPickup,
    required int webDelivery,
    required List<({String number, String type, int total, String status})>
    orderLines,
    required double totalRevenue,
    required double paidRevenue,
    required double unpaidRevenue,
    required bool hasDelivery,
    required int deliveryOrderCount,
    required double deliveryFeeTotal,
    required double totalExpenses,
    required double netProfit,
  }) async {
    final bytes = await buildShiftReportPdf(
      shiftName: shiftName,
      startedAt: startedAt,
      endedAt: endedAt,
      totalOrders: totalOrders,
      cashierTotal: cashierTotal,
      cashierPickup: cashierPickup,
      cashierPickupUnpaid: cashierPickupUnpaid,
      cashierHall: cashierHall,
      cashierDelivery: cashierDelivery,
      webTotal: webTotal,
      webPickup: webPickup,
      webDelivery: webDelivery,
      orderLines: orderLines,
      totalRevenue: totalRevenue,
      paidRevenue: paidRevenue,
      unpaidRevenue: unpaidRevenue,
      hasDelivery: hasDelivery,
      deliveryOrderCount: deliveryOrderCount,
      deliveryFeeTotal: deliveryFeeTotal,
      totalExpenses: totalExpenses,
      netProfit: netProfit,
    );
    await printService.printReportPdf(bytes);
  }

  // ── Product sales receipt (products only) ─────────────────────────

  static Future<void> printProductSalesReport({
    required PrintService printService,
    required String shiftName,
    required List<({String name, int qty, List<String> extras})> products,
  }) async {
    if (products.isEmpty) return;
    final bytes = await buildProductSalesReportPdf(
      shiftName: shiftName,
      products: products,
    );
    await printService.printReportPdf(bytes);
  }

  // ── PDF builder ──────────────────────────────────────────────────

  static Future<Uint8List> buildShiftReportPdf({
    required String shiftName,
    required DateTime startedAt,
    DateTime? endedAt,
    required int totalOrders,
    required int cashierTotal,
    required int cashierPickup,
    required int cashierPickupUnpaid,
    required int cashierHall,
    required int cashierDelivery,
    required int webTotal,
    required int webPickup,
    required int webDelivery,
    required List<({String number, String type, int total, String status})>
    orderLines,
    required double totalRevenue,
    required double paidRevenue,
    required double unpaidRevenue,
    required bool hasDelivery,
    required int deliveryOrderCount,
    required double deliveryFeeTotal,
    required double totalExpenses,
    required double netProfit,
  }) async {
    final doc = pw.Document(theme: await _theme());
    doc.addPage(
      pw.Page(
        pageFormat: const PdfPageFormat(
          72.1 * PdfPageFormat.mm,
          double.infinity,
        ),
        margin: const pw.EdgeInsets.only(left: 2, right: 2, top: 4, bottom: 6),
        textDirection: pw.TextDirection.rtl,
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            _buildHeader(shiftName, startedAt, endedAt),
            _buildOrdersSummary(
              totalOrders: totalOrders,
              cashierTotal: cashierTotal,
              cashierPickup: cashierPickup,
              cashierPickupUnpaid: cashierPickupUnpaid,
              cashierHall: cashierHall,
              cashierDelivery: cashierDelivery,
              webTotal: webTotal,
              webPickup: webPickup,
              webDelivery: webDelivery,
            ),
            _buildRevenue(totalRevenue, paidRevenue, unpaidRevenue),
            if (hasDelivery && deliveryFeeTotal > 0)
              _buildDelivery(deliveryOrderCount, deliveryFeeTotal),
            if (totalExpenses > 0) _buildExpenses(totalExpenses),
            _buildNetProfit(
              paidRevenue: paidRevenue,
              deliveryFeeTotal: deliveryFeeTotal,
              totalExpenses: totalExpenses,
              netProfit: netProfit,
              showDelivery: hasDelivery && deliveryFeeTotal > 0,
              showExpenses: totalExpenses > 0,
            ),
            _buildFooter(),
          ],
        ),
      ),
    );
    return doc.save();
  }

  static Future<Uint8List> buildProductSalesReportPdf({
    required String shiftName,
    required List<({String name, int qty, List<String> extras})> products,
  }) async {
    final doc = pw.Document(theme: await _theme());
    doc.addPage(
      pw.Page(
        pageFormat: const PdfPageFormat(
          72.1 * PdfPageFormat.mm,
          double.infinity,
        ),
        margin: const pw.EdgeInsets.only(left: 2, right: 2, top: 4, bottom: 6),
        textDirection: pw.TextDirection.rtl,
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            _productSalesHeader(shiftName),
            pw.SizedBox(height: 4),
            _buildProductSalesTable(products),
            pw.SizedBox(height: 3),
            _thickSep(),
            pw.SizedBox(height: 3),
            _buildFooter(),
          ],
        ),
      ),
    );
    return doc.save();
  }

  static pw.Widget _productSalesHeader(String shiftName) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Center(
          child: pw.Text(
            'المنتجات المباعة',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
            textDirection: pw.TextDirection.rtl,
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Center(
          child: pw.Text(
            shiftName,
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
            textDirection: pw.TextDirection.rtl,
          ),
        ),
        pw.SizedBox(height: 4),
        _thickSep(),
        pw.SizedBox(height: 3),
      ],
    );
  }

  static pw.Widget _buildProductSalesTable(
    List<({String name, int qty, List<String> extras})> products,
  ) {
    pw.TextStyle hStyle() =>
        pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold);
    pw.TextStyle dStyle() => const pw.TextStyle(fontSize: 9);

    return pw.Table(
      border: pw.TableBorder(
        top: const pw.BorderSide(width: 0.8),
        bottom: const pw.BorderSide(width: 0.8),
        left: pw.BorderSide.none,
        right: pw.BorderSide.none,
        horizontalInside: const pw.BorderSide(
          width: 0.4,
          color: PdfColors.grey400,
        ),
        verticalInside: const pw.BorderSide(width: 0.4),
      ),
      columnWidths: const {0: pw.FixedColumnWidth(22), 1: pw.FlexColumnWidth()},
      children: [
        pw.TableRow(
          decoration: const pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(width: 0.8)),
          ),
          children: [
            _tCell(
              'كم',
              hStyle(),
              pw.TextAlign.center,
              textDirection: pw.TextDirection.rtl,
            ),
            _tCell('المنتج', hStyle(), pw.TextAlign.right),
          ],
        ),
        ...products.map(
          (p) => pw.TableRow(
            children: [
              _tCell('${p.qty}', dStyle(), pw.TextAlign.center),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  vertical: 2,
                  horizontal: 2,
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      _trunc(p.name, 28),
                      style: dStyle(),
                      textAlign: pw.TextAlign.right,
                      textDirection: pw.TextDirection.rtl,
                    ),
                    ...p.extras.map(
                      (ex) => pw.Text(
                        '+ $ex',
                        style: pw.TextStyle(
                          fontSize: 8,
                          color: PdfColors.orange700,
                        ),
                        textAlign: pw.TextAlign.right,
                        textDirection: pw.TextDirection.rtl,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Section: Header ──────────────────────────────────────────────

  static pw.Widget _buildHeader(
    String shiftName,
    DateTime startedAt,
    DateTime? endedAt,
  ) {
    final end = endedAt ?? DateTime.now();
    final diff = end.difference(startedAt);
    final h = diff.inHours;
    final m = diff.inMinutes % 60;
    final dur = h > 0 ? '$h س $m د' : '$m د';

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Center(
          child: pw.Text(
            'تقرير الشيفت',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
            textDirection: pw.TextDirection.rtl,
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Center(
          child: pw.Text(
            shiftName,
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
            textDirection: pw.TextDirection.rtl,
          ),
        ),
        pw.SizedBox(height: 4),
        _thickSep(),
        pw.SizedBox(height: 3),
        _infoRow('البداية', _fmtDateTime(startedAt)),
        _infoRow('النهاية', endedAt != null ? _fmtDateTime(endedAt) : 'جاري'),
        _infoRow('المدة', dur),
        pw.SizedBox(height: 3),
        _thickSep(),
        pw.SizedBox(height: 3),
      ],
    );
  }

  // ── Section: Orders Summary ──────────────────────────────────────

  static pw.Widget _buildOrdersSummary({
    required int totalOrders,
    required int cashierTotal,
    required int cashierPickup,
    required int cashierPickupUnpaid,
    required int cashierHall,
    required int cashierDelivery,
    required int webTotal,
    required int webPickup,
    required int webDelivery,
  }) {
    final hasCashier = cashierTotal > 0;
    final hasWeb = webTotal > 0;

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        _sectionTitle('ملخص الطلبات'),
        _thinSep(),
        pw.SizedBox(height: 2),
        _infoRow('إجمالي الطلبات', '$totalOrders'),
        if (hasCashier || hasWeb) _thinSep(),

        // ── Cashier section ────────────────────────────────────
        if (hasCashier) ...[
          _infoRow('كاشير', '$cashierTotal'),
          if (cashierPickup > 0) _indentedInfoRow('استلام', '$cashierPickup'),
          if (cashierPickupUnpaid > 0)
            _indentedInfoRow('استلام (غير مدفوع)', '$cashierPickupUnpaid'),
          if (cashierHall > 0) _indentedInfoRow('صالة', '$cashierHall'),
          if (cashierDelivery > 0)
            _indentedInfoRow('توصيل', '$cashierDelivery'),
        ],

        // ── Web section ────────────────────────────────────────
        if (hasWeb) ...[
          if (hasCashier) _thinSep(),
          _infoRow('ويب', '$webTotal'),
          if (webPickup > 0) _indentedInfoRow('استلام', '$webPickup'),
          if (webDelivery > 0) _indentedInfoRow('توصيل', '$webDelivery'),
        ],

        pw.SizedBox(height: 3),
        _thickSep(),
        pw.SizedBox(height: 3),
      ],
    );
  }

  static pw.Widget _indentedInfoRow(String label, String value) {
    const style = pw.TextStyle(fontSize: 9);
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Padding(
            padding: const pw.EdgeInsets.only(right: 8),
            child: pw.Text(
              label,
              style: style,
              textDirection: pw.TextDirection.rtl,
            ),
          ),
          pw.Text(value, style: style),
        ],
      ),
    );
  }

  // ── Section: Revenue ─────────────────────────────────────────────

  static pw.Widget _buildRevenue(
    double totalRevenue,
    double paidRevenue,
    double unpaidRevenue,
  ) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        _sectionTitle('الإيرادات'),
        _thinSep(),
        pw.SizedBox(height: 2),
        _infoRow('إجمالي المبيعات', _fmtNum(totalRevenue)),
        _infoRow('مدفوع', _fmtNum(paidRevenue)),
        if (unpaidRevenue > 0.5) _infoRow('غير مدفوع', _fmtNum(unpaidRevenue)),
        pw.SizedBox(height: 3),
        _thickSep(),
        pw.SizedBox(height: 3),
      ],
    );
  }

  // ── Section: Delivery ────────────────────────────────────────────

  static pw.Widget _buildDelivery(
    int deliveryOrderCount,
    double deliveryFeeTotal,
  ) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        _sectionTitle('رسوم التوصيل'),
        _thinSep(),
        pw.SizedBox(height: 2),
        _infoRow('عدد طلبات التوصيل', '$deliveryOrderCount'),
        _infoRow('إجمالي رسوم التوصيل', _fmtNum(deliveryFeeTotal)),
        pw.SizedBox(height: 3),
        _thickSep(),
        pw.SizedBox(height: 3),
      ],
    );
  }

  // ── Section: Expenses ────────────────────────────────────────────

  static pw.Widget _buildExpenses(double totalExpenses) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        _sectionTitle('المصروفات'),
        _thinSep(),
        pw.SizedBox(height: 2),
        _infoRow('إجمالي المصروفات', '${_fmtNum(totalExpenses)} ج.م'),
        pw.SizedBox(height: 3),
        _thickSep(),
        pw.SizedBox(height: 3),
      ],
    );
  }

  static String _trunc(String s, int max) =>
      s.length > max ? '${s.substring(0, max - 1)}…' : s;

  // ── Section: Net Profit ──────────────────────────────────────────

  static pw.Widget _buildNetProfit({
    required double paidRevenue,
    required double deliveryFeeTotal,
    required double totalExpenses,
    required double netProfit,
    required bool showDelivery,
    required bool showExpenses,
  }) {
    final netColor = netProfit >= 0 ? PdfColors.green800 : PdfColors.red700;

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        _sectionTitle('صافي الربح'),
        _thinSep(),
        pw.SizedBox(height: 2),
        _infoRow('الإيرادات المدفوعة', _fmtNum(paidRevenue)),
        if (showDelivery)
          _infoRow('رسوم التوصيل', '− ${_fmtNum(deliveryFeeTotal)}'),
        if (showExpenses) _infoRow('المصروفات', '− ${_fmtNum(totalExpenses)}'),
        pw.SizedBox(height: 3),
        _thickSep(),
        pw.SizedBox(height: 3),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'صافي الربح',
              style: pw.TextStyle(
                fontSize: 13,
                fontWeight: pw.FontWeight.bold,
                color: netColor,
              ),
              textDirection: pw.TextDirection.rtl,
            ),
            pw.Text(
              _fmtNum(netProfit),
              style: pw.TextStyle(
                fontSize: 13,
                fontWeight: pw.FontWeight.bold,
                color: netColor,
              ),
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
    padding: const pw.EdgeInsets.only(top: 2, bottom: 2),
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
          pw.Text(label, style: style, textDirection: pw.TextDirection.rtl),
          pw.Text(value, style: style),
        ],
      ),
    );
  }

  static pw.Widget _tCell(
    String text,
    pw.TextStyle style,
    pw.TextAlign align, {
    pw.TextDirection? textDirection,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2, horizontal: 2),
      child: pw.Text(
        text,
        style: style,
        textAlign: align,
        textDirection:
            textDirection ??
            (align == pw.TextAlign.right
                ? pw.TextDirection.rtl
                : pw.TextDirection.ltr),
      ),
    );
  }

  // ── Helpers ──────────────────────────────────────────────────────

  static String _fmtDate(DateTime dt) =>
      '${dt.day.toString().padLeft(2, '0')}/'
      '${dt.month.toString().padLeft(2, '0')}/'
      '${dt.year}';

  static String _fmtDateTime(DateTime dt) =>
      '${_fmtDate(dt)}  '
      '${dt.hour.toString().padLeft(2, '0')}:'
      '${dt.minute.toString().padLeft(2, '0')}';

  static String _fmtNum(double n) =>
      n == n.truncateToDouble() ? n.toInt().toString() : n.toStringAsFixed(2);
}

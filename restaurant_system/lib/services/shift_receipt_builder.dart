import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:restaurant_system/services/print_service.dart';
import 'package:restaurant_system/services/receipt_fonts.dart';
import 'package:quickserve_shared/utils/log.dart';

class ShiftReceiptBuilder {
  static pw.Font? _regular;
  static pw.Font? _bold;

  /// One continuous 80 mm-wide page of unbounded height. The report is
  /// rasterised from this into a single tall image and streamed to the
  /// printer as raw ESC/POS raster, so there is no page/clip boundary — the
  /// printer feeds paper until the whole report is printed, then cuts.
  static const _reportPageFormat = PdfPageFormat(
    72.1 * PdfPageFormat.mm,
    double.infinity,
  );

  static Future<pw.ThemeData> _theme() async {
    _regular ??= await ReceiptFonts.regular();
    _bold ??= await ReceiptFonts.bold();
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
    double? totalDiscount,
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
      totalDiscount: totalDiscount,
      paidRevenue: paidRevenue,
      unpaidRevenue: unpaidRevenue,
      hasDelivery: hasDelivery,
      deliveryOrderCount: deliveryOrderCount,
      deliveryFeeTotal: deliveryFeeTotal,
      totalExpenses: totalExpenses,
      netProfit: netProfit,
    );
    // Continuous raster print — one uninterrupted strip, never clipped.
    await printService.printReportContinuous(bytes);
  }

  // ── Product sales receipt (products only) ─────────────────────────

  static Future<void> printProductSalesReport({
    required PrintService printService,
    required String shiftName,
    required List<
      ({String name, int qty, String category, List<String> extras})
    >
    products,
  }) async {
    if (products.isEmpty) return;
    final bytes = await buildProductSalesReportPdf(
      shiftName: shiftName,
      products: products,
    );
    // Continuous raster print so all categories print with no page clipping.
    await printService.printReportContinuous(bytes);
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
    double? totalDiscount,
    required double paidRevenue,
    required double unpaidRevenue,
    required bool hasDelivery,
    required int deliveryOrderCount,
    required double deliveryFeeTotal,
    required double totalExpenses,
    required double netProfit,
  }) async {
    final doc = pw.Document(theme: await _theme());
    // Single continuous page (infinite height). This PDF is NOT sent to the
    // thermal driver directly — it is rasterised to one long 1-bit image and
    // streamed to the printer as raw ESC/POS raster (see RasterReceipt), which
    // prints continuously with no page/clip concept. One tall page keeps the
    // whole report as a single seamless image.
    doc.addPage(
      pw.Page(
        pageFormat: _reportPageFormat,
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
            _buildRevenue(
              totalRevenue,
              totalDiscount,
              paidRevenue,
              unpaidRevenue,
            ),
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
    final bytes = await doc.save();
    Log.d(
      'ShiftReceiptBuilde',
      '🖨️ Shift report PDF: ${bytes.length} bytes (single continuous page for raster)',
    );
    return bytes;
  }

  static Future<Uint8List> buildProductSalesReportPdf({
    required String shiftName,
    required List<
      ({String name, int qty, String category, List<String> extras})
    >
    products,
  }) async {
    // Group products under their categories (uncategorised go last as «أخرى»).
    final grouped =
        <
          String,
          List<({String name, int qty, String category, List<String> extras})>
        >{};
    for (final p in products) {
      final cat = p.category.trim().isNotEmpty ? p.category.trim() : 'أخرى';
      grouped.putIfAbsent(cat, () => []).add(p);
    }
    final categoryNames = grouped.keys.toList()
      ..sort((a, b) {
        if (a == 'أخرى') return 1;
        if (b == 'أخرى') return -1;
        return a.compareTo(b);
      });

    final doc = pw.Document(theme: await _theme());
    // Single continuous page — rasterised and streamed as raw ESC/POS raster
    // (see RasterReceipt), so ALL categories print on one continuous strip
    // with no page/clip boundary.
    doc.addPage(
      pw.Page(
        pageFormat: _reportPageFormat,
        margin: const pw.EdgeInsets.only(left: 2, right: 2, top: 4, bottom: 6),
        textDirection: pw.TextDirection.rtl,
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            _productSalesHeader(shiftName),
            pw.SizedBox(height: 4),
            for (final cat in categoryNames) ...[
              _categoryHeader(cat, grouped[cat]!),
              _buildProductSalesTable(grouped[cat]!),
              pw.SizedBox(height: 4),
            ],
            pw.SizedBox(height: 3),
            _thickSep(),
            pw.SizedBox(height: 3),
            _buildFooter(),
          ],
        ),
      ),
    );
    final bytes = await doc.save();
    Log.d(
      'ShiftReceiptBuilde',
      '🖨️ Product-sales report PDF: ${bytes.length} bytes, '
          '${categoryNames.length} categories, ${products.length} products '
          '(single continuous page for raster)',
    );
    return bytes;
  }

  /// Category banner above its products table, with the group's total quantity.
  static pw.Widget _categoryHeader(
    String category,
    List<({String name, int qty, String category, List<String> extras})> items,
  ) {
    final totalQty = items.fold<int>(0, (s, p) => s + p.qty);
    // Bordered banner (no grey fill) — grey backgrounds dither into speckles
    // on 1-bit thermal printers.
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(vertical: 2, horizontal: 4),
      decoration: pw.BoxDecoration(border: pw.Border.all(width: 1.2)),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            category,
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(
            '$totalQty',
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
        ],
      ),
    );
  }

  static pw.Widget _productSalesHeader(String shiftName) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Center(
          child: pw.Text(
            'المنتجات المباعة',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Center(
          child: pw.Text(
            shiftName,
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),
        ),
        pw.SizedBox(height: 4),
        _thickSep(),
        pw.SizedBox(height: 3),
      ],
    );
  }

  static pw.Widget _buildProductSalesTable(
    List<({String name, int qty, String category, List<String> extras})>
    products,
  ) {
    pw.TextStyle hStyle() =>
        pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold);
    pw.TextStyle dStyle() => const pw.TextStyle(fontSize: 9);

    return pw.Table(
      border: const pw.TableBorder(
        top: pw.BorderSide(width: 0.8),
        bottom: pw.BorderSide(width: 0.8),
        left: pw.BorderSide.none,
        right: pw.BorderSide.none,
        horizontalInside: pw.BorderSide(width: 0.4),
        verticalInside: pw.BorderSide(width: 0.4),
      ),
      columnWidths: const {0: pw.FixedColumnWidth(22), 1: pw.FlexColumnWidth()},
      children: [
        pw.TableRow(
          decoration: const pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(width: 0.8)),
          ),
          children: [
            _tCell('كم', hStyle(), pw.TextAlign.center),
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
                  // RTL page: start = the RIGHT edge of the cell.
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      _trunc(p.name, 28),
                      style: dStyle(),
                      textAlign: pw.TextAlign.right,
                    ),
                    ...p.extras.map(
                      (ex) => pw.Text(
                        '+ $ex',
                        style: const pw.TextStyle(fontSize: 8),
                        textAlign: pw.TextAlign.right,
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
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Center(
          child: pw.Text(
            shiftName,
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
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
            child: pw.Text(label, style: style),
          ),
          pw.Text(value, style: style),
        ],
      ),
    );
  }

  // ── Section: Revenue ─────────────────────────────────────────────

  static pw.Widget _buildRevenue(
    double totalRevenue,
    double? totalDiscount,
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
        if (totalDiscount != null)
          _infoRow('إجمالي الخصومات', _fmtNum(totalDiscount)),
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
    // Solid black only — coloured/grey text dithers into dots on 1-bit
    // thermal printers. A negative net is marked with a minus sign instead.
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
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
            ),
            pw.Text(
              _fmtNum(netProfit),
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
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
      ),
    );
  }

  // ── Shared widget helpers ────────────────────────────────────────

  static pw.Widget _sectionTitle(String title) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 2, bottom: 2),
    child: pw.Text(
      title,
      style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
      textAlign: pw.TextAlign.right,
    ),
  );

  static pw.Widget _thinSep() => pw.Container(
    height: 0.8,
    decoration: const pw.BoxDecoration(color: PdfColors.black),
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
          // RTL: label sits at the right edge, value at the left edge.
          pw.Text(label, style: style),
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

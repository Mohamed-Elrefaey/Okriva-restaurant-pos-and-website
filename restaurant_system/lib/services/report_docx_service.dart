import 'dart:io';
import 'package:archive/archive.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:path_provider/path_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';

class ReportDocxService {
  static final _dateFmt = DateFormat('dd/MM/yyyy');
  static final _timeFmt = DateFormat('HH:mm');

  static Future<String> exportDocx({
    required String branchId,
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    final start = DateTime(startDate.year, startDate.month, startDate.day);
    final end =
        DateTime(endDate.year, endDate.month, endDate.day).add(const Duration(days: 1));

    final orders = await _queryOrders(branchId, start, end);
    final products = await _queryProductSummary(branchId, start, end);
    final itemsByOrder = await _queryAllItems(branchId, start, end);

    final docXml = _buildDocumentXml(orders, products, itemsByOrder, startDate, endDate);

    final archive = Archive()
      ..addFile(ArchiveFile('[Content_Types].xml', _contentTypes.length,
          _contentTypes.codeUnits))
      ..addFile(ArchiveFile('_rels/.rels', _rels.length, _rels.codeUnits))
      ..addFile(ArchiveFile('word/document.xml', docXml.length, docXml.codeUnits))
      ..addFile(ArchiveFile('word/_rels/document.xml.rels',
          _documentRels.length, _documentRels.codeUnits))
      ..addFile(ArchiveFile('word/styles.xml', _styles.length, _styles.codeUnits))
      ..addFile(ArchiveFile('docProps/core.xml', _coreXml.length, _coreXml.codeUnits));

    final bytes = ZipEncoder().encode(archive);
    if (bytes == null) throw Exception('فشل إنشاء ملف Word');

    final fileFmt = DateFormat('yyyy-MM-dd');
    final filename =
        'report_${fileFmt.format(startDate)}_to_${fileFmt.format(endDate)}.docx';
    return _saveFile(bytes, filename);
  }

  // ── SQL ────────────────────────────────────────────────────────────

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

  // ── XML builders ──────────────────────────────────────────────────

  static String _buildDocumentXml(
    List<Map<String, dynamic>> orders,
    List<Map<String, dynamic>> products,
    Map<String, List<Map<String, dynamic>>> itemsByOrder,
    DateTime startDate,
    DateTime endDate,
  ) {
    final buf = StringBuffer();
    buf.write('''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:wpc="http://schemas.microsoft.com/office/word/2010/wordprocessingCanvas"
  xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006"
  xmlns:o="urn:schemas-microsoft-com:office:office"
  xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"
  xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math"
  xmlns:v="urn:schemas-microsoft-com:vml"
  xmlns:wp14="http://schemas.microsoft.com/office/word/2010/wordprocessingDrawing"
  xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"
  xmlns:w10="urn:schemas-microsoft-com:office:word"
  xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
  xmlns:w14="http://schemas.microsoft.com/office/word/2010/wordml"
  xmlns:wpg="http://schemas.microsoft.com/office/word/2010/wordprocessingGroup"
  xmlns:wpi="http://schemas.microsoft.com/office/word/2010/wordprocessingInk"
  xmlns:wne="http://schemas.microsoft.com/office/word/2006/wordml"
  xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape"
  mc:Ignorable="w14 wp14">
<w:body>
''');

    // Title
    buf.write(_heading('تقرير المبيعات', 'Title'));
    buf.write(_para(
        'الفترة: ${_dateFmt.format(startDate)} – ${_dateFmt.format(endDate)}',
        style: 'Subtitle'));
    buf.write(_para(
        'تاريخ الإنشاء: ${DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now())}',
        style: 'Subtitle'));
    buf.write(_spacer());

    // ── Summary table ──
    final totalOrders = orders.length;
    final totalRevenue = orders.fold<double>(
        0, (s, o) => s + ((o['total'] as num?) ?? 0).toDouble());
    final totalDelivery = orders.fold<double>(
        0, (s, o) => s + ((o['delivery_fee'] as num?) ?? 0).toDouble());
    final avgOrder = totalOrders > 0 ? totalRevenue / totalOrders : 0.0;
    final paidCount = orders.where((o) => o['is_paid'] == 1).length;
    final deliveryCount = orders.where((o) => o['type'] == 'DELIVERY').length;
    final dineInCount = orders.where((o) => o['type'] == 'DINE_IN').length;
    final pickupCount =
        orders.where((o) => (o['type'] as String? ?? '').contains('PICKUP')).length;
    final completedCount =
        orders.where((o) => o['status'] == 'COMPLETED').length;
    final cancelledCount = orders
        .where((o) => o['status'] == 'CANCELLED' || o['status'] == 'REJECTED')
        .length;

    buf.write(_heading('ملخص التقرير', 'Heading1'));
    buf.write(_twoColTable([
      ['إجمالي الطلبات', '$totalOrders'],
      ['إجمالي الإيرادات', '${totalRevenue.toStringAsFixed(2)} ج.م'],
      ['متوسط قيمة الطلب', '${avgOrder.toStringAsFixed(2)} ج.م'],
      ['إجمالي رسوم التوصيل', '${totalDelivery.toStringAsFixed(2)} ج.م'],
      ['الطلبات المدفوعة', '$paidCount'],
      ['الطلبات غير المدفوعة', '${totalOrders - paidCount}'],
      ['توصيل', '$deliveryCount'],
      ['صالة', '$dineInCount'],
      ['استلام', '$pickupCount'],
      ['مكتملة', '$completedCount'],
      ['ملغية / مرفوضة', '$cancelledCount'],
    ]));
    buf.write(_spacer());

    // ── Orders table ──
    buf.write(_heading('تفاصيل الطلبات', 'Heading1'));
    final orderRows = orders.map((o) {
      DateTime? dt;
      try {
        dt = DateTime.parse(o['created_at'] as String? ?? '').toLocal();
      } catch (_) {}
      return [
        o['order_number']?.toString() ?? '',
        dt != null ? '${_dateFmt.format(dt)} ${_timeFmt.format(dt)}' : '',
        o['customer_name']?.toString() ?? '',
        o['customer_phone']?.toString() ?? '',
        _typeLabel(o['type'] as String? ?? ''),
        _statusLabel(o['status'] as String? ?? ''),
        o['is_paid'] == 1 ? 'مدفوع' : 'غير مدفوع',
        ((o['total'] as num?) ?? 0).toDouble().toStringAsFixed(2),
      ];
    }).toList();
    buf.write(_multiColTable(
      headers: ['رقم الطلب', 'التاريخ', 'العميل', 'الهاتف', 'النوع', 'الحالة', 'الدفع', 'الإجمالي'],
      rows: orderRows,
    ));
    buf.write(_spacer());

    // ── Products table ──
    if (products.isNotEmpty) {
      buf.write(_heading('ملخص المنتجات', 'Heading1'));
      final prodRows = products.map((p) {
        final rev = ((p['total_revenue'] as num?) ?? 0).toDouble();
        final pct = totalRevenue > 0
            ? '${(rev / totalRevenue * 100).toStringAsFixed(1)}%'
            : '0.0%';
        return [
          p['product_name']?.toString() ?? '',
          p['size_name']?.toString() ?? '-',
          (p['total_quantity'] as num?)?.toString() ?? '0',
          ((p['avg_unit_price'] as num?) ?? 0).toDouble().toStringAsFixed(2),
          rev.toStringAsFixed(2),
          pct,
        ];
      }).toList();
      buf.write(_multiColTable(
        headers: ['المنتج', 'الحجم', 'الكمية', 'متوسط السعر', 'الإيرادات', 'النسبة'],
        rows: prodRows,
      ));
      buf.write(_spacer());
    }

    // ── Per-order detail sections ──
    buf.write(_heading('تفاصيل كل طلب', 'Heading1'));
    for (final o in orders) {
      DateTime? dt;
      try {
        dt = DateTime.parse(o['created_at'] as String? ?? '').toLocal();
      } catch (_) {}

      buf.write(_heading(
          'طلب #${o['order_number']} — '
          '${dt != null ? '${_dateFmt.format(dt)} ${_timeFmt.format(dt)}' : ''}',
          'Heading2'));

      // Customer info
      buf.write(_para('العميل: ${o['customer_name'] ?? ''} | الهاتف: ${o['customer_phone'] ?? ''}'));
      buf.write(_para('النوع: ${_typeLabel(o['type'] as String? ?? '')} | الحالة: ${_statusLabel(o['status'] as String? ?? '')} | ${o['is_paid'] == 1 ? 'مدفوع' : 'غير مدفوع'}'));

      final addr = o['delivery_address'] as String?;
      if (addr != null && addr.isNotEmpty) {
        buf.write(_para('العنوان: $addr'));
      }

      // Items table
      final items = itemsByOrder[o['id'] as String] ?? [];
      if (items.isNotEmpty) {
        final itemRows = items.map((item) => [
              item['product_name']?.toString() ?? '',
              item['size_name']?.toString() ?? '-',
              (item['quantity'] as num?)?.toString() ?? '0',
              ((item['unit_price'] as num?) ?? 0).toDouble().toStringAsFixed(2),
              ((item['total_price'] as num?) ?? 0).toDouble().toStringAsFixed(2),
            ]).toList();
        buf.write(_multiColTable(
          headers: ['المنتج', 'الحجم', 'الكمية', 'سعر الوحدة', 'الإجمالي'],
          rows: itemRows,
          compact: true,
        ));
      } else {
        buf.write(_para('لا توجد منتجات مسجلة'));
      }

      // Totals
      final subtotal = ((o['subtotal'] as num?) ?? 0).toDouble();
      final deliveryFee = ((o['delivery_fee'] as num?) ?? 0).toDouble();
      final total = ((o['total'] as num?) ?? 0).toDouble();
      buf.write(_twoColTable([
        if (deliveryFee > 0) ...[
          ['المجموع الفرعي', '${subtotal.toStringAsFixed(2)} ج.م'],
          ['رسوم التوصيل', '${deliveryFee.toStringAsFixed(2)} ج.م'],
        ],
        ['الإجمالي الكلي', '${total.toStringAsFixed(2)} ج.م'],
      ], compact: true));
      buf.write(_spacer());
    }

    buf.write('<w:sectPr><w:pgSz w:w="12240" w:h="15840"/>'
        '<w:bidi/>'
        '</w:sectPr>');
    buf.write('</w:body></w:document>');
    return buf.toString();
  }

  // ── XML paragraph helpers ─────────────────────────────────────────

  static String _esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static String _heading(String text, String style) => '''
<w:p>
  <w:pPr><w:pStyle w:val="$style"/><w:bidi/><w:jc w:val="right"/></w:pPr>
  <w:r><w:rPr><w:rtl/></w:rPr><w:t>${_esc(text)}</w:t></w:r>
</w:p>''';

  static String _para(String text, {String? style}) {
    final stylePart =
        style != null ? '<w:pStyle w:val="$style"/>' : '';
    return '''
<w:p>
  <w:pPr>$stylePart<w:bidi/><w:jc w:val="right"/></w:pPr>
  <w:r><w:rPr><w:rtl/></w:rPr><w:t xml:space="preserve">${_esc(text)}</w:t></w:r>
</w:p>''';
  }

  static String _spacer() => '<w:p><w:pPr><w:bidi/></w:pPr></w:p>';

  static String _twoColTable(List<List<String>> rows, {bool compact = false}) {
    final colW = compact ? '2200' : '3000';
    final buf = StringBuffer();
    buf.write('<w:tbl>'
        '<w:tblPr>'
        '<w:tblStyle w:val="TableGrid"/>'
        '<w:tblW w:w="0" w:type="auto"/>'
        '<w:bidiVisual/>'
        '<w:tblLook w:val="04A0"/>'
        '</w:tblPr>'
        '<w:tblGrid>'
        '<w:gridCol w:w="$colW"/>'
        '<w:gridCol w:w="$colW"/>'
        '</w:tblGrid>');
    for (int i = 0; i < rows.length; i++) {
      final isHdr = false;
      final bg = (i.isOdd && !isHdr) ? 'F5F5F5' : 'FFFFFF';
      buf.write(_tableRow(rows[i], bg: bg, bold: false));
    }
    buf.write('</w:tbl>');
    return buf.toString();
  }

  static String _multiColTable({
    required List<String> headers,
    required List<List<String>> rows,
    bool compact = false,
  }) {
    final colCount = headers.length;
    final colW = compact ? '1400' : '1800';
    final buf = StringBuffer();
    buf.write('<w:tbl>'
        '<w:tblPr>'
        '<w:tblStyle w:val="TableGrid"/>'
        '<w:tblW w:w="0" w:type="auto"/>'
        '<w:bidiVisual/>'
        '<w:tblLook w:val="04A0"/>'
        '</w:tblPr>'
        '<w:tblGrid>');
    for (int i = 0; i < colCount; i++) {
      buf.write('<w:gridCol w:w="$colW"/>');
    }
    buf.write('</w:tblGrid>');
    buf.write(_tableRow(headers, bg: '1976D2', bold: true, fontColor: 'FFFFFF'));
    for (int i = 0; i < rows.length; i++) {
      final bg = i.isOdd ? 'F5F5F5' : 'FFFFFF';
      buf.write(_tableRow(rows[i], bg: bg, bold: false));
    }
    buf.write('</w:tbl>');
    return buf.toString();
  }

  static String _tableRow(List<String> cells,
      {required String bg, required bool bold, String fontColor = '000000'}) {
    final buf = StringBuffer();
    buf.write('<w:tr>');
    for (final cell in cells) {
      buf.write('''<w:tc>
  <w:tcPr>
    <w:shd w:val="clear" w:color="auto" w:fill="$bg"/>
    <w:tcMar><w:top w:w="60" w:type="dxa"/><w:left w:w="120" w:type="dxa"/>
    <w:bottom w:w="60" w:type="dxa"/><w:right w:w="120" w:type="dxa"/></w:tcMar>
  </w:tcPr>
  <w:p>
    <w:pPr><w:bidi/><w:jc w:val="right"/></w:pPr>
    <w:r>
      <w:rPr>
        <w:rtl/>
        ${bold ? '<w:b/><w:bCs/>' : ''}
        <w:color w:val="$fontColor"/>
        <w:sz w:val="18"/><w:szCs w:val="18"/>
      </w:rPr>
      <w:t xml:space="preserve">${_esc(cell)}</w:t>
    </w:r>
  </w:p>
</w:tc>''');
    }
    buf.write('</w:tr>');
    return buf.toString();
  }

  // ── Save ──────────────────────────────────────────────────────────

  static Future<String> _saveFile(List<int> bytes, String filename) async {
    Directory? dir;
    try {
      dir = await getDownloadsDirectory();
    } catch (_) {}
    dir ??= await getApplicationDocumentsDirectory();
    final file = File('${dir.path}\\$filename');
    await file.writeAsBytes(bytes);
    return file.path;
  }

  // ── Labels ────────────────────────────────────────────────────────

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

  static String _statusLabel(String status) {
    switch (status) {
      case 'NEW':
        return 'جديد';
      case 'ACCEPTED':
        return 'مقبول';
      case 'PREPARING':
        return 'قيد التحضير';
      case 'READY':
        return 'جاهز';
      case 'COMPLETED':
        return 'مكتمل';
      case 'CANCELLED':
        return 'ملغي';
      case 'REJECTED':
        return 'مرفوض';
      default:
        return status;
    }
  }

  // ── Static Open XML boilerplate ───────────────────────────────────

  static const _contentTypes = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
  <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>
</Types>''';

  static const _rels = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>
</Relationships>''';

  static const _documentRels = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
</Relationships>''';

  static const _styles = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
          xmlns:w14="http://schemas.microsoft.com/office/word/2010/wordml">
  <w:docDefaults>
    <w:rPrDefault>
      <w:rPr>
        <w:rtl/>
        <w:lang w:val="ar-SA" w:eastAsia="ar-SA" w:bidi="ar-SA"/>
      </w:rPr>
    </w:rPrDefault>
    <w:pPrDefault>
      <w:pPr><w:bidi/><w:jc w:val="right"/></w:pPr>
    </w:pPrDefault>
  </w:docDefaults>
  <w:style w:type="paragraph" w:styleId="Normal">
    <w:name w:val="Normal"/>
    <w:pPr><w:bidi/><w:jc w:val="right"/></w:pPr>
    <w:rPr><w:rtl/><w:sz w:val="22"/><w:szCs w:val="22"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Title">
    <w:name w:val="Title"/>
    <w:pPr><w:bidi/><w:jc w:val="center"/></w:pPr>
    <w:rPr><w:rtl/><w:b/><w:bCs/><w:color w:val="1565C0"/><w:sz w:val="52"/><w:szCs w:val="52"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Subtitle">
    <w:name w:val="Subtitle"/>
    <w:pPr><w:bidi/><w:jc w:val="center"/></w:pPr>
    <w:rPr><w:rtl/><w:color w:val="757575"/><w:sz w:val="24"/><w:szCs w:val="24"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading1">
    <w:name w:val="heading 1"/>
    <w:pPr>
      <w:bidi/>
      <w:jc w:val="right"/>
      <w:spacing w:before="240" w:after="120"/>
    </w:pPr>
    <w:rPr><w:rtl/><w:b/><w:bCs/><w:color w:val="1976D2"/><w:sz w:val="32"/><w:szCs w:val="32"/></w:rPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading2">
    <w:name w:val="heading 2"/>
    <w:pPr>
      <w:bidi/>
      <w:jc w:val="right"/>
      <w:spacing w:before="200" w:after="80"/>
    </w:pPr>
    <w:rPr><w:rtl/><w:b/><w:bCs/><w:color w:val="1565C0"/><w:sz w:val="26"/><w:szCs w:val="26"/></w:rPr>
  </w:style>
  <w:style w:type="table" w:styleId="TableGrid">
    <w:name w:val="Table Grid"/>
    <w:tblPr>
      <w:tblBorders>
        <w:top w:val="single" w:sz="4" w:space="0" w:color="BDBDBD"/>
        <w:left w:val="single" w:sz="4" w:space="0" w:color="BDBDBD"/>
        <w:bottom w:val="single" w:sz="4" w:space="0" w:color="BDBDBD"/>
        <w:right w:val="single" w:sz="4" w:space="0" w:color="BDBDBD"/>
        <w:insideH w:val="single" w:sz="4" w:space="0" w:color="BDBDBD"/>
        <w:insideV w:val="single" w:sz="4" w:space="0" w:color="BDBDBD"/>
      </w:tblBorders>
    </w:tblPr>
  </w:style>
</w:styles>''';

  static const _coreXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties"
  xmlns:dc="http://purl.org/dc/elements/1.1/">
  <dc:title>تقرير المبيعات</dc:title>
  <dc:creator>QuickServe POS</dc:creator>
</cp:coreProperties>''';
}

import 'dart:convert';
import 'dart:io';

import 'package:csv/csv.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';

/// Generates daily and monthly CSV reports from the local SQLite database.
/// Works fully offline — no network required.
class ReportExportService {
  static const arabicMonths = [
    'يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو',
    'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر',
  ];

  // ── Public entry points ────────────────────────────────────────

  static Future<String> exportDailyReport({
    required String branchId,
    required DateTime date,
  }) async {
    final start = DateTime(date.year, date.month, date.day);
    final end = start.add(const Duration(days: 1));
    return _generateAndSave(
      branchId: branchId,
      startDate: start,
      endDate: end,
      title: 'تقرير يومي - ${DateFormat('dd/MM/yyyy').format(date)}',
      filename: 'daily_report_${DateFormat('yyyy-MM-dd').format(date)}.csv',
    );
  }

  static Future<String> exportMonthlyReport({
    required String branchId,
    required int year,
    required int month,
  }) async {
    final start = DateTime(year, month, 1);
    final end = DateTime(year, month + 1, 1);
    return _generateAndSave(
      branchId: branchId,
      startDate: start,
      endDate: end,
      title: 'تقرير شهري - ${arabicMonths[month - 1]} $year',
      filename: 'monthly_report_${year}_${month.toString().padLeft(2, '0')}.csv',
    );
  }

  /// Export all orders between [startDate] and [endDate] inclusive.
  static Future<String> exportRangeReport({
    required String branchId,
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    final start = DateTime(startDate.year, startDate.month, startDate.day);
    // endDate is inclusive — advance by 1 day so the SQL `< end` covers the full day
    final end = DateTime(endDate.year, endDate.month, endDate.day)
        .add(const Duration(days: 1));
    final displayFmt = DateFormat('dd/MM/yyyy');
    final fileFmt = DateFormat('yyyy-MM-dd');
    return _generateAndSave(
      branchId: branchId,
      startDate: start,
      endDate: end,
      title:
          'تقرير الفترة: ${displayFmt.format(startDate)} - ${displayFmt.format(endDate)}',
      filename:
          'report_${fileFmt.format(startDate)}_to_${fileFmt.format(endDate)}.csv',
    );
  }

  // ── Internal ───────────────────────────────────────────────────

  static Future<String> _generateAndSave({
    required String branchId,
    required DateTime startDate,
    required DateTime endDate,
    required String title,
    required String filename,
  }) async {
    final orders = await _queryOrders(
      branchId: branchId,
      startDate: startDate,
      endDate: endDate,
    );
    final products = await _queryProductSummary(
      branchId: branchId,
      startDate: startDate,
      endDate: endDate,
    );
    final content = _buildCsv(title: title, orders: orders, products: products);
    return _saveFile(content, filename);
  }

  static Future<List<Map<String, dynamic>>> _queryOrders({
    required String branchId,
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    final db = await OfflineDatabaseService.database;
    return db.rawQuery(
      '''
      SELECT id, order_number, type, status, source,
             customer_name, customer_phone,
             subtotal, delivery_fee, total, is_paid,
             created_at
      FROM "order"
      WHERE restaurant_id = ?
        AND (deleted IS NULL OR deleted = 0)
        AND created_at >= ?
        AND created_at < ?
      ORDER BY created_at ASC
      ''',
      [
        branchId,
        startDate.toIso8601String(),
        endDate.toIso8601String(),
      ],
    );
  }

  static Future<List<Map<String, dynamic>>> _queryProductSummary({
    required String branchId,
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    final db = await OfflineDatabaseService.database;
    return db.rawQuery(
      '''
      SELECT oi.product_name,
             oi.size_name,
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
      ''',
      [
        branchId,
        startDate.toIso8601String(),
        endDate.toIso8601String(),
      ],
    );
  }

  static String _buildCsv({
    required String title,
    required List<Map<String, dynamic>> orders,
    required List<Map<String, dynamic>> products,
  }) {
    final rows = <List<dynamic>>[];
    final timeFmt = DateFormat('dd/MM/yyyy HH:mm');
    final nowFmt = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());

    // Aggregates
    final totalOrders = orders.length;
    final totalRevenue = orders.fold<double>(
        0, (s, o) => s + ((o['total'] as num?) ?? 0).toDouble());
    final totalDelivery = orders.fold<double>(
        0, (s, o) => s + ((o['delivery_fee'] as num?) ?? 0).toDouble());
    final avgOrder = totalOrders > 0 ? totalRevenue / totalOrders : 0.0;
    final paidCount = orders.where((o) => o['is_paid'] == 1).length;

    // ── Header ───────────────────────────────────────────────────
    rows
      ..add([title])
      ..add(['تاريخ الإنشاء: $nowFmt'])
      ..add([]);

    // ── Summary ──────────────────────────────────────────────────
    rows
      ..add(['=== ملخص التقرير ==='])
      ..add(['إجمالي الطلبات', totalOrders])
      ..add(['إجمالي الإيرادات', '${totalRevenue.toStringAsFixed(2)} ج.م'])
      ..add(['متوسط قيمة الطلب', '${avgOrder.toStringAsFixed(2)} ج.م'])
      ..add(['إجمالي رسوم التوصيل', '${totalDelivery.toStringAsFixed(2)} ج.م'])
      ..add(['الطلبات المدفوعة', paidCount])
      ..add(['الطلبات غير المدفوعة', totalOrders - paidCount])
      ..add([]);

    // ── Order Details ─────────────────────────────────────────────
    rows.add(['=== تفاصيل الطلبات ===']);
    rows.add([
      'رقم الطلب',
      'التاريخ والوقت',
      'اسم العميل',
      'هاتف العميل',
      'نوع الطلب',
      'مصدر الطلب',
      'الحالة',
      'حالة الدفع',
      'المجموع الفرعي (ج.م)',
      'رسوم التوصيل (ج.م)',
      'الإجمالي (ج.م)',
    ]);
    for (final o in orders) {
      DateTime? dt;
      try {
        dt = DateTime.parse(o['created_at'] as String? ?? '').toLocal();
      } catch (_) {}
      rows.add([
        o['order_number'] ?? '',
        dt != null ? timeFmt.format(dt) : (o['created_at'] ?? ''),
        o['customer_name'] ?? '',
        o['customer_phone'] ?? '',
        _typeLabel(o['type'] as String? ?? ''),
        o['source'] == 'WEB' ? 'ويب' : 'كاشير',
        _statusLabel(o['status'] as String? ?? ''),
        o['is_paid'] == 1 ? 'مدفوع' : 'غير مدفوع',
        ((o['subtotal'] as num?) ?? 0).toDouble().toStringAsFixed(2),
        ((o['delivery_fee'] as num?) ?? 0).toDouble().toStringAsFixed(2),
        ((o['total'] as num?) ?? 0).toDouble().toStringAsFixed(2),
      ]);
    }
    rows.add([]);

    // ── Product Summary ────────────────────────────────────────────
    if (products.isNotEmpty) {
      rows.add(['=== ملخص المنتجات ===']);
      rows.add([
        'اسم المنتج',
        'الحجم',
        'الكمية المباعة',
        'متوسط السعر (ج.م)',
        'الإيرادات (ج.م)',
        'نسبة المبيعات',
      ]);
      for (final p in products) {
        final rev = ((p['total_revenue'] as num?) ?? 0).toDouble();
        final pct = totalRevenue > 0
            ? (rev / totalRevenue * 100).toStringAsFixed(1)
            : '0.0';
        rows.add([
          p['product_name'] ?? '',
          p['size_name'] ?? '-',
          p['total_quantity'] ?? 0,
          ((p['avg_unit_price'] as num?) ?? 0).toDouble().toStringAsFixed(2),
          rev.toStringAsFixed(2),
          '$pct%',
        ]);
      }
    }

    // CRLF so Excel on Windows parses line breaks correctly
    return const ListToCsvConverter(eol: '\r\n').convert(rows);
  }

  static Future<String> _saveFile(String content, String filename) async {
    Directory? dir;
    try {
      dir = await getDownloadsDirectory();
    } catch (_) {}
    dir ??= await getApplicationDocumentsDirectory();

    final file = File('${dir.path}\\$filename');
    // UTF-8 BOM — makes Excel open Arabic text without garbling
    await file.writeAsBytes([0xEF, 0xBB, 0xBF, ...utf8.encode(content)]);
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
}

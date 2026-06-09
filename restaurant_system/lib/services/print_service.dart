import 'dart:io';
import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:quickserve_shared/models/order_model.dart';
import 'package:quickserve_shared/models/web_order_model.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/providers/time_settings_provider.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'package:restaurant_system/services/esc_pos_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ---------------------------------------------------------------------------
// PrintService
// Wraps PDF generation (pdf package) + Windows printing (printing package).
// Logo is read from SharedPreferences (stored by SettingsProvider) so the
// print service doesn't need a BuildContext to access the provider tree.
// ---------------------------------------------------------------------------

enum PrinterLiveStatus { offline, present, ready }

class PrintService {
  final RestaurantApiService _api;

  // Simple in-memory printer config cache — invalidated when admin changes settings.
  List<Map<String, dynamic>>? _printerCache;

  PrintService(this._api);

  // ── Cache control ──────────────────────────────────────────────────────────

  static const _kPrintersKey = 'cached_printers_json';

  void invalidatePrinterCache() => _printerCache = null;

  Future<List<Map<String, dynamic>>> _getPrinters() async {
    if (_printerCache != null) return _printerCache!;
    try {
      final fetched = await _api.getPrinters();
      _printerCache = fetched;
      // Persist so print works offline after at least one successful fetch
      final prefs = await SharedPreferences.getInstance();
      prefs.setString(_kPrintersKey, jsonEncode(fetched));
      return _printerCache!;
    } catch (_) {
      // API unavailable — try SharedPreferences fallback
      try {
        final prefs = await SharedPreferences.getInstance();
        final cached = prefs.getString(_kPrintersKey);
        if (cached != null && cached.isNotEmpty) {
          final list = jsonDecode(cached) as List;
          _printerCache = list.cast<Map<String, dynamic>>();
          return _printerCache!;
        }
      } catch (_) {}
      return [];
    }
  }

  // ── Public API ─────────────────────────────────────────────────────────────

  Future<bool> hasReadyPrinter() async {
    try {
      final printers = await _getPrinters();
      return printers.any((p) => p['isActive'] == true);
    } catch (_) {
      return false;
    }
  }

  /// Live status stream for a single printer. Probes every 5 s.
  Stream<PrinterLiveStatus> watchStatus(String printerId) async* {
    while (true) {
      yield await _probePrinterStatus(printerId);
      await Future.delayed(const Duration(seconds: 5));
    }
  }

  Future<PrinterLiveStatus> _probePrinterStatus(String printerId) async {
    try {
      final printers = await _getPrinters();
      final printer = printers.cast<Map<String, dynamic>?>().firstWhere(
        (p) => p?['id'] == printerId,
        orElse: () => null,
      );
      if (printer == null) return PrinterLiveStatus.offline;

      // Use same field resolution as _dispatch()
      final connection =
          (printer['connection'] as String? ??
                  printer['connectionType'] as String? ??
                  '')
              .toUpperCase();

      final address = (printer['address'] as String? ?? '').trim();
      final name = (printer['name'] as String? ?? '').trim();
      final target = address.isNotEmpty ? address : name;

      if ((connection == 'USB' || connection == 'WINDOWS' || connection == 'BLUETOOTH') &&
          target.isNotEmpty) {
        final info = await getPrinterStatus(target);
        return info['online'] == true
            ? PrinterLiveStatus.ready
            : PrinterLiveStatus.offline;
      }

      if (connection == 'TCP' && target.isNotEmpty) {
        final parts = target.split(':');
        final host = parts[0].trim();
        final port = parts.length > 1
            ? int.tryParse(parts[1].trim()) ?? 9100
            : 9100;
        try {
          final socket = await Socket.connect(
            host,
            port,
            timeout: const Duration(seconds: 2),
          );
          socket.destroy();
          return PrinterLiveStatus.ready;
        } on SocketException {
          return PrinterLiveStatus.offline;
        }
      }

      return PrinterLiveStatus.present;
    } catch (_) {
      return PrinterLiveStatus.offline;
    }
  }

  /// Dispatch a pre-built PDF to the active INVOICE printer (used by report receipt).
  Future<void> printReportPdf(Uint8List pdfBytes) =>
      _dispatch(pdfBytes, role: 'INVOICE');

  /// Kitchen receipt — no logo, item list only.
  Future<void> printKitchenReceipt(Order order) => _printKitchen(order);

  /// Kitchen receipt (alias used by some screens).
  Future<void> printKitchenReceiptFromOrder(Order order) =>
      _printKitchen(order);

  /// Customer invoice — with logo, totals, payment method.
  Future<void> printCustomerInvoice(Order order) =>
      _printInvoice(order, role: 'INVOICE');

  /// Dine-in invoice (same as customer invoice).
  Future<void> printDineInInvoice(Order order) =>
      _printInvoice(order, role: 'INVOICE');

  /// Pickup invoice.
  Future<void> printPickupInvoice(Order order) =>
      _printInvoice(order, role: 'INVOICE');

  /// Delivery receipt — prints two copies by default.
  Future<void> printDeliveryReceiptFromOrder(
    Order order, {
    int copies = 2,
  }) async {
    for (var i = 0; i < copies; i++) {
      await _printInvoice(order, role: 'INVOICE');
    }
  }

  /// Send ESC/POS cash drawer kick to the active invoice printer.
  /// TCP printers receive the raw bytes directly; USB/Windows printers use the
  /// Win32 spooler API (winspool.Drv) to bypass GDI and write raw bytes.
  Future<void> openCashDrawer() async {
    // ESC p pin t1 t2 — standard drawer kick for pin-2 (most thermal printers)
    final drawerKick = Uint8List.fromList([0x1B, 0x70, 0x00, 0x19, 0xFA]);

    try {
      final printers = await _getPrinters();
      final invoicePrinters = printers.where((p) {
        final type = (p['type'] as String? ?? '').toUpperCase();
        return p['isActive'] == true && (type == 'INVOICE' || type == 'BOTH');
      }).toList();

      if (invoicePrinters.isEmpty) {
        debugPrint('⚠️ openCashDrawer: no active invoice printer configured');
        return;
      }

      for (final printer in invoicePrinters) {
        final connection =
            (printer['connection'] as String? ??
                    printer['connectionType'] as String? ??
                    '')
                .toUpperCase();
        final address = (printer['address'] as String? ?? '').trim();
        final name = (printer['name'] as String? ?? '').trim();
        final target = address.isNotEmpty ? address : name;

        if (connection == 'TCP' && target.isNotEmpty) {
          await _dispatchViaTcp(drawerKick, address: target);
          debugPrint('✅ Cash drawer kick sent via TCP → $target');
        } else if ((connection == 'USB' || connection == 'WINDOWS') &&
            target.isNotEmpty) {
          await _sendRawToWindowsPrinter(drawerKick, printerName: target);
        }
      }
    } catch (e) {
      debugPrint('⚠️ openCashDrawer error: $e');
    }
  }

  /// Writes raw bytes to a Windows USB thermal printer via the Win32 spooler.
  /// Required for ESC/POS commands (e.g., cash drawer kick) that must not be
  /// processed by GDI rendering.
  Future<void> _sendRawToWindowsPrinter(
    Uint8List bytes, {
    required String printerName,
  }) async {
    final byteList = bytes.map((b) => b.toString()).join(', ');
    final script =
        '''
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public class RawPrint {
  [DllImport("winspool.Drv", CharSet=CharSet.Ansi, SetLastError=true)]
  public static extern bool OpenPrinter(string n, out IntPtr h, IntPtr d);
  [DllImport("winspool.Drv", SetLastError=true)]
  public static extern bool ClosePrinter(IntPtr h);
  [DllImport("winspool.Drv", CharSet=CharSet.Ansi, SetLastError=true)]
  public static extern int StartDocPrinterA(IntPtr h, int lv, ref DocInfo di);
  [DllImport("winspool.Drv", SetLastError=true)]
  public static extern bool EndDocPrinter(IntPtr h);
  [DllImport("winspool.Drv", SetLastError=true)]
  public static extern bool StartPagePrinter(IntPtr h);
  [DllImport("winspool.Drv", SetLastError=true)]
  public static extern bool EndPagePrinter(IntPtr h);
  [DllImport("winspool.Drv", SetLastError=true)]
  public static extern bool WritePrinter(IntPtr h, byte[] b, int n, out int w);
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Ansi)]
  public struct DocInfo { public int cbSize; public string pDocName; public string pOutputFile; public string pDatatype; }
}
"@ -ErrorAction SilentlyContinue
\$h=[IntPtr]::Zero
[RawPrint]::OpenPrinter("$printerName", [ref]\$h, [IntPtr]::Zero) | Out-Null
\$di=New-Object RawPrint+DocInfo; \$di.cbSize=16; \$di.pDocName="Drawer"; \$di.pDatatype="RAW"
[RawPrint]::StartDocPrinterA(\$h, 1, [ref]\$di) | Out-Null
[RawPrint]::StartPagePrinter(\$h) | Out-Null
\$b=[byte[]]($byteList)
\$w=0; [RawPrint]::WritePrinter(\$h, \$b, \$b.Length, [ref]\$w) | Out-Null
[RawPrint]::EndPagePrinter(\$h) | Out-Null
[RawPrint]::EndDocPrinter(\$h) | Out-Null
[RawPrint]::ClosePrinter(\$h) | Out-Null
''';

    try {
      final result = await Process.run('powershell', [
        '-NonInteractive',
        '-NoProfile',
        '-Command',
        script,
      ]);
      if (result.exitCode == 0) {
        debugPrint(
          '✅ Cash drawer kick sent via Windows spooler → $printerName',
        );
      } else {
        debugPrint('⚠️ Cash drawer Windows spooler error: ${result.stderr}');
      }
    } catch (e) {
      debugPrint('⚠️ Cash drawer Windows process error: $e');
    }
  }

  /// Kitchen receipt for a web order (converts to printable format).
  /// [simpleOrderNumber] overrides the display number on the receipt
  /// (e.g. "WEB-1042" assigned locally at the time of acceptance).
  Future<void> printKitchenReceiptFromWebOrder(
    WebOrder order, {
    String? simpleOrderNumber,
  }) async {
    final syntheticOrder = Order(
      id: order.id,
      orderNumber: order.orderNumber,
      serialNumber: 0,
      simpleOrderNumber: simpleOrderNumber ?? order.orderNumber,
      type: order.orderType,
      status: order.status,
      customerId: '',
      customerPhone: order.customerPhone,
      customerName: order.customerName,
      subtotal: order.subtotal,
      total: order.total,
      createdAt: order.createdAt,
      updatedAt: order.updatedAt,
      items: order.items
          .map(
            (i) => OrderItem(
              id: i.productId,
              productId: i.productId,
              productName: i.productName,
              sizeName: i.sizeName,
              sizePrice: i.sizePrice,
              quantity: i.quantity,
              unitPrice: i.unitPrice,
              totalPrice: i.totalPrice,
              notes: i.notes,
              extras: i.extras
                  .map<OrderItemExtra>(
                    (e) => OrderItemExtra(
                      id: e.extraId,
                      extraId: e.extraId,
                      extraName: e.extraName,
                      quantity: e.quantity,
                      unitPrice: e.unitPrice,
                      totalPrice: e.totalPrice,
                    ),
                  )
                  .toList(),
            ),
          )
          .toList(),
    );
    await _printKitchen(syntheticOrder);
  }

  /// Test print — sends a test page to the specified printer silently.
  Future<void> testPrint({
    String? connection,
    String? address,
    String? printerName,
    bool asciiOnly = false,
  }) async {
    final pdf = await _buildTestPdf();
    final escPos = await EscPosHelper.buildTestReceipt();
    final conn = (connection ?? '').toUpperCase();
    // 'address' carries the Windows printer name for USB/WINDOWS printers.
    // Fall back to printerName for legacy call-sites.
    final target = (address?.isNotEmpty == true ? address : printerName) ?? '';

    if ((conn == 'USB' || conn == 'WINDOWS' || conn == 'BLUETOOTH') && target.isNotEmpty) {
      // Silent — no Windows dialog.
      await Printing.directPrintPdf(
        printer: Printer(url: target),
        onLayout: (_) async => pdf,
      );
    } else if (conn == 'TCP' && target.isNotEmpty) {
      await _dispatchViaTcp(Uint8List.fromList(escPos), address: target);
    } else {
      // PDF / unknown → intentional preview (for inkjet / laser testing).
      await Printing.layoutPdf(onLayout: (_) async => pdf);
    }
  }

  /// Returns printer status info. Runs a lightweight PowerShell check.
  static Future<Map<String, dynamic>> getPrinterStatus(
    String printerName,
  ) async {
    final safeName = printerName.replaceAll('"', "'");
    try {
      final result = await Process.run('powershell', [
        '-NonInteractive',
        '-Command',
        'Get-Printer -Name "$safeName" | '
            'Select-Object -Property Name,PrinterStatus,WorkOffline | '
            'ConvertTo-Json -Compress',
      ]);
      if (result.exitCode == 0) {
        final out = result.stdout.toString().trim();
        if (out.isNotEmpty) {
          final data = jsonDecode(out) as Map<String, dynamic>;
          return {
            'online': data['WorkOffline'] == false,
            'status': data['PrinterStatus']?.toString() ?? 'Unknown',
            'name': data['Name'] ?? printerName,
          };
        }
      }
      return {
        'online': false,
        'status': 'Error: ${result.stderr}',
        'name': printerName,
      };
    } catch (e) {
      return {'online': false, 'status': 'Exception: $e', 'name': printerName};
    }
  }

  // ── Static helpers (used by PrinterSettingsDialog) ─────────────────────────

  static void clearPrintQueue() {
    // No persistent queue in this implementation.
  }

  static void restartSpooler() {
    // No-op — managed by Windows.
  }

  static Future<void> previewTestPdf() async {
    final pdf = await _buildTestPdf();
    await Printing.layoutPdf(onLayout: (_) async => pdf);
  }

  static Future<void> exportTestReceiptToFile() async {
    final pdf = await _buildTestPdf();
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/test_receipt.pdf');
    await file.writeAsBytes(pdf);
    debugPrint('✅ Test receipt saved to: ${file.path}');
  }

  // ── Internal generators ────────────────────────────────────────────────────

  Future<void> _printKitchen(Order order) async {
    final categories = await _loadProductCategories(order.items);
    final pdfBytes = await _buildKitchenPdf(order, categories: categories);
    final escPosBytes = EscPosHelper.buildKitchenReceipt(order);
    await _dispatch(
      pdfBytes,
      escPosBytes: escPosBytes,
      role: 'KITCHEN',
    );
  }

  Future<void> _printInvoice(Order order, {required String role}) async {
    final logoBytes = await _loadLogoBytes();
    final info = await _loadRestaurantHeaderInfo();
    final categories = await _loadProductCategories(order.items);
    final pdfBytes = await _buildInvoicePdf(
      order,
      logoBytes: logoBytes,
      nameAr: info['nameAr'],
      nameEn: info['nameEn'],
      phoneNumbers: info['phoneNumbers'],
      categories: categories,
    );
    final escPosBytes = await EscPosHelper.buildInvoiceReceipt(
      order,
      restaurantName: info['nameAr'],
      phoneNumbers: info['phoneNumbers'],
    );
    await _dispatch(
      pdfBytes,
      escPosBytes: escPosBytes,
      role: role,
    );
  }

  Future<void> _dispatch(
    Uint8List pdfBytes, {
    List<int>? escPosBytes,
    required String role,
  }) async {
    try {
      final printers = await _getPrinters();
      final relevant = printers.where((p) {
        final type = (p['type'] as String? ?? '').toUpperCase();
        return p['isActive'] == true && (type == role || type == 'BOTH');
      }).toList();

      if (relevant.isEmpty) {
        debugPrint('⚠️ No active printer for role: $role — skipping print');
        return; // Silent — never show a dialog as fallback
      }

      for (final printer in relevant) {
        // The DB stores connection type in the 'connection' field.
        // Legacy records may use 'connectionType' — check both.
        final connection =
            (printer['connection'] as String? ??
                    printer['connectionType'] as String? ??
                    '')
                .toUpperCase();

        // 'address' holds the Windows printer name (USB/WINDOWS/BLUETOOTH) or IP:port (TCP).
        // 'name' is the human label and doubles as printer name for legacy rows.
        final address = (printer['address'] as String? ?? '').trim();
        final name = (printer['name'] as String? ?? '').trim();
        final target = address.isNotEmpty ? address : name;

        debugPrint(
          '🖨️ Dispatching [$role] → connection=$connection target=$target',
        );

        if ((connection == 'USB' || connection == 'WINDOWS' || connection == 'BLUETOOTH') &&
            target.isNotEmpty) {
          // ── USB / Bluetooth / Windows thermal printer ────────────────────
          // directPrintPdf renders the PDF via Win32 GDI and sends to the
          // Windows print spooler WITHOUT showing any dialog.
          await Printing.directPrintPdf(
            printer: Printer(url: target),
            onLayout: (_) async => pdfBytes,
          );
        } else if (connection == 'TCP' && target.isNotEmpty) {
          // ── Network (TCP) thermal printer ────────────────────────────────
          if (escPosBytes != null && escPosBytes.isNotEmpty) {
            // Send native ESC/POS commands — better than raw PDF for thermal printers
            await _dispatchViaTcp(Uint8List.fromList(escPosBytes), address: target);
          } else {
            // Fallback: send raw PDF bytes
            await _dispatchViaTcp(pdfBytes, address: target);
          }
        } else if (connection == 'PDF') {
          // ── Inkjet / laser printer — intentional print-preview dialog ────
          await Printing.layoutPdf(onLayout: (_) async => pdfBytes);
        } else {
          debugPrint(
            '⚠️ Unknown printer config: connection=$connection target=$target',
          );
        }
      }
    } catch (e) {
      // Log and continue — never fall back to a dialog on error.
      debugPrint('⚠️ Print dispatch error: $e');
    }
  }

  /// Sends [bytes] to a thermal printer over a raw TCP socket.
  /// Chunks data into 2 KB slices with a 50 ms pause between each so the
  /// printer's receive buffer (typically 4–8 KB) never overflows on large
  /// receipts (shift reports, etc.).
  Future<void> _dispatchViaTcp(
    Uint8List bytes, {
    required String address,
  }) async {
    const chunkSize = 2048; // 2 KB — safe for XP-80C and most 80 mm printers
    const chunkDelay = Duration(milliseconds: 50);

    final parts = address.split(':');
    final host = parts[0].trim();
    final port = parts.length > 1
        ? (int.tryParse(parts[1].trim()) ?? 9100)
        : 9100;

    debugPrint(
      '🖨️ TCP print → $host:$port  total=${bytes.length} bytes  chunkSize=$chunkSize',
    );

    Socket? socket;
    try {
      socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 5),
      );

      for (int offset = 0; offset < bytes.length; offset += chunkSize) {
        final end = (offset + chunkSize).clamp(0, bytes.length);
        socket.add(bytes.sublist(offset, end));
        await socket.flush();
        if (end < bytes.length) {
          await Future.delayed(chunkDelay);
        }
      }

      debugPrint('✅ TCP print complete → $host:$port');
    } on SocketException catch (e) {
      debugPrint('⚠️ TCP print failed ($host:$port): $e');
    } finally {
      socket?.destroy();
    }
  }

  // ── PDF builders ───────────────────────────────────────────────────────────

  static pw.Font? _arabicRegular;
  static pw.Font? _arabicBold;

  /// Loads Cairo (Arabic-compatible) fonts once and caches them for the session.
  static Future<pw.ThemeData> _arabicTheme() async {
    _arabicRegular ??= await PdfGoogleFonts.cairoRegular();
    _arabicBold ??= await PdfGoogleFonts.cairoBold();
    return pw.ThemeData.withFont(base: _arabicRegular!, bold: _arabicBold!);
  }

  /// Returns productId → categoryNameAr for the given items (best-effort; empty on error).
  static Future<Map<String, String>> _loadProductCategories(
    List<OrderItem> items,
  ) async {
    if (items.isEmpty) return {};
    try {
      final db = await OfflineDatabaseService.database;
      final ids = items.map((i) => i.productId).toSet().toList();
      final placeholders = List.filled(ids.length, '?').join(',');
      final rows = await db.rawQuery(
        'SELECT p.id AS pid, c.name_ar AS cname '
        'FROM product p '
        'JOIN category c ON c.id = p.category_id '
        'WHERE p.id IN ($placeholders)',
        ids,
      );
      return {
        for (final r in rows) r['pid'] as String: (r['cname'] as String? ?? ''),
      };
    } catch (e) {
      debugPrint('⚠️ _loadProductCategories: $e');
      return {};
    }
  }

  static Future<Uint8List> _buildTestPdf() async {
    final doc = pw.Document(theme: await _arabicTheme());
    doc.addPage(
      pw.Page(
        pageFormat: const PdfPageFormat(
          72.1 * PdfPageFormat.mm,
          double.infinity,
        ),
        margin: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        textDirection: pw.TextDirection.rtl,
        build: (_) => pw.Column(
          children: [
            pw.Text(
              'QuickServe POS',
              style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 8),
            pw.Text('اختبار الطباعة', style: const pw.TextStyle(fontSize: 14)),
            pw.SizedBox(height: 8),
            pw.Text(DateTime.now().toString()),
          ],
        ),
      ),
    );
    return doc.save();
  }

  static Future<Uint8List> _buildKitchenPdf(
    Order order, {
    Map<String, String> categories = const {},
  }) async {
    final doc = pw.Document(theme: await _arabicTheme());

    final displayOrderNum = order.simpleOrderNumber.isNotEmpty
        ? order.simpleOrderNumber
        : order.orderNumber;

    doc.addPage(
      pw.Page(
        pageFormat: const PdfPageFormat(
          72.1 * PdfPageFormat.mm,
          double.infinity,
        ),
        margin: const pw.EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        textDirection: pw.TextDirection.rtl,
        build: (_) {
          final showCustomer =
              order.type.toUpperCase() == 'DELIVERY' ||
              order.type.toUpperCase() == 'PICKUP_UNPAID';
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              // ── Title ──────────────────────────────────────────────────
              pw.Center(
                child: pw.Text(
                  'إيصال مطبخ',
                  style: pw.TextStyle(
                    fontSize: 14,
                    fontWeight: pw.FontWeight.bold,
                  ),
                  textDirection: pw.TextDirection.rtl,
                ),
              ),
              pw.SizedBox(height: 3),
              _rxSep(),
              pw.SizedBox(height: 3),

              // ── Order type (prominent) ─────────────────────────────────
              pw.Center(
                child: pw.Text(
                  _orderTypeAr(order.type),
                  style: pw.TextStyle(
                    fontSize: 13,
                    fontWeight: pw.FontWeight.bold,
                  ),
                  textDirection: pw.TextDirection.rtl,
                ),
              ),

              // ── Table number (dine-in only) ────────────────────────────
              if (order.type.toUpperCase() == 'DINE_IN' &&
                  order.tableNumber != null &&
                  order.tableNumber!.isNotEmpty) ...[
                pw.SizedBox(height: 2),
                pw.Center(
                  child: pw.Text(
                    'رقم التربيزة: ${order.tableNumber}',
                    style: pw.TextStyle(
                      fontSize: 12,
                      fontWeight: pw.FontWeight.bold,
                    ),
                    textDirection: pw.TextDirection.rtl,
                  ),
                ),
              ],

              pw.SizedBox(height: 3),
              _rxSep(),
              pw.SizedBox(height: 3),

              // ── Order number (large, centered, no label) ───────────────
              pw.Center(
                child: pw.Text(
                  displayOrderNum,
                  style: pw.TextStyle(
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),

              // ── Date (centered, no label) ──────────────────────────────
              pw.Center(
                child: pw.Text(
                  _formatDateTime(order.createdAt),
                  style: pw.TextStyle(
                    fontSize: 10,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),

              // ── Customer info (delivery + unpaid pickup only) ───────────
              if (showCustomer) ...[
                pw.SizedBox(height: 3),
                _rxSep(),
                pw.SizedBox(height: 3),
                if (order.customerName != null &&
                    order.customerName!.isNotEmpty &&
                    order.customerName != 'عميل نقد' &&
                    order.customerName!.toLowerCase() != 'cash customer')
                  _kRow(order.customerName!, 'الاسم'),
                if (order.customerPhone.isNotEmpty &&
                    order.customerPhone != '0000000000')
                  _kRow(order.customerPhone, 'الهاتف'),
                if (order.type.toUpperCase() == 'DELIVERY' &&
                    order.deliveryAddress != null &&
                    order.deliveryAddress!.isNotEmpty)
                  _kRow(order.deliveryAddress!, 'العنوان'),
              ],

              // ── Products table (2 columns: item + qty) ─────────────────
              pw.Table(
                border: pw.TableBorder(
                  top: const pw.BorderSide(width: 1.5),
                  bottom: const pw.BorderSide(width: 1.5),
                  left: pw.BorderSide.none,
                  right: pw.BorderSide.none,
                  horizontalInside: const pw.BorderSide(
                    width: 0.5,
                    color: PdfColors.grey400,
                  ),
                  verticalInside: const pw.BorderSide(width: 0.5),
                ),
                columnWidths: const {
                  0: pw.FixedColumnWidth(28),
                  1: pw.FlexColumnWidth(),
                },
                children: [
                  pw.TableRow(
                    decoration: const pw.BoxDecoration(
                      border: pw.Border(bottom: pw.BorderSide(width: 1.5)),
                    ),
                    children: [
                      pw.Padding(
                        padding: const pw.EdgeInsets.symmetric(
                          vertical: 3,
                          horizontal: 2,
                        ),
                        child: pw.Text(
                          'كم',
                          textAlign: pw.TextAlign.center,
                          textDirection: pw.TextDirection.rtl,
                          style: pw.TextStyle(
                            fontSize: 10,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.symmetric(
                          vertical: 3,
                          horizontal: 2,
                        ),
                        child: pw.Text(
                          'الصنف',
                          textAlign: pw.TextAlign.right,
                          textDirection: pw.TextDirection.rtl,
                          style: pw.TextStyle(
                            fontSize: 10,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  ...order.items.map((item) {
                    final displaySize = _getDisplaySize(item.sizeName);
                    return pw.TableRow(
                      children: [
                        pw.Padding(
                          padding: const pw.EdgeInsets.symmetric(
                            vertical: 3,
                            horizontal: 2,
                          ),
                          child: pw.Text(
                            '${item.quantity}',
                            textAlign: pw.TextAlign.center,
                            style: pw.TextStyle(
                              fontSize: 11,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        ),
                        pw.Padding(
                          padding: const pw.EdgeInsets.symmetric(
                            vertical: 3,
                            horizontal: 2,
                          ),
                          child: pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.end,
                            children: [
                              pw.Text(
                                item.productName,
                                textAlign: pw.TextAlign.right,
                                textDirection: pw.TextDirection.rtl,
                                style: pw.TextStyle(
                                  fontSize: 11,
                                  fontWeight: pw.FontWeight.bold,
                                ),
                              ),
                              if ((categories[item.productId] ?? '').isNotEmpty)
                                pw.Text(
                                  categories[item.productId]!,
                                  textAlign: pw.TextAlign.right,
                                  textDirection: pw.TextDirection.rtl,
                                  style: pw.TextStyle(
                                    fontSize: 9,
                                    color: PdfColors.grey600,
                                  ),
                                ),
                              if (displaySize != null)
                                pw.Text(
                                  displaySize,
                                  textAlign: pw.TextAlign.right,
                                  textDirection: pw.TextDirection.rtl,
                                  style: pw.TextStyle(
                                    fontSize: 10,
                                    fontWeight: pw.FontWeight.bold,
                                  ),
                                ),
                              ...item.extras.map(
                                (ex) => pw.Text(
                                  '+ ${ex.extraName} ×${ex.quantity}',
                                  textAlign: pw.TextAlign.right,
                                  textDirection: pw.TextDirection.rtl,
                                  style: pw.TextStyle(
                                    fontSize: 10,
                                    fontWeight: pw.FontWeight.bold,
                                  ),
                                ),
                              ),
                              if (item.notes != null && item.notes!.isNotEmpty)
                                pw.Text(
                                  '⚠ ${item.notes}',
                                  textAlign: pw.TextAlign.right,
                                  textDirection: pw.TextDirection.rtl,
                                  style: pw.TextStyle(
                                    fontSize: 10,
                                    fontWeight: pw.FontWeight.bold,
                                    color: PdfColors.red,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    );
                  }),
                ],
              ),
              pw.SizedBox(height: 3),

              // ── Order-level notes ──────────────────────────────────────
              if (order.notes != null && order.notes!.isNotEmpty) ...[
                pw.Text(
                  'ملاحظة الطلب: ${order.notes}',
                  textAlign: pw.TextAlign.right,
                  textDirection: pw.TextDirection.rtl,
                  style: pw.TextStyle(
                    fontSize: 10,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.red,
                  ),
                ),
                pw.SizedBox(height: 3),
              ],

              // ── Footer ─────────────────────────────────────────────────
              pw.Center(
                child: pw.Text(
                  'يرجى التحضير فوراً',
                  style: pw.TextStyle(
                    fontSize: 11,
                    fontWeight: pw.FontWeight.bold,
                  ),
                  textDirection: pw.TextDirection.rtl,
                ),
              ),
              pw.SizedBox(height: 4),
            ],
          );
        },
      ),
    );

    return doc.save();
  }

  /// Kitchen info row helper — bold, label right / value left.
  static pw.Widget _kRow(String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            value,
            textDirection: pw.TextDirection.rtl,
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(
            '$label:',
            textDirection: pw.TextDirection.rtl,
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
        ],
      ),
    );
  }

  /// Builds the customer receipt PDF following the exact layout spec:
  /// Logo → Arabic name → phones → separator → order# → date →
  /// separator → customer section → separator → cashier → products table →
  /// totals → separator → footer.
  static Future<Uint8List> _buildInvoicePdf(
    Order order, {
    Uint8List? logoBytes,
    String? nameAr,
    String? nameEn, // kept in signature for compat — Arabic-only per spec
    List<String>? phoneNumbers,
    Map<String, String> categories = const {},
  }) async {
    final doc = pw.Document(theme: await _arabicTheme());

    pw.MemoryImage? logoImage;
    if (logoBytes != null) {
      try {
        logoImage = pw.MemoryImage(logoBytes);
      } catch (_) {}
    }

    final isDelivery = order.type.toUpperCase() == 'DELIVERY';
    final isDineIn = order.type.toUpperCase() == 'DINE_IN';

    // Display number — prefer simpleOrderNumber, fall back to full orderNumber
    final displayOrderNum = order.simpleOrderNumber.isNotEmpty
        ? order.simpleOrderNumber
        : order.orderNumber;

    doc.addPage(
      pw.Page(
        pageFormat: const PdfPageFormat(
          72.1 * PdfPageFormat.mm,
          double.infinity,
        ),
        margin: const pw.EdgeInsets.only(left: 2, right: 2, bottom: 4),
        textDirection: pw.TextDirection.rtl,
        build: (_) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              // ── 1. Logo (only if uploaded) ─────────────────────────────
              if (logoImage != null) ...[
                pw.Center(
                  child: pw.Image(
                    logoImage,
                    height: 55,
                    fit: pw.BoxFit.contain,
                  ),
                ),
                pw.SizedBox(height: 3),
              ],

              // ── 2. Restaurant Arabic name (bold, centered) ────────────
              if (nameAr != null && nameAr.isNotEmpty) ...[
                pw.Center(
                  child: pw.Text(
                    nameAr,
                    style: pw.TextStyle(
                      fontSize: 16,
                      fontWeight: pw.FontWeight.bold,
                    ),
                    textDirection: pw.TextDirection.rtl,
                  ),
                ),
                pw.SizedBox(height: 2),
              ],

              // ── 3. Phone numbers (separated by " | ") ─────────────────
              if (phoneNumbers != null && phoneNumbers.isNotEmpty) ...[
                pw.Center(
                  child: pw.Text(
                    phoneNumbers
                        .map((n) {
                          final s = n.toString();
                          if (s.length > 11) return s.substring(0, 11);
                          return s.padRight(11);
                        })
                        .join(' | '),
                    style: pw.TextStyle(
                      fontSize: 11,
                      fontWeight: pw.FontWeight.bold,
                    ),
                    textDirection: pw.TextDirection.rtl,
                  ),
                ),
                pw.SizedBox(height: 3),
              ] else
                pw.SizedBox(height: 3),

              // ── 4. Separator ───────────────────────────────────────────
              _rxSep(),
              pw.SizedBox(height: 3),

              // ── 4b. Receipt type title (bold centered) ─────────────────
              pw.Center(
                child: pw.Text(
                  _invoiceTitle(order.type),
                  style: pw.TextStyle(
                    fontSize: 13,
                    fontWeight: pw.FontWeight.bold,
                  ),
                  textDirection: pw.TextDirection.rtl,
                ),
              ),
              pw.SizedBox(height: 3),
              _rxSep(),
              pw.SizedBox(height: 3),

              // ── 5. Order number (right, bold) + date (left) on same line ──
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    _formatDateTime(order.createdAt),
                    style: pw.TextStyle(
                      fontSize: 10,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.Text(
                    '#$displayOrderNum',
                    style: pw.TextStyle(
                      fontSize: 12,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 4),

              // ── 7. Separator ───────────────────────────────────────────
              _rxSep(),
              pw.SizedBox(height: 4),

              // ── 9. Customer name (skip placeholder 'عميل نقد') ─────────
              if (order.customerName != null &&
                  order.customerName!.isNotEmpty &&
                  order.customerName != 'عميل نقد' &&
                  order.customerName!.toLowerCase() != 'cash customer')
                _rxRow(order.customerName!, 'الاسم'),

              // ── 10. Customer phone (skip placeholder 0000000000) ───────
              if (order.customerPhone.isNotEmpty &&
                  order.customerPhone != '0000000000')
                _rxRow(order.customerPhone, 'الهاتف'),

              // ── 11. Delivery-only fields ───────────────────────────────
              if (isDelivery) ...[
                if (order.deliveryAddress != null &&
                    order.deliveryAddress!.isNotEmpty)
                  _rxRow(order.deliveryAddress!, 'العنوان'),
                if (order.areaName != null && order.areaName!.isNotEmpty)
                  _rxRow(order.areaName!, 'المنطقة'),
              ],

              // ── 12. Dine-in only: table number ─────────────────────────
              if (isDineIn &&
                  order.tableNumber != null &&
                  order.tableNumber!.isNotEmpty)
                _rxRow(order.tableNumber!, 'رقم التربيزة'),

              pw.SizedBox(height: 4),

              // ── 13. Separator ──────────────────────────────────────────
              _rxSep(),
              pw.SizedBox(height: 4),

              // ── 15. Products table (4 columns) ─────────────────────────
              _rxProductsTable(order.items, categories: categories),
              pw.SizedBox(height: 4),

              // ── 16. Products subtotal ──────────────────────────────────
              _rxTotal('مجموع المنتجات', _formatPrice(order.subtotal)),

              // ── 17. Delivery fee (delivery only, > 0) ─────────────────
              if (isDelivery && order.deliveryFee > 0)
                _rxTotal('سعر التوصيل', _formatPrice(order.deliveryFee)),

              // ── 18. Grand total ────────────────────────────────────────
              pw.SizedBox(height: 2),
              _rxTotal('الإجمالي النهائي', _formatPrice(order.total)),
              pw.SizedBox(height: 4),

              // ── 19. Separator ──────────────────────────────────────────
              _rxSep(),
              pw.SizedBox(height: 6),

              // ── 20. Footer ─────────────────────────────────────────────
              pw.Center(
                child: pw.Text(
                  'شكراً لزيارتكم',
                  style: pw.TextStyle(
                    fontWeight: pw.FontWeight.bold,
                    fontSize: 11,
                  ),
                  textDirection: pw.TextDirection.rtl,
                ),
              ),
              pw.SizedBox(height: 4),
            ],
          );
        },
      ),
    );

    return doc.save();
  }

  // ── Receipt layout helpers ─────────────────────────────────────────────────

  /// Solid separator line spanning the full paper width.
  static pw.Widget _rxSep() => pw.Container(
    height: 1.5,
    decoration: const pw.BoxDecoration(color: PdfColors.black),
  );

  /// Info row: Arabic label on the right, value on the left — bold 10pt.
  static pw.Widget _rxRow(String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            value,
            textDirection: pw.TextDirection.rtl,
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(
            '$label:',
            textDirection: pw.TextDirection.rtl,
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
        ],
      ),
    );
  }

  /// Total row: always bold. Default 11pt; pass fontSize: 13 for grand total.
  static pw.Widget _rxTotal(
    String label,
    String amount, {
    double fontSize = 11,
  }) {
    final style = pw.TextStyle(
      fontWeight: pw.FontWeight.bold,
      fontSize: fontSize,
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(amount, style: style),
          pw.Text(label, style: style, textDirection: pw.TextDirection.rtl),
        ],
      ),
    );
  }

  /// 4-column products table: جملة | سعر | كم | المنتج (left→right on paper, RTL reading order).
  static pw.Widget _rxProductsTable(
    List<OrderItem> items, {
    Map<String, String> categories = const {},
  }) {
    pw.TextStyle hdr() =>
        pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold);
    pw.TextStyle cell() =>
        pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold);
    pw.TextStyle sub() => pw.TextStyle(
      fontSize: 9,
      fontWeight: pw.FontWeight.bold,
      color: PdfColors.grey700,
    );
    pw.TextStyle noteStyle() => pw.TextStyle(
      fontSize: 9,
      fontWeight: pw.FontWeight.bold,
      color: PdfColors.red,
    );

    return pw.Table(
      border: pw.TableBorder(
        top: const pw.BorderSide(width: 1.5),
        bottom: const pw.BorderSide(width: 1.5),
        left: pw.BorderSide.none,
        right: pw.BorderSide.none,
        horizontalInside: const pw.BorderSide(
          width: 0.5,
          color: PdfColors.grey400,
        ),
        verticalInside: const pw.BorderSide(width: 0.5),
      ),
      columnWidths: const {
        0: pw.FixedColumnWidth(36), // جملة
        1: pw.FixedColumnWidth(36), // سعر
        2: pw.FixedColumnWidth(20), // كم
        3: pw.FlexColumnWidth(), // المنتج
      },
      children: [
        // Header row
        pw.TableRow(
          decoration: const pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(width: 1.5)),
          ),
          children: [
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(
                vertical: 3,
                horizontal: 2,
              ),
              child: pw.Text(
                'جملة',
                textAlign: pw.TextAlign.center,
                textDirection: pw.TextDirection.rtl,
                style: hdr(),
              ),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(
                vertical: 3,
                horizontal: 2,
              ),
              child: pw.Text(
                'سعر',
                textAlign: pw.TextAlign.center,
                textDirection: pw.TextDirection.rtl,
                style: hdr(),
              ),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(
                vertical: 3,
                horizontal: 2,
              ),
              child: pw.Text(
                'كم',
                textAlign: pw.TextAlign.center,
                textDirection: pw.TextDirection.rtl,
                style: hdr(),
              ),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(
                vertical: 3,
                horizontal: 2,
              ),
              child: pw.Text(
                'المنتج',
                textAlign: pw.TextAlign.right,
                textDirection: pw.TextDirection.rtl,
                style: hdr(),
              ),
            ),
          ],
        ),
        // Data rows
        ...items.map((item) {
          final displaySize = _getDisplaySize(item.sizeName);
          return pw.TableRow(
            children: [
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  vertical: 3,
                  horizontal: 2,
                ),
                child: pw.Text(
                  _formatPrice(item.totalPrice),
                  textAlign: pw.TextAlign.left,
                  style: cell(),
                ),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  vertical: 3,
                  horizontal: 2,
                ),
                child: pw.Text(
                  _formatPrice(item.unitPrice),
                  textAlign: pw.TextAlign.center,
                  style: cell(),
                ),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  vertical: 3,
                  horizontal: 2,
                ),
                child: pw.Text(
                  '${item.quantity}',
                  textAlign: pw.TextAlign.center,
                  style: cell(),
                ),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  vertical: 3,
                  horizontal: 2,
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      item.productName,
                      textAlign: pw.TextAlign.right,
                      textDirection: pw.TextDirection.rtl,
                      style: cell(),
                    ),
                    if ((categories[item.productId] ?? '').isNotEmpty)
                      pw.Text(
                        categories[item.productId]!,
                        textAlign: pw.TextAlign.right,
                        textDirection: pw.TextDirection.rtl,
                        style: pw.TextStyle(
                          fontSize: 9,
                          color: PdfColors.grey600,
                        ),
                      ),
                    if (displaySize != null)
                      pw.Text(
                        displaySize,
                        textAlign: pw.TextAlign.right,
                        textDirection: pw.TextDirection.rtl,
                        style: sub(),
                      ),
                    ...item.extras.map(
                      (ex) => pw.Text(
                        '+ ${ex.extraName}  ${_formatPrice(ex.totalPrice)}',
                        textAlign: pw.TextAlign.right,
                        textDirection: pw.TextDirection.rtl,
                        style: sub(),
                      ),
                    ),
                    if (item.notes != null && item.notes!.isNotEmpty)
                      pw.Text(
                        '* ${item.notes}',
                        textAlign: pw.TextAlign.right,
                        textDirection: pw.TextDirection.rtl,
                        style: noteStyle(),
                      ),
                  ],
                ),
              ),
            ],
          );
        }),
      ],
    );
  }

  /// Returns the Arabic title for the receipt based on order type.
  static String _invoiceTitle(String type) {
    switch (type.toUpperCase()) {
      case 'DELIVERY':
        return 'إيصال توصيل';
      case 'DINE_IN':
        return 'فاتورة صالة';
      case 'PICKUP_UNPAID':
        return 'فاتورة استلام';
      default:
        return 'فاتورة استلام'; // PICKUP / PICKUP_PAID
    }
  }

  static String _orderTypeAr(String type) {
    switch (type.toUpperCase()) {
      case 'DELIVERY':
        return 'توصيل';
      case 'DINE_IN':
        return 'صالة';
      case 'PICKUP':
      case 'PICKUP_PAID':
        return 'استلام مدفوع';
      case 'PICKUP_UNPAID':
        return 'استلام';
      default:
        return type;
    }
  }

  static String _formatDateTime(DateTime dt) {
    // Use TimeHelper (reads from SharedPreferences) — respects 12/24h and date format settings.
    return TimeHelper.formatDateTime(dt);
  }

  static String? _getDisplaySize(String? sizeName) {
    if (sizeName == null) return null;
    if (sizeName.trim().isEmpty) return null;
    const hiddenSizes = [
      'سعر واحد',
      'سعر  واحد',
      'سعرواحد',
      'single price',
      'single',
      'default',
      'one size',
      'one price',
    ];
    if (hiddenSizes.any(
      (s) => sizeName.trim().toLowerCase() == s.toLowerCase(),
    )) {
      return null;
    }
    return sizeName.trim();
  }

  static String _formatPrice(double price) {
    if (price == price.truncateToDouble()) return price.toInt().toString();
    return price.toStringAsFixed(2);
  }

  /// Load logo bytes from SharedPreferences (persisted by SettingsProvider).
  static Future<Uint8List?> _loadLogoBytes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final logoUrl = prefs.getString('logo_url');
      if (logoUrl == null || !logoUrl.contains(',')) return null;
      return base64Decode(logoUrl.split(',').last);
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>> _loadRestaurantHeaderInfo() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final nameAr = prefs.getString('restaurant_name_ar');
      final nameEn = prefs.getString('restaurant_name_en');
      final phonesJson = prefs.getString('restaurant_phone_numbers');
      List<String>? phones;
      if (phonesJson != null && phonesJson.isNotEmpty) {
        try {
          final decoded = jsonDecode(phonesJson);
          if (decoded is List) phones = decoded.cast<String>();
        } catch (_) {}
      }
      return {'nameAr': nameAr, 'nameEn': nameEn, 'phoneNumbers': phones};
    } catch (_) {
      return {};
    }
  }
}

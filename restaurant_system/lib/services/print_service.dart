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
import 'package:restaurant_system/services/esc_pos_helper.dart';
import 'package:restaurant_system/services/receipt_fonts.dart';
import 'package:restaurant_system/services/raster_receipt.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quickserve_shared/utils/log.dart';

// ---------------------------------------------------------------------------
// PrintService
// Wraps PDF generation (pdf package) + Windows printing (printing package).
// Logo is read from SharedPreferences (stored by SettingsProvider) so the
// print service doesn't need a BuildContext to access the provider tree.
// ---------------------------------------------------------------------------

enum PrinterLiveStatus { offline, present, ready }

class PrintService {
  // Simple in-memory printer config cache — invalidated when admin changes settings.
  List<Map<String, dynamic>>? _printerCache;

  // Kept as a construction argument for the existing provider wiring; printer
  // configuration and printing are intentionally device-local.
  PrintService(Object? _);

  // ── Cache control ──────────────────────────────────────────────────────────

  static const _kPrintersKey = 'cached_printers_json';

  void invalidatePrinterCache() => _printerCache = null;

  Future<List<Map<String, dynamic>>> _getPrinters() async {
    if (_printerCache != null) return _printerCache!;

    Future<List<Map<String, dynamic>>> fromCache() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final cached = prefs.getString(_kPrintersKey);
        if (cached != null && cached.isNotEmpty) {
          final list = jsonDecode(cached) as List;
          return list.cast<Map<String, dynamic>>();
        }
      } catch (e) {
        Log.w('Print', 'invalidatePrinterCache failed', e);
      }
      return [];
    }

    try {
      // Printer configuration is device-local. Do not contact the backend
      // during startup or printing.
      final fetched = await fromCache();
      // getPrinters() swallows connection errors internally and returns []
      // rather than throwing — printing must work fully offline, so an
      // empty result is never allowed to wipe an already-populated cache;
      // fall back to the cache instead of trusting the empty response.
      if (fetched.isEmpty) {
        final cached = await fromCache();
        if (cached.isNotEmpty) {
          _printerCache = cached;
          return _printerCache!;
        }
      }
      _printerCache = fetched;
      final prefs = await SharedPreferences.getInstance();
      prefs.setString(_kPrintersKey, jsonEncode(fetched));
      return _printerCache!;
    } catch (_) {
      final cached = await fromCache();
      _printerCache = cached;
      return _printerCache!;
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

      if ((connection == 'USB' ||
              connection == 'WINDOWS' ||
              connection == 'BLUETOOTH') &&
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

  /// Prints a report to the active INVOICE printer as ONE continuous strip.
  ///
  /// Instead of handing the PDF to the Windows driver (which pages/clips it and
  /// silently dropped long shift reports), the PDF is rasterised to a single
  /// tall 1-bit image and streamed as raw ESC/POS raster — the printer feeds
  /// paper until the whole report is printed, then cuts. Used only for the
  /// shift-close report; ordinary receipts still use the PDF path.
  ///
  /// A PDF-connection printer (inkjet/laser) can't take raster, so it falls
  /// back to the normal PDF print for that printer only.
  Future<void> printReportContinuous(
    Uint8List pdfBytes, {
    int dots = RasterReceipt.defaultDots,
  }) async {
    try {
      final printers = await _getPrinters();
      await _printLog(
        'printReportContinuous: ${printers.length} printer(s) in cache: '
        '${printers.map((p) => "${p['name']}/${p['connection']}/active=${p['isActive']}/type=${p['type']}").join(', ')}',
      );
      final relevant = printers.where((p) {
        final type = (p['type'] as String? ?? '').toUpperCase();
        return p['isActive'] == true && (type == 'INVOICE' || type == 'BOTH');
      }).toList();

      if (relevant.isEmpty) {
        Log.w(
          'Print',
          '⚠️ printReportContinuous: no active INVOICE printer — skipping',
        );
        await _printLog(
          'printReportContinuous: no active INVOICE/BOTH printer found — nothing to print',
        );
        _notify(
          'لا توجد طابعة فواتير مفعّلة — راجع إعدادات الطابعة',
          error: true,
        );
        return;
      }

      // Rasterise once, reuse for every thermal printer.
      Uint8List? rasterBytes;

      for (final printer in relevant) {
        final connection =
            (printer['connection'] as String? ??
                    printer['connectionType'] as String? ??
                    '')
                .toUpperCase();
        final address = (printer['address'] as String? ?? '').trim();
        final name = (printer['name'] as String? ?? '').trim();
        final target = address.isNotEmpty ? address : name;
        if (target.isEmpty) {
          await _printLog(
            'printReportContinuous: skipping printer "$name" — no address/name to target',
          );
          continue;
        }

        if (connection == 'PDF') {
          // Inkjet/laser can't render raster — send the PDF instead.
          await Printing.directPrintPdf(
            printer: Printer(url: target),
            onLayout: (_) async => pdfBytes,
          );
          continue;
        }

        rasterBytes ??= await RasterReceipt.encodePdf(pdfBytes, dots: dots);
        await _printLog(
          'printReportContinuous: rasterised ${rasterBytes.length} bytes '
          'for connection=$connection target="$target" dots=$dots',
        );
        // init(2) + feed(3) + cut(3) = 8 bytes with no actual image data —
        // means Printing.raster() produced zero pages (malformed PDF or
        // rasterisation unsupported), so the printer would only feed/cut
        // blank paper.
        if (rasterBytes.length <= 8) {
          await _printLog(
            'printReportContinuous: raster is empty (no image data) — aborting',
          );
          _notify(
            'فشل تجهيز صورة التقرير — لم يتم إرسال شيء للطابعة',
            error: true,
          );
          continue;
        }

        if (connection == 'TCP') {
          await _dispatchViaTcp(rasterBytes, address: target);
        } else {
          // USB / WINDOWS / BLUETOOTH — raw bytes via the Win32 spooler.
          await _sendRawFileToWindowsPrinter(rasterBytes, printerName: target);
        }
        Log.d(
          'Print',
          '🖨️ Continuous report sent → $connection $target '
              '(${rasterBytes.length} bytes)',
        );
      }
    } catch (e, st) {
      Log.e('Print', '❌ printReportContinuous error: $e\n$st');
      await _printLog('printReportContinuous EXCEPTION: $e');
      _notify('خطأ أثناء طباعة التقرير: $e', error: true);
    }
  }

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
        Log.w(
          'Print',
          '⚠️ openCashDrawer: no active invoice printer configured',
        );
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
          Log.d('Print', '✅ Cash drawer kick sent via TCP → $target');
        } else if ((connection == 'USB' || connection == 'WINDOWS') &&
            target.isNotEmpty) {
          await _sendRawToWindowsPrinter(drawerKick, printerName: target);
        }
      }
    } catch (e) {
      Log.e('Print', '⚠️ openCashDrawer error: $e');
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
        Log.d(
          'Print',
          '✅ Cash drawer kick sent via Windows spooler → $printerName',
        );
      } else {
        Log.e(
          'Print',
          '⚠️ Cash drawer Windows spooler error: ${result.stderr}',
        );
      }
    } catch (e) {
      Log.e('Print', '⚠️ Cash drawer Windows process error: $e');
    }
  }

  /// Writes a LARGE raw byte payload (e.g. a rasterised report, tens/hundreds
  /// of KB) to a Windows USB thermal printer via the Win32 spooler.
  ///
  /// Unlike [_sendRawToWindowsPrinter], the bytes are written to a temp file
  /// and read back by PowerShell — embedding a big array directly in the
  /// command line would blow past the command-length limit.
  ///
  /// IMPORTANT: OpenPrinter is called with an explicit PRINTER_DEFAULTS
  /// requesting PRINTER_ACCESS_USE. Passing a null pDefault (as the previous
  /// version did) can hand back a handle that's only good for reading/
  /// enumeration — StartDocPrinter/WritePrinter then silently return FALSE
  /// (no exception, exit code still 0), which is indistinguishable from
  /// "nothing to print". Every step's return value is now checked and
  /// reported so a failure is never silent again.
  Future<void> _sendRawFileToWindowsPrinter(
    Uint8List bytes, {
    required String printerName,
  }) async {
    await _printLog(
      'printReportContinuous: sending ${bytes.length} bytes '
      'to printer "$printerName"',
    );
    File? tmp;
    try {
      final dir = await getTemporaryDirectory();
      tmp = File(
        '${dir.path}/qs_raw_${DateTime.now().microsecondsSinceEpoch}.bin',
      );
      await tmp.writeAsBytes(bytes, flush: true);
      await _printLog(
        '  temp file: ${tmp.path} (${await tmp.length()} bytes on disk)',
      );
      final safePath = tmp.path;

      // Printer name and file path are declared as PowerShell variables via
      // single-quoted literal assignments (with any embedded single quotes
      // doubled, PowerShell's own escape convention) instead of being
      // interpolated inline inside the script's double-quoted strings. This
      // makes the script immune to ANY character the printer name or path
      // might contain — including a stray double-quote, which previously
      // broke the script's own quoting (`\"` is not a valid PowerShell
      // escape and produced a parse error: "Unexpected token 'XP-80C\"'").
      String psSingleQuoted(String s) => "'${s.replaceAll("'", "''")}'";
      final printerNameVar = psSingleQuoted(printerName);
      final safePathVar = psSingleQuoted(safePath);

      final script =
          '''
\$printerName = $printerNameVar
\$filePath = $safePathVar

# Guard against redefining the type if a stale instance of it is somehow
# already loaded in this PowerShell session (each Process.run spawns a fresh
# powershell.exe, so this is normally a no-op, but it costs nothing and
# avoids a "type already exists" error if that ever isn't true).
if (-not ([System.Management.Automation.PSTypeName]'RawPrintFile').Type) {
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public class RawPrintFile {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Ansi)]
  public struct PrinterDefaults { public IntPtr pDatatype; public IntPtr pDevMode; public int DesiredAccess; }
  [DllImport("winspool.Drv", CharSet=CharSet.Ansi, SetLastError=true)]
  public static extern bool OpenPrinter(string n, out IntPtr h, ref PrinterDefaults d);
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
  // The real Win32 DOC_INFO_1 struct is exactly these three string pointers
  // — it has NO cbSize field. Adding one (as an earlier version of this code
  // did) shifts every field's memory offset, so StartDocPrinterA reads
  // garbage as a string pointer and crashes with AccessViolationException
  // the moment it tries to dereference it.
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Ansi)]
  public struct DocInfo { public string pDocName; public string pOutputFile; public string pDatatype; }
}
"@ -ErrorAction Stop
}

\$result = [ordered]@{}
try {
  \$result["requestedPrinterName"] = \$printerName
  \$result["installedPrinters"] = @(Get-Printer -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)

  \$bytes = [System.IO.File]::ReadAllBytes(\$filePath)
  \$result["bytesRead"] = \$bytes.Length
  if (\$bytes.Length -eq 0) { throw "temp file is empty - nothing to print" }

  \$PRINTER_ACCESS_USE = 0x00000008
  \$defaults = New-Object RawPrintFile+PrinterDefaults
  \$defaults.pDatatype = [IntPtr]::Zero
  \$defaults.pDevMode  = [IntPtr]::Zero
  \$defaults.DesiredAccess = \$PRINTER_ACCESS_USE

  \$h = [IntPtr]::Zero
  \$okOpen = [RawPrintFile]::OpenPrinter(\$printerName, [ref]\$h, [ref]\$defaults)
  \$result["OpenPrinter"] = \$okOpen
  \$result["OpenPrinter.LastError"] = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()

  if (-not \$okOpen) {
    # Retry with NULL defaults — some drivers reject an explicit access
    # mask on OpenPrinter but work fine for the default (implicit) access
    # level, which is all StartDocPrinter/WritePrinter actually need.
    \$hRetry = [IntPtr]::Zero
    \$nullDefaults = New-Object RawPrintFile+PrinterDefaults
    \$okOpenRetry = [RawPrintFile]::OpenPrinter(\$printerName, [ref]\$hRetry, [ref]\$nullDefaults)
    \$result["OpenPrinter.retryWithNullDefaults"] = \$okOpenRetry
    \$result["OpenPrinter.retryWithNullDefaults.LastError"] = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if (\$okOpenRetry) {
      \$h = \$hRetry
      \$okOpen = \$true
    }
  }

  if (-not \$okOpen) { throw ("OpenPrinter failed for " + \$printerName) }

  \$di = New-Object RawPrintFile+DocInfo
  \$di.pDocName = "ShiftReport"; \$di.pDatatype = "RAW"
  \$job = [RawPrintFile]::StartDocPrinterA(\$h, 1, [ref]\$di)
  \$result["StartDocPrinter"] = \$job
  \$result["StartDocPrinter.LastError"] = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
  if (\$job -eq 0) { throw "StartDocPrinter failed" }

  \$okPage = [RawPrintFile]::StartPagePrinter(\$h)
  \$result["StartPagePrinter"] = \$okPage
  if (-not \$okPage) { throw "StartPagePrinter failed" }

  \$w = 0
  \$okWrite = [RawPrintFile]::WritePrinter(\$h, \$bytes, \$bytes.Length, [ref]\$w)
  \$result["WritePrinter"] = \$okWrite
  \$result["WritePrinter.LastError"] = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
  \$result["bytesWritten"] = \$w
  if (-not \$okWrite) { throw "WritePrinter failed" }

  [RawPrintFile]::EndPagePrinter(\$h) | Out-Null
  [RawPrintFile]::EndDocPrinter(\$h) | Out-Null
  [RawPrintFile]::ClosePrinter(\$h) | Out-Null
  \$result["success"] = \$true
} catch {
  \$result["success"] = \$false
  \$result["exception"] = \$_.Exception.Message
}
\$result | ConvertTo-Json -Compress
''';

      final result = await Process.run('powershell', [
        '-NonInteractive',
        '-NoProfile',
        '-Command',
        script,
      ]);
      final stdout = result.stdout.toString().trim();
      final stderr = result.stderr.toString().trim();
      await _printLog('  powershell exitCode=${result.exitCode}');
      if (stdout.isNotEmpty) await _printLog('  stdout: $stdout');
      if (stderr.isNotEmpty) await _printLog('  stderr: $stderr');

      bool success = false;
      String reason = 'exitCode=${result.exitCode}';
      try {
        final parsed = jsonDecode(stdout) as Map<String, dynamic>;
        success =
            parsed['success'] == true &&
            (parsed['bytesWritten'] as num? ?? 0) > 0;
        if (success) {
          reason = 'wrote ${parsed['bytesWritten']} bytes';
        } else {
          final openErr = parsed['OpenPrinter.LastError'];
          final installed = (parsed['installedPrinters'] as List?)?.join(', ');
          final exact =
              installed != null &&
              (parsed['installedPrinters'] as List).contains(printerName);
          reason =
              '${parsed['exception'] ?? 'unknown error'}'
              '${openErr != null ? ' (Win32 error $openErr)' : ''}'
              '${installed != null ? ' — installed printers: [$installed]'
                        '${exact ? '' : ' — NAME NOT FOUND IN THIS LIST'}' : ''}';
        }
      } catch (_) {
        reason = stderr.isNotEmpty
            ? stderr
            : 'invalid response from spooler script';
      }

      if (success) {
        Log.d(
          'Print',
          '✅ Raw report sent via Windows spooler → $printerName ($reason)',
        );
        await _printLog('  RESULT: success ($reason)');
        _notify('تمت طباعة التقرير بنجاح ✅');
      } else {
        Log.e('Print', '❌ Raw report spooler FAILED → $printerName ($reason)');
        await _printLog('  RESULT: FAILED — $reason');
        // Full detail always goes to the log file; the on-screen message is
        // truncated so it stays readable in a SnackBar.
        final shortReason = reason.length > 160
            ? '${reason.substring(0, 160)}…'
            : reason;
        _notify('فشلت طباعة التقرير: $shortReason', error: true);
      }
    } catch (e) {
      Log.e('Print', '❌ Raw report Windows process error: $e');
      await _printLog('  EXCEPTION: $e');
      _notify('فشلت طباعة التقرير: $e', error: true);
    } finally {
      try {
        await tmp?.delete();
      } catch (e) {
        Log.w('Print', 'psSingleQuoted failed', e);
      }
    }
  }

  /// Self-contained navigator key so this service never needs to import
  /// main.dart (a circular dependency — main.dart already imports this
  /// file). Register this SAME key on MaterialApp's `navigatorKey` in
  /// main.dart so the dependency only ever flows one way (main → service).
  static final navigatorKey = GlobalKey<NavigatorState>();

  /// Shows a short-lived SnackBar via [navigatorKey], so print failures are
  /// visible to the cashier/admin even though this is a plain service class
  /// with no BuildContext of its own, and even though the installed
  /// (release) build has no attached console to see debugPrint.
  void _notify(String message, {bool error = false}) {
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return;
    try {
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: error ? Colors.red : Colors.green,
          duration: const Duration(seconds: 5),
        ),
      );
    } catch (e) {
      Log.w('Print', '_notify failed', e);
    }
  }

  /// Appends a timestamped line to a persistent print-diagnostics log file
  /// (Documents/QuickServe_print_log.txt). debugPrint is invisible in the
  /// installed release build (no attached console), so this is the only way
  /// to get real diagnostic detail back from a cashier's machine.
  static Future<void> _printLog(String line) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/RestoPOS_print_log.txt');
      await file.writeAsString(
        '${DateTime.now().toIso8601String()}  $line\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (e) {
      Log.w('Print', '_printLog failed', e);
    }
  }

  /// Kitchen receipt for a web order (converts to printable format).
  /// [simpleOrderNumber] overrides the display number on the receipt
  /// (e.g. "WEB-1042" assigned locally at the time of acceptance).
  /// Prints the same kitchen + invoice receipts used for regular POS orders,
  /// built from an accepted web order (same style/pipeline).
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
      areaId: order.areaId,
      deliveryAddress: order.deliveryAddress,
      deliveryFee: order.deliveryFee,
      notes: order.notes,
      source: 'WEB',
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
    // Same style as regular orders: kitchen bon + customer invoice.
    await _printKitchen(syntheticOrder);
    await _printInvoice(syntheticOrder, role: 'INVOICE');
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

    if ((conn == 'USB' || conn == 'WINDOWS' || conn == 'BLUETOOTH') &&
        target.isNotEmpty) {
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
    Log.d('Print', '✅ Test receipt saved to: ${file.path}');
  }

  // ── Internal generators ────────────────────────────────────────────────────

  Future<void> _printKitchen(Order order) async {
    final categories = await _loadProductCategories(order.items);
    final logoBytes = await _loadLogoBytes();
    final pdfBytes = await _buildKitchenPdf(
      order,
      categories: categories,
      logoBytes: logoBytes,
    );
    final escPosBytes = EscPosHelper.buildKitchenReceipt(
      order,
      categories: categories,
    );
    await _dispatch(pdfBytes, escPosBytes: escPosBytes, role: 'KITCHEN');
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
      categories: categories,
    );
    await _dispatch(pdfBytes, escPosBytes: escPosBytes, role: role);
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
        Log.w('Print', '⚠️ No active printer for role: $role — skipping print');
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

        Log.d(
          'Print',
          '🖨️ Dispatching [$role] → connection=$connection target=$target',
        );

        if ((connection == 'USB' ||
                connection == 'WINDOWS' ||
                connection == 'BLUETOOTH') &&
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
            await _dispatchViaTcp(
              Uint8List.fromList(escPosBytes),
              address: target,
            );
          } else {
            // Fallback: send raw PDF bytes
            await _dispatchViaTcp(pdfBytes, address: target);
          }
        } else if (connection == 'PDF') {
          // ── Inkjet / laser printer — intentional print-preview dialog ────
          await Printing.layoutPdf(onLayout: (_) async => pdfBytes);
        } else {
          Log.w(
            'Print',
            '⚠️ Unknown printer config: connection=$connection target=$target',
          );
        }
      }
    } catch (e) {
      // Log and continue — never fall back to a dialog on error.
      Log.e('Print', '⚠️ Print dispatch error: $e');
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

    Log.d(
      'Print',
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

      Log.d('Print', '✅ TCP print complete → $host:$port');
    } on SocketException catch (e) {
      Log.e('Print', '⚠️ TCP print failed ($host:$port): $e');
    } finally {
      socket?.destroy();
    }
  }

  // ── PDF builders ───────────────────────────────────────────────────────────

  static pw.Font? _arabicRegular;
  static pw.Font? _arabicBold;

  /// Loads Cairo (Arabic-compatible) fonts once and caches them for the
  /// session. Fonts are bundled as local assets (not fetched from Google
  /// Fonts at print time) — a network fetch could hang under load or fail
  /// entirely, which printed receipts as tofu boxes. See ReceiptFonts.
  static Future<pw.ThemeData> _arabicTheme() async {
    _arabicRegular ??= await ReceiptFonts.regular();
    _arabicBold ??= await ReceiptFonts.bold();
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
      Log.w('Print', '⚠️ _loadProductCategories: $e');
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
              'RestoPOS',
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
    Uint8List? logoBytes,
  }) async {
    final doc = pw.Document(theme: await _arabicTheme());

    pw.MemoryImage? logoImage;
    if (logoBytes != null && logoBytes.isNotEmpty) {
      try {
        logoImage = pw.MemoryImage(logoBytes);
      } catch (e) {
        Log.w('Print', '_buildKitchenPdf failed', e);
      }
    }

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
              // ── Logo (only if uploaded) ────────────────────────────────
              if (logoImage != null) ...[
                pw.Center(
                  child: pw.Image(
                    logoImage,
                    height: 78,
                    fit: pw.BoxFit.contain,
                  ),
                ),
                pw.SizedBox(height: 3),
              ],

              // ── Title ──────────────────────────────────────────────────
              pw.Center(
                child: pw.Text(
                  'إيصال مطبخ',
                  style: pw.TextStyle(
                    fontSize: 13,
                    fontWeight: pw.FontWeight.bold,
                  ),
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
                    fontSize: 12,
                    fontWeight: pw.FontWeight.bold,
                  ),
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
                  ),
                ),
              ],

              pw.SizedBox(height: 3),
              _rxSep(),
              pw.SizedBox(height: 3),

              // ── Order number (right) + date/time (left) on one row ─────
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Text(
                    displayOrderNum,
                    style: pw.TextStyle(
                      fontSize: 14,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.Text(
                    _formatDateTime(order.createdAt),
                    style: pw.TextStyle(
                      fontSize: 9,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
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
                border: const pw.TableBorder(
                  top: pw.BorderSide(width: 1.5),
                  bottom: pw.BorderSide(width: 1.5),
                  left: pw.BorderSide.none,
                  right: pw.BorderSide.none,
                  horizontalInside: pw.BorderSide(width: 0.5),
                  verticalInside: pw.BorderSide(width: 0.5),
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
                          horizontal: 1,
                        ),
                        child: pw.Text(
                          'كم',
                          maxLines: 1,
                          softWrap: false,
                          textAlign: pw.TextAlign.center,
                          style: pw.TextStyle(
                            fontSize: 9,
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
                          style: pw.TextStyle(
                            fontSize: 9,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  ...order.items.map((item) {
                    final infoLine = _itemInfoLine(item, categories);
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
                          child: pw.Column(
                            // RTL page: CrossAxisAlignment.start = the RIGHT
                            // edge of the cell (end would hug the left).
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              pw.Text(
                                item.productName,
                                style: pw.TextStyle(
                                  fontSize: 10,
                                  fontWeight: pw.FontWeight.bold,
                                ),
                              ),
                              // Category + size + weight, solid black (grey
                              // dithers on thermal printers). Small normal
                              // size so long names (e.g. «السندوتشات السوري»)
                              // fit on one line instead of shrinking.
                              if (infoLine != null)
                                pw.Text(
                                  infoLine,
                                  maxLines: 2,
                                  style: pw.TextStyle(
                                    fontSize: 7,
                                    fontWeight: pw.FontWeight.bold,
                                  ),
                                ),
                              ...item.extras.map(
                                (ex) => pw.Text(
                                  '+ ${ex.extraName} ×${ex.quantity}',
                                  style: pw.TextStyle(
                                    fontSize: 9,
                                    fontWeight: pw.FontWeight.bold,
                                  ),
                                ),
                              ),
                              // Black — red dithers into dots on thermal.
                              if (item.notes != null && item.notes!.isNotEmpty)
                                pw.Text(
                                  '⚠ ${item.notes}',
                                  style: pw.TextStyle(
                                    fontSize: 9,
                                    fontWeight: pw.FontWeight.bold,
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
                  style: pw.TextStyle(
                    fontSize: 10,
                    fontWeight: pw.FontWeight.bold,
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
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(
            '$label:',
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
      } catch (e) {
        Log.w('Print', '_buildInvoicePdf failed', e);
      }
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
                    height: 78,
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
                      fontSize: 14,
                      fontWeight: pw.FontWeight.bold,
                    ),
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
                      fontSize: 10,
                      fontWeight: pw.FontWeight.bold,
                    ),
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
                    fontSize: 12,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
              pw.SizedBox(height: 3),
              _rxSep(),
              pw.SizedBox(height: 3),

              // ── 5. Order number (right) + date/time (left) on same line ──
              // RTL page: the first Row child renders on the RIGHT.
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    displayOrderNum,
                    style: pw.TextStyle(
                      fontSize: 11,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.Text(
                    _formatDateTime(order.createdAt),
                    style: pw.TextStyle(
                      fontSize: 9,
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

              if (order.discount > 0)
                _rxTotal(
                  'الخصم (${(order.discount / order.subtotal * 100).toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '')}%)',
                  '-${_formatPrice(order.discount)}',
                ),

              // ── 17. Delivery fee (delivery only, > 0) ─────────────────
              if (order.deliveryFee > 0)
                _rxTotal('التوصيل', _formatPrice(order.deliveryFee)),

              // ── 18. Grand total ────────────────────────────────────────
              pw.SizedBox(height: 2),
              _rxTotal(
                'الإجمالي النهائي',
                _formatPrice(order.total),
                fontSize: 12,
              ),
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
                    fontSize: 10,
                  ),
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

  /// Info row: Arabic label on the right, value on the left — bold 9pt.
  static pw.Widget _rxRow(String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            value,
            style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(
            '$label:',
            style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
          ),
        ],
      ),
    );
  }

  /// Total row: «label: amount» as one compact right-aligned line, bold.
  static pw.Widget _rxTotal(
    String label,
    String amount, {
    double fontSize = 10,
  }) {
    final style = pw.TextStyle(
      fontWeight: pw.FontWeight.bold,
      fontSize: fontSize,
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Text('$label: $amount', style: style),
    );
  }

  /// 4-column products table: جملة | سعر | كم | المنتج (left→right on paper, RTL reading order).
  static pw.Widget _rxProductsTable(
    List<OrderItem> items, {
    Map<String, String> categories = const {},
  }) {
    // Header font a touch smaller so «الإجمالي» fits on one line in its
    // narrow column instead of wrapping.
    pw.TextStyle hdr() =>
        pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold);
    pw.TextStyle cell() =>
        pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold);
    // Solid black — grey dithers into dots on 1-bit thermal printers.
    // Small normal size so long category names (e.g. «السندوتشات السوري»)
    // fit on one line inside the product column.
    pw.TextStyle sub() =>
        pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold);
    pw.TextStyle noteStyle() =>
        pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold);

    return pw.Table(
      border: const pw.TableBorder(
        top: pw.BorderSide(width: 1.5),
        bottom: pw.BorderSide(width: 1.5),
        left: pw.BorderSide.none,
        right: pw.BorderSide.none,
        horizontalInside: pw.BorderSide(width: 0.5),
        verticalInside: pw.BorderSide(width: 0.5),
      ),
      columnWidths: const {
        0: pw.FixedColumnWidth(38), // الإجمالي (widest of the number cols)
        1: pw.FixedColumnWidth(24), // سعر
        2: pw.FixedColumnWidth(16), // كم
        3: pw.FlexColumnWidth(), // المنتج (widest — long category names)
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
                'الإجمالي',
                textAlign: pw.TextAlign.center,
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
                style: hdr(),
              ),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(
                vertical: 3,
                horizontal: 1,
              ),
              child: pw.Text(
                'كم',
                maxLines: 1,
                softWrap: false,
                textAlign: pw.TextAlign.center,
                style: hdr(),
              ),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(
                vertical: 3,
                horizontal: 2,
              ),
              child: pw.Text('المنتج', style: hdr()),
            ),
          ],
        ),
        // Data rows
        ...items.map((item) {
          final infoLine = _itemInfoLine(item, categories);
          return pw.TableRow(
            children: [
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  vertical: 3,
                  horizontal: 2,
                ),
                child: pw.Text(
                  _formatPrice(item.totalPrice),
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
                  // RTL page: CrossAxisAlignment.start = the RIGHT edge of
                  // the cell (end would hug the left).
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(item.productName, style: cell()),
                    // Category + size + weight under the name, at a normal
                    // fixed size (not auto-shrunk) — wraps onto a 2nd line
                    // for long category names instead of scaling down.
                    if (infoLine != null)
                      pw.Text(infoLine, maxLines: 2, style: sub()),
                    ...item.extras.map(
                      (ex) => pw.Text(
                        // ×N shown when there is more than one, matching the
                        // ESC/POS receipt — the kitchen has to know whether
                        // that is one helping or three.
                        '+ ${ex.extraName}'
                        '${ex.quantity > 1 ? ' ×${ex.quantity}' : ''}'
                        '  ${_formatPrice(ex.totalPrice)}',
                        style: sub(),
                      ),
                    ),
                    if (item.notes != null && item.notes!.isNotEmpty)
                      pw.Text('* ${item.notes}', style: noteStyle()),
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

  /// One combined info line under the product name:
  /// «[القسم] — الحجم — الوزن» (only the parts that exist).
  static String? _itemInfoLine(OrderItem item, Map<String, String> categories) {
    final weightText = _formatWeight(item.weightGrams);
    final parts = <String>[
      if ((categories[item.productId] ?? '').isNotEmpty)
        categories[item.productId]!,
      // Weight products carry a pseudo-size («Per Kg»/«كيلو») — the actual
      // weight replaces it, so hide the size whenever a weight exists.
      if (weightText == null && _getDisplaySize(item.sizeName) != null)
        _getDisplaySize(item.sizeName)!,
      ?weightText,
    ];
    if (parts.isEmpty) return null;
    return parts.join(' — ');
  }

  /// Formats a weight in grams for receipts: 250 → «250 جم»,
  /// 1000 → «1 كيلو», 1500 → «1.5 كيلو».
  static String? _formatWeight(double? grams) {
    if (grams == null || grams <= 0) return null;
    if (grams % 1000 == 0) return '${(grams / 1000).toInt()} كيلو';
    if (grams > 1000) {
      final kg = grams / 1000;
      return '${kg.toStringAsFixed(kg.truncateToDouble() == kg ? 0 : 2)} كيلو';
    }
    return '${grams.toInt()} جم';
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
      'standard',
      'ستاندر',
      'قياسي',
      'default',
      'one size',
      'one price',
      // Weight products' pseudo-size — the printed weight replaces it.
      'per kg',
      'كيلو',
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
        } catch (e) {
          Log.w('Print', '_loadLogoBytes failed', e);
        }
      }
      return {'nameAr': nameAr, 'nameEn': nameEn, 'phoneNumbers': phones};
    } catch (_) {
      return {};
    }
  }
}

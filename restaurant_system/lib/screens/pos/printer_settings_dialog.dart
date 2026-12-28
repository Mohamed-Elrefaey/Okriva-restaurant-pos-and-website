import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:windows_printer/windows_printer.dart';
import 'package:restaurant_system/services/print_service.dart';
import 'package:restaurant_system/services/bluetooth_scanner.dart';
import 'package:quickserve_shared/utils/log.dart';

// Valid connection types that the backend accepts.
// 'USB'        = thermal printer via Windows USB driver (silent, no dialog)
// 'TCP'        = network thermal printer via IP socket
// 'PDF'        = inkjet / laser (intentionally opens print-preview dialog)
// 'BLUETOOTH'  = Bluetooth printer (Windows spooler, same path as USB)
const _kConnectionTypes = ['USB', 'TCP', 'PDF', 'BLUETOOTH'];

/// Normalise legacy 'WINDOWS' DB entries to 'USB' so the UI handles them
/// correctly and new saves always use the current backend enum value.
String _normConn(String? raw) {
  final up = (raw ?? 'USB').toUpperCase();
  return up == 'WINDOWS' ? 'USB' : (up.isEmpty ? 'USB' : up);
}

/// The three printer roles exposed in the UI.
/// KITCHEN  → kitchen receipts only
/// INVOICE  → customer / driver receipts only
/// BOTH     → all receipt types (single-printer setup)
const _kPrinterTypes = ['KITCHEN', 'INVOICE', 'BOTH'];

const _kTypeLabels = {
  'KITCHEN': 'مطبخ فقط',
  'INVOICE': 'فاتورة فقط',
  'BOTH': 'مطبخ + فاتورة',
};

const _kTypeIcons = {
  'KITCHEN': Icons.restaurant,
  'INVOICE': Icons.receipt_long,
  'BOTH': Icons.print,
};

const _kTypeColors = {
  'KITCHEN': Color(0xFFE65100), // deep orange
  'INVOICE': Color(0xFF1565C0), // deep blue
  'BOTH': Color(0xFF2E7D32), // dark green
};

const _kPrintersKey = 'cached_printers_json';

const _kConnectionLabels = {
  'USB': 'USB — طابعة حرارية (بدون نافذة حوار)',
  'PDF': 'PDF — طابعة عادية (inkjet / laser)',
  'TCP': 'شبكة (IP) — طابعة حرارية',
  'BLUETOOTH': 'بلوتوث — طابعة حرارية لاسلكية',
};

class PrinterSettingsDialog extends StatefulWidget {
  const PrinterSettingsDialog({super.key});

  @override
  State<PrinterSettingsDialog> createState() => _PrinterSettingsDialogState();
}

class _PrinterSettingsDialogState extends State<PrinterSettingsDialog> {
  List<Map<String, dynamic>> _printers = [];
  List<String> _windowsPrinters = [];
  bool _loading = false; // no initial spinner — load from cache immediately

  @override
  void initState() {
    super.initState();
    _loadFromCacheThenServer();
  }

  /// Show cached printers instantly (< 1 ms), then refresh from server in background.
  Future<void> _loadFromCacheThenServer() async {
    // 1. Instant: load from SharedPreferences (same cache PrintService uses)
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_kPrintersKey);
      if (cached != null && cached.isNotEmpty) {
        final list = (jsonDecode(cached) as List).cast<Map<String, dynamic>>();
        if (mounted) setState(() => _printers = list);
      }
    } catch (e) {
      Log.w('PrinterSettingsDia', '_loadFromCacheThenServer failed', e);
    }

    // 2. Background: enumerate Windows printers (Win32 call, can be slow)
    WindowsPrinter.getAvailablePrinters()
        .timeout(const Duration(seconds: 6), onTimeout: () => <String>[])
        .catchError((_) => <String>[])
        .then((wp) {
          if (mounted) setState(() => _windowsPrinters = wp);
        });
  }

  Future<void> _refreshFromServer({bool showSpinner = false}) async {
    if (showSpinner && mounted) setState(() => _loading = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_kPrintersKey);
      final fresh = cached != null && cached.isNotEmpty
          ? (jsonDecode(cached) as List).cast<Map<String, dynamic>>()
          : <Map<String, dynamic>>[];
      // getPrinters() swallows connection errors and returns [] rather than
      // throwing — an empty result here is indistinguishable from "offline"
      // from a genuine "no printers configured", so never let it wipe an
      // already-populated cache (that includes offline-added printers).
      if (fresh.isNotEmpty || _printers.isEmpty) {
        if (mounted) setState(() => _printers = fresh);
        prefs.setString(_kPrintersKey, jsonEncode(fresh));
      }
    } catch (e) {
      Log.w('PrinterSettingsDia', '_refreshFromServer failed', e);
    }
    if (showSpinner && mounted) setState(() => _loading = false);
  }

  Future<void> _load() => _refreshFromServer(showSpinner: true);

  Future<void> _delete(String id) async {
    final ps = context.read<PrintService>();
    try {
      final prefs = await SharedPreferences.getInstance();
      final updated = _printers.where((p) => p['id'] != id).toList();
      await prefs.setString(_kPrintersKey, jsonEncode(updated));
      ps.invalidatePrinterCache();
      if (mounted) setState(() => _printers = updated);
    } catch (e) {
      Log.e(
        'PrinterSettingsDia',
        'Printer delete server call failed ($e) — deleting locally',
      );
      try {
        final prefs = await SharedPreferences.getInstance();
        final updated = _printers.where((p) => p['id'] != id).toList();
        await prefs.setString(_kPrintersKey, jsonEncode(updated));
        ps.invalidatePrinterCache();
        if (mounted) setState(() => _printers = updated);
      } catch (e2) {
        if (mounted) _showSnack('فشل حذف الطابعة: $e2', error: true);
      }
    }
  }

  // Only shows SnackBar for errors — success notifications are suppressed.
  void _showSnack(String msg, {bool error = false}) {
    if (!error) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(msg), backgroundColor: Colors.red));
  }

  void _openForm({Map<String, dynamic>? existing}) {
    showDialog(
      context: context,
      builder: (_) => _PrinterFormDialog(
        existing: existing,
        windowsPrinters: _windowsPrinters,
        onSaved: () {
          context.read<PrintService>().invalidatePrinterCache();
          // Re-read from the local cache first (picks up a printer that was
          // just saved offline, which _load()/_refreshFromServer alone
          // wouldn't see since it only talks to the server) then refresh.
          _loadFromCacheThenServer();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660, maxHeight: 680),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Header ──────────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(12),
                ),
              ),
              child: Row(
                children: [
                  const Icon(Icons.print_outlined, color: Colors.white),
                  const SizedBox(width: 10),
                  Text(
                    'إعدادات الطابعة',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.refresh, color: Colors.white),
                    tooltip: 'تحديث',
                    onPressed: _load,
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // ── Printer list ─────────────────────────────────────────────
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _printers.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.print_disabled_outlined,
                            size: 48,
                            color: Colors.grey,
                          ),
                          const SizedBox(height: 12),
                          const Text('لا توجد طابعات مضافة'),
                          const SizedBox(height: 8),
                          TextButton.icon(
                            icon: const Icon(Icons.add),
                            label: const Text('أضف طابعة الآن'),
                            onPressed: () => _openForm(),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                      itemCount: _printers.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) => _PrinterTile(
                        printer: _printers[i],
                        windowsPrinters: _windowsPrinters,
                        onEdit: () => _openForm(existing: _printers[i]),
                        onDelete: () => _delete(_printers[i]['id'] as String),
                      ),
                    ),
            ),

            // ── Maintenance section ──────────────────────────────────────
            _MaintenancePanel(windowsPrinters: _windowsPrinters),

            // ── Footer ───────────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: FilledButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('إضافة طابعة'),
                onPressed: () => _openForm(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Maintenance / diagnostics panel ──────────────────────────────────────────

class _MaintenancePanel extends StatefulWidget {
  const _MaintenancePanel({required this.windowsPrinters});
  final List<String> windowsPrinters;

  @override
  State<_MaintenancePanel> createState() => _MaintenancePanelState();
}

class _MaintenancePanelState extends State<_MaintenancePanel> {
  bool _expanded = false;
  bool _busy = false;
  String? _result;

  Future<void> _runAsync(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _result = null;
    });
    try {
      await action();
      if (mounted) {
        setState(() {
          _busy = false;
          _result = 'تم ✓';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _result = 'خطأ: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 1),
        InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                const Icon(Icons.build_outlined, size: 18, color: Colors.grey),
                const SizedBox(width: 8),
                const Text(
                  'أدوات التشخيص والصيانة',
                  style: TextStyle(color: Colors.grey, fontSize: 13),
                ),
                const Spacer(),
                Icon(
                  _expanded ? Icons.expand_less : Icons.expand_more,
                  color: Colors.grey,
                ),
              ],
            ),
          ),
        ),
        if (_expanded) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Buttons row
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _DiagButton(
                      label: 'مسح طابور الطباعة',
                      icon: Icons.clear_all,
                      busy: _busy,
                      onPressed: () =>
                          _runAsync(() async => PrintService.clearPrintQueue()),
                    ),
                    _DiagButton(
                      label: 'إعادة تشغيل خدمة الطباعة',
                      icon: Icons.restart_alt,
                      busy: _busy,
                      color: Colors.orange,
                      onPressed: () =>
                          _runAsync(() async => PrintService.restartSpooler()),
                    ),
                    if (widget.windowsPrinters.isNotEmpty)
                      _DiagButton(
                        label: 'فحص حالة الطابعة',
                        icon: Icons.monitor_heart_outlined,
                        busy: _busy,
                        onPressed: () => _showStatusPicker(context),
                      ),
                    _DiagButton(
                      label: 'معاينة PDF اختباري',
                      icon: Icons.picture_as_pdf_outlined,
                      busy: _busy,
                      color: Colors.indigo,
                      onPressed: () => _runAsync(PrintService.previewTestPdf),
                    ),
                    _DiagButton(
                      label: 'تصدير إيصال نصي',
                      icon: Icons.file_open_outlined,
                      busy: _busy,
                      color: Colors.teal,
                      onPressed: () =>
                          _runAsync(PrintService.exportTestReceiptToFile),
                    ),
                  ],
                ),

                // Result banner
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 8),
                        Text('جارٍ التنفيذ…', style: TextStyle(fontSize: 12)),
                      ],
                    ),
                  ),
                if (_result != null)
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _result!.contains('✓')
                          ? Colors.green.shade50
                          : Colors.orange.shade50,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: _result!.contains('✓')
                            ? Colors.green.shade200
                            : Colors.orange.shade200,
                      ),
                    ),
                    child: Text(_result!, style: const TextStyle(fontSize: 12)),
                  ),

                // Help text
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'إذا ظهرت المهمة في طابور Windows لكن الطابعة لم تطبع:\n'
                    '1. تأكد أن الطابعة ليست متوقفة مؤقتاً في Windows\n'
                    '2. اضغط "مسح طابور الطباعة" ثم أعد الطباعة\n'
                    '3. إذا استمرت المشكلة اضغط "إعادة تشغيل خدمة الطباعة" (يحتاج صلاحيات مدير)',
                    style: TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  void _showStatusPicker(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => _StatusCheckerDialog(printers: widget.windowsPrinters),
    );
  }
}

class _DiagButton extends StatelessWidget {
  const _DiagButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    required this.busy,
    this.color,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool busy;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      icon: Icon(icon, size: 16),
      label: Text(label, style: const TextStyle(fontSize: 12)),
      style: color != null
          ? OutlinedButton.styleFrom(foregroundColor: color)
          : null,
      onPressed: busy ? null : onPressed,
    );
  }
}

// ─── Status checker dialog ─────────────────────────────────────────────────────

class _StatusCheckerDialog extends StatefulWidget {
  const _StatusCheckerDialog({required this.printers});
  final List<String> printers;

  @override
  State<_StatusCheckerDialog> createState() => _StatusCheckerDialogState();
}

class _StatusCheckerDialogState extends State<_StatusCheckerDialog> {
  String? _selected;
  bool _checking = false;
  Map<String, dynamic>? _status;

  Future<void> _check() async {
    if (_selected == null) return;
    setState(() {
      _checking = true;
      _status = null;
    });

    // getPrinterStatus uses PowerShell in a child process, so it cannot
    // freeze the Flutter UI even if the Windows spooler is unresponsive.
    final s = await PrintService.getPrinterStatus(_selected!);
    if (mounted) {
      setState(() {
        _checking = false;
        _status = s;
      });
    }
  }

  Widget _statusRow(String label, bool ok, String? detail) {
    return Row(
      children: [
        Icon(
          ok ? Icons.check_circle_outline : Icons.cancel_outlined,
          size: 18,
          color: ok ? Colors.green : Colors.red,
        ),
        const SizedBox(width: 6),
        Text('$label: ', style: const TextStyle(fontSize: 12)),
        Text(
          ok ? 'نعم' : detail ?? 'لا',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: ok ? Colors.green : Colors.red,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ready = _status?['ready'] == true;
    return AlertDialog(
      title: const Text('حالة الطابعة'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _selected,
              decoration: const InputDecoration(labelText: 'اختر الطابعة'),
              items: widget.printers
                  .map((n) => DropdownMenuItem(value: n, child: Text(n)))
                  .toList(),
              onChanged: _checking
                  ? null
                  : (v) => setState(() {
                      _selected = v;
                      _status = null;
                    }),
            ),
            const SizedBox(height: 16),

            if (_checking) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              const Text(
                'جارٍ الاستعلام عن حالة الطابعة…\n'
                'قد يستغرق حتى 8 ثوانٍ إذا كان الجهاز بطيئاً',
                style: TextStyle(fontSize: 12, color: Colors.grey),
                textAlign: TextAlign.center,
              ),
            ] else if (_status != null) ...[
              // Overall verdict header
              Row(
                children: [
                  Icon(
                    ready ? Icons.check_circle : Icons.error,
                    color: ready ? Colors.green : Colors.red,
                    size: 22,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    ready ? '✅ الطابعة جاهزة للطباعة' : '❌ الطابعة غير جاهزة',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: ready ? Colors.green : Colors.red,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // Granular status rows
              // 1) Driver / definition
              _statusRow(
                'تعريف الطابعة في Windows',
                _status!['driverFound'] == true,
                _status!['driverFound'] == true
                    ? null
                    : 'لم يتم العثور على الطابعة',
              ),
              const SizedBox(height: 6),
              // 2) Physical connection
              _statusRow(
                'التوصيل الفعلي',
                _status!['workOffline'] != true,
                _status!['workOffline'] == true
                    ? 'غير متصلة — تأكد من كابل USB'
                    : null,
              ),
              const SizedBox(height: 6),
              // 3) Detailed status
              _statusRow(
                'حالة التشغيل',
                ready,
                _status!['statusText'] as String?,
              ),
              const SizedBox(height: 10),
              // Queue info
              Row(
                children: [
                  const Icon(Icons.queue, size: 16, color: Colors.grey),
                  const SizedBox(width: 6),
                  Text(
                    'مهام في طابور الطباعة: ${_status!['pendingJobs'] ?? 0}',
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
              ),
              if (!ready) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.amber.shade300),
                  ),
                  child: const Text(
                    'الحلول المقترحة:\n'
                    '• افتح Windows ← الطابعات والماسحات الضوئية\n'
                    '• انقر الطابعة ← "إدارة الطابعة"\n'
                    '• تأكد من عدم تفعيل "إيقاف الطباعة مؤقتاً"\n'
                    '• اضغط "مسح طابور الطباعة" من شاشة الصيانة\n'
                    '• جرب فصل كابل USB وإعادة توصيله',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
      actions: [
        // Cancel/close is always available — user is never trapped
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_checking ? 'إلغاء' : 'إغلاق'),
        ),
        FilledButton(
          onPressed: _selected == null || _checking ? null : _check,
          child: const Text('فحص'),
        ),
      ],
    );
  }
}

// ─── Single printer tile ───────────────────────────────────────────────────────

class _PrinterTile extends StatefulWidget {
  const _PrinterTile({
    required this.printer,
    required this.windowsPrinters,
    required this.onEdit,
    required this.onDelete,
  });

  final Map<String, dynamic> printer;
  final List<String> windowsPrinters;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  State<_PrinterTile> createState() => _PrinterTileState();
}

class _PrinterTileState extends State<_PrinterTile> {
  bool _testing = false;
  String? _testResult;
  bool? _testOk;

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testResult = null;
      _testOk = null;
    });

    final printService = context.read<PrintService>();
    final conn = (widget.printer['connection'] as String? ?? 'TCP')
        .toUpperCase();
    final name = widget.printer['name'] as String?;
    final addr = widget.printer['address'] as String?;

    // PDF printers: single-step PDF test (no ASCII/Arabic split — irrelevant for PDF)
    if (conn == 'PDF') {
      try {
        await printService.testPrint(connection: conn, printerName: name);
        if (mounted) {
          setState(() {
            _testResult =
                '✅ تم إرسال طلب طباعة PDF\n'
                'تحقق من الطابعة — يجب أن يخرج إيصال اختباري';
            _testOk = true;
            _testing = false;
          });
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _testResult =
                '❌ فشل إرسال PDF\n'
                '${e.toString().replaceFirst('Exception: ', '')}\n\n'
                'تأكد أن اسم الطابعة مطابق تماماً لما في Windows ← الطابعات والماسحات الضوئية';
            _testOk = false;
            _testing = false;
          });
        }
      }
      return;
    }

    // Thermal printers (WINDOWS / TCP): two-step ASCII then Arabic test
    // Step 1 — ASCII-only (safe on any code page, isolates encoding from hardware)
    try {
      await printService.testPrint(
        connection: conn,
        address: addr,
        printerName: name,
        asciiOnly: true,
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _testResult =
              '❌ فشل الاختبار (ASCII)\n${e.toString().replaceFirst('Exception: ', '')}';
          _testOk = false;
          _testing = false;
        });
      }
      return;
    }

    // ASCII worked → try Arabic (detects encoding support)
    if (!mounted) return;
    setState(
      () => _testResult =
          '⏳ تم إرسال اختبار ASCII بنجاح\n'
          '• تأكد من وصول ورقة ASCII القصيرة\n'
          '• جارٍ اختبار الطباعة العربية…',
    );

    try {
      await printService.testPrint(
        connection: conn,
        address: addr,
        printerName: name,
        asciiOnly: false,
      );
      if (mounted) {
        setState(() {
          _testResult =
              '✅ اختبار الطباعة ناجح\n'
              '• تم التعرف على الطابعة في Windows\n'
              '• تم التحقق من التوصيل الفعلي ✓\n'
              '• الطباعة العربية تعمل\n'
              '• تحقق من وجود ورقتَي اختبار خرجتا من الطابعة';
          _testOk = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _testResult =
              '⚠️ الاتصال يعمل (ASCII نجح) لكن الطباعة العربية فشلت\n'
              'الحل: تأكد من اختيار CP-1256 أو Windows-1256 في إعدادات الطابعة\n'
              'الخطأ: ${e.toString().replaceFirst('Exception: ', '')}';
          _testOk = false;
        });
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.printer;
    final conn = (p['connection'] as String? ?? 'TCP').toUpperCase();
    final isWindows = conn == 'USB' || conn == 'WINDOWS' || conn == 'PDF';
    final isActive = p['isActive'] == true;
    final role = (p['type'] as String? ?? 'BOTH').toUpperCase();
    final roleColor = _kTypeColors[role] ?? const Color(0xFF2E7D32);
    final roleIcon = _kTypeIcons[role] ?? Icons.print;
    final roleLabel = _kTypeLabels[role] ?? role;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // Role-colored icon badge
              Container(
                width: 36,
                height: 36,
                margin: const EdgeInsets.only(right: 10),
                decoration: BoxDecoration(
                  color: roleColor.withAlpha(25),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: roleColor.withAlpha(80)),
                ),
                child: Icon(roleIcon, size: 18, color: roleColor),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          p['name'] as String? ?? '—',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(width: 8),
                        // Active/inactive dot
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isActive
                                ? Colors.green
                                : Colors.grey.shade400,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    // Role chip + connection info
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: roleColor.withAlpha(20),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            roleLabel,
                            style: TextStyle(
                              fontSize: 11,
                              color: roleColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          [
                            _kConnectionLabels[conn] ?? conn,
                            if (!isWindows && p['address'] != null)
                              p['address'] as String,
                          ].join(' · '),
                          style: TextStyle(
                            fontSize: 11,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (_testing)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                IconButton(
                  icon: const Icon(Icons.print_outlined, size: 20),
                  tooltip: 'اختبار الطباعة',
                  onPressed: _test,
                ),
              IconButton(
                icon: const Icon(Icons.edit_outlined, size: 20),
                tooltip: 'تعديل',
                onPressed: widget.onEdit,
              ),
              IconButton(
                icon: const Icon(
                  Icons.delete_outline,
                  size: 20,
                  color: Colors.red,
                ),
                tooltip: 'حذف',
                onPressed: () => _confirmDelete(context),
              ),
            ],
          ),
          if (_testResult != null)
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 30),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: _testOk == true
                      ? Colors.green.shade50
                      : Colors.red.shade50,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: _testOk == true
                        ? Colors.green.shade200
                        : Colors.red.shade200,
                  ),
                ),
                child: Text(_testResult!, style: const TextStyle(fontSize: 12)),
              ),
            ),
        ],
      ),
    );
  }

  void _confirmDelete(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('حذف الطابعة'),
        content: Text('هل تريد حذف "${widget.printer['name']}"؟'),
        actions: [
          TextButton(
            child: const Text('إلغاء'),
            onPressed: () => Navigator.pop(context),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('حذف'),
            onPressed: () {
              Navigator.pop(context);
              widget.onDelete();
            },
          ),
        ],
      ),
    );
  }
}

// ─── Add / edit printer form dialog ──────────────────────────────────────────

class _PrinterFormDialog extends StatefulWidget {
  const _PrinterFormDialog({
    this.existing,
    required this.windowsPrinters,
    required this.onSaved,
  });

  final Map<String, dynamic>? existing;
  final List<String> windowsPrinters;
  final VoidCallback onSaved;

  @override
  State<_PrinterFormDialog> createState() => _PrinterFormDialogState();
}

class _PrinterFormDialogState extends State<_PrinterFormDialog> {
  final _formKey = GlobalKey<FormState>();

  late String _connection;
  late String _type;
  late bool _isDefault;
  late bool _isActive;

  final _addressCtrl = TextEditingController();
  String? _selectedWindowsPrinter;
  List<BluetoothDevice> _btDevices = [];
  bool _btScanning = false;

  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    // Normalise legacy 'WINDOWS' → 'USB' so the dropdown has a valid selection.
    _connection = _normConn(e?['connection'] as String?);
    // Default to BOTH for new printers — safe for single-printer setups
    final rawType = (e?['type'] as String? ?? 'BOTH').toUpperCase();
    _type = _kPrinterTypes.contains(rawType) ? rawType : 'BOTH';
    _isDefault = e?['isDefault'] == true;
    _isActive = e?['isActive'] != false;
    // For USB: address holds the Windows printer name.
    // Fall back to name for records saved before address was populated.
    final existingAddress = e?['address'] as String? ?? '';
    final existingName = e?['name'] as String? ?? '';
    _addressCtrl.text = existingAddress.isNotEmpty
        ? existingAddress
        : existingName;
    if (_connection == 'USB' && _addressCtrl.text.isNotEmpty) {
      _selectedWindowsPrinter = _addressCtrl.text;
    }
  }

  @override
  void dispose() {
    _addressCtrl.dispose();
    super.dispose();
  }

  Future<void> _scanBluetooth() async {
    setState(() => _btScanning = true);
    try {
      final devices = await BluetoothScanner.scan();
      final paired = await BluetoothScanner.getPairedDevices();
      final merged = <BluetoothDevice>[];
      final seen = <String>{};
      for (final d in [...devices, ...paired]) {
        if (d.name != 'Unknown' && seen.add(d.name)) {
          merged.add(d);
        }
      }
      if (mounted) {
        setState(() {
          _btDevices = merged;
          if (merged.isNotEmpty) {
            _selectedWindowsPrinter = merged.first.name;
          }
          _btScanning = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _btScanning = false);
      Log.e('PrinterSettingsDia', 'Bluetooth scan error: $e');
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    // USB, BLUETOOTH, and PDF use the Windows printer picker.
    // TCP uses a manual IP:port text field.
    final usesWindowsPicker =
        _connection == 'USB' ||
        _connection == 'PDF' ||
        _connection == 'BLUETOOTH';

    final printerName = usesWindowsPicker
        ? (_selectedWindowsPrinter ?? '')
        : _addressCtrl.text.trim();

    final data = <String, dynamic>{
      'name': printerName,
      'type': _type,
      'connection': _connection,
      // For USB/BLUETOOTH: store the printer name in BOTH name and address so
      // the dispatch code can always find it via address.
      'address': _connection == 'USB' || _connection == 'BLUETOOTH'
          ? printerName
          : (_connection == 'PDF' ? null : _addressCtrl.text.trim()),
      'isDefault': _isDefault,
      'isActive': _isActive,
    };

    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_kPrintersKey);
      final list = cached != null && cached.isNotEmpty
          ? (jsonDecode(cached) as List).cast<Map<String, dynamic>>()
          : <Map<String, dynamic>>[];
      final id =
          widget.existing?['id'] as String? ??
          'local-${DateTime.now().microsecondsSinceEpoch}';
      final saved = {...data, 'id': id};
      final idx = list.indexWhere((p) => p['id'] == id);
      if (idx != -1) {
        list[idx] = saved;
      } else {
        list.add(saved);
      }
      await prefs.setString(_kPrintersKey, jsonEncode(list));
      if (!mounted) return;
      setState(() => _saving = false);
      Navigator.of(context).pop();
      widget.onSaved();
    } catch (e) {
      // Server unreachable — printer setup shouldn't require a live
      // connection, so fall back to saving the printer straight into the
      // local cache the app already reads from (cached_printers_json).
      Log.e(
        'PrinterSettingsDia',
        'Printer save server call failed ($e) — saving locally',
      );
      try {
        final prefs = await SharedPreferences.getInstance();
        final cached = prefs.getString(_kPrintersKey);
        final list = cached != null && cached.isNotEmpty
            ? (jsonDecode(cached) as List).cast<Map<String, dynamic>>()
            : <Map<String, dynamic>>[];
        final id =
            widget.existing?['id'] as String? ??
            'local-${DateTime.now().microsecondsSinceEpoch}';
        final saved = {...data, 'id': id};
        final idx = list.indexWhere((p) => p['id'] == id);
        if (idx != -1) {
          list[idx] = saved;
        } else {
          list.add(saved);
        }
        await prefs.setString(_kPrintersKey, jsonEncode(list));
        if (!mounted) return;
        setState(() => _saving = false);
        Navigator.of(context).pop();
        widget.onSaved();
      } catch (e2) {
        if (!mounted) return;
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e2'), backgroundColor: Colors.red),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    final isUsb = _connection == 'USB';
    final isPdf = _connection == 'PDF';
    final isBt = _connection == 'BLUETOOTH';
    final usesWindowsPicker = isUsb || isPdf || isBt;

    return AlertDialog(
      title: Text(isEdit ? 'تعديل الطابعة' : 'إضافة طابعة'),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _connection,
                decoration: const InputDecoration(labelText: 'نوع التوصيل'),
                items: _kConnectionTypes
                    .map(
                      (c) => DropdownMenuItem(
                        value: c,
                        child: Text(_kConnectionLabels[c] ?? c),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setState(() {
                  _connection = v!;
                  _selectedWindowsPrinter = null;
                }),
              ),
              const SizedBox(height: 16),
              // Printer role — radio button group
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  'نوع الإيصالات لهذه الطابعة',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
              const SizedBox(height: 4),
              RadioGroup<String>(
                groupValue: _type,
                onChanged: (v) => setState(() => _type = v!),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: _kPrinterTypes.map((t) {
                    final color = _kTypeColors[t]!;
                    final icon = _kTypeIcons[t]!;
                    final label = _kTypeLabels[t]!;
                    final sublabels = {
                      'KITCHEN': 'تطبع إيصالات المطبخ فقط',
                      'INVOICE': 'تطبع إيصالات العميل والتوصيل فقط',
                      'BOTH': 'تطبع جميع الإيصالات (مناسب لطابعة واحدة)',
                    };
                    return RadioListTile<String>(
                      contentPadding: EdgeInsets.zero,
                      value: t,
                      activeColor: color,
                      title: Row(
                        children: [
                          Icon(icon, size: 16, color: color),
                          const SizedBox(width: 6),
                          Text(
                            label,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: color,
                            ),
                          ),
                        ],
                      ),
                      subtitle: Text(
                        sublabels[t]!,
                        style: const TextStyle(fontSize: 11),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 4),
              if (usesWindowsPicker) ...[
                // Info box for USB mode (silent thermal printing)
                if (isUsb)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.green.shade50,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.green.shade200),
                    ),
                    child: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.check_circle_outline,
                              size: 15,
                              color: Colors.green,
                            ),
                            SizedBox(width: 6),
                            Text(
                              'طباعة تلقائية — بدون نافذة حوار',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                color: Colors.green,
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: 4),
                        Text(
                          '• يطبع مباشرة على الطابعة الحرارية بدون أي نافذة\n'
                          '• الكاشير يضغط تأكيد ← يخرج الإيصال فوراً\n'
                          '• اختر الطابعة من قائمة طابعات Windows المثبّتة',
                          style: TextStyle(fontSize: 11, color: Colors.green),
                        ),
                      ],
                    ),
                  ),
                // Info box for PDF mode
                if (isPdf)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.blue.shade50,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.blue.shade200),
                    ),
                    child: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.info_outline,
                              size: 15,
                              color: Colors.blue,
                            ),
                            SizedBox(width: 6),
                            Text(
                              'وضع الطابعة العادية (PDF)',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                color: Colors.blue,
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: 4),
                        Text(
                          '• الإيصالات تُولَّد كـ PDF وتُرسَل عبر Windows\n'
                          '• يعمل مع أي طابعة inkjet أو laser مثبّتة في Windows\n'
                          '• مناسب للاختبار — للإنتاج استخدم طابعة حرارية',
                          style: TextStyle(fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                // Info box for Bluetooth mode
                if (isBt)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.indigo.shade50,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.indigo.shade200),
                    ),
                    child: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.bluetooth,
                              size: 15,
                              color: Colors.indigo,
                            ),
                            SizedBox(width: 6),
                            Text(
                              'طابعة بلوتوث',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                color: Colors.indigo,
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: 4),
                        Text(
                          '• ابحث عن طابعات بلوتوث ثم اختر واحدة من القائمة\n'
                          '• يجب إقران الطابعة من Windows أولاً (Settings ← Bluetooth)\n'
                          '• بعد الإقران، ستظهر في قائمة طابعات Windows',
                          style: TextStyle(fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                if (isBt) ...[
                  OutlinedButton.icon(
                    icon: _btScanning
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.bluetooth_searching, size: 18),
                    label: Text(
                      _btScanning ? 'جارٍ البحث…' : 'بحث عن طابعات بلوتوث',
                    ),
                    onPressed: _btScanning ? null : _scanBluetooth,
                  ),
                  if (_btDevices.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      'تم العثور على ${_btDevices.length} جهاز بلوتوث',
                      style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                    ),
                    const SizedBox(height: 4),
                  ],
                  const SizedBox(height: 8),
                ],
                if (widget.windowsPrinters.isEmpty && !isBt)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade50,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.orange.shade300),
                    ),
                    child: const Text(
                      'لم يتم العثور على طابعات Windows.\n'
                      'تأكد من تثبيت الطابعة وتشغيلها.',
                      style: TextStyle(fontSize: 13),
                    ),
                  )
                else if (usesWindowsPicker)
                  DropdownButtonFormField<String>(
                    initialValue: _selectedWindowsPrinter,
                    decoration: InputDecoration(
                      labelText: isBt ? 'اختر طابعة بلوتوث' : 'اختر الطابعة',
                      prefixIcon: Icon(
                        isBt ? Icons.bluetooth : Icons.print_outlined,
                      ),
                    ),
                    items: () {
                      final source = isBt && _btDevices.isNotEmpty
                          ? _btDevices.map((d) => d.name).toList()
                          : widget.windowsPrinters;
                      return source
                          .map(
                            (n) => DropdownMenuItem(value: n, child: Text(n)),
                          )
                          .toList();
                    }(),
                    onChanged: (v) =>
                        setState(() => _selectedWindowsPrinter = v),
                    validator: (v) => v == null ? 'اختر طابعة' : null,
                  ),
              ] else
                TextFormField(
                  controller: _addressCtrl,
                  decoration: const InputDecoration(
                    labelText: 'عنوان الطابعة (IP أو IP:port)',
                    hintText: 'مثال: 192.168.1.100:9100',
                    prefixIcon: Icon(Icons.wifi),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'أدخل عنوان الطابعة'
                      : null,
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('افتراضية'),
                      value: _isDefault,
                      onChanged: (v) => setState(() => _isDefault = v!),
                      controlAffinity: ListTileControlAffinity.leading,
                    ),
                  ),
                  Expanded(
                    child: CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('مفعّلة'),
                      value: _isActive,
                      onChanged: (v) => setState(() => _isActive = v!),
                      controlAffinity: ListTileControlAffinity.leading,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('حفظ'),
        ),
      ],
    );
  }
}

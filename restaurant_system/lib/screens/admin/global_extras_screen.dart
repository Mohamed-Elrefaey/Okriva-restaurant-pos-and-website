import 'dart:io' show File, Directory, Platform;
import 'package:excel/excel.dart' hide Border;
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/global_extras_provider.dart';
import 'package:quickserve_shared/models/global_extra_model.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';
import '../../services/local_data_service.dart';
import '../../services/restaurant_api_service.dart';
import 'package:quickserve_shared/widgets/branch_aware_state.dart';
import 'package:quickserve_shared/utils/log.dart';

class GlobalExtrasScreen extends StatefulWidget {
  const GlobalExtrasScreen({super.key});
  @override
  State<GlobalExtrasScreen> createState() => _GlobalExtrasScreenState();
}

class _GlobalExtrasScreenState extends State<GlobalExtrasScreen>
    with BranchAwareState<GlobalExtrasScreen> {
  @override
  void onBranchChanged(String branchId) =>
      context.read<GlobalExtrasProvider>().loadExtras();

  final _searchController = TextEditingController();
  String _searchFilter = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final branchId = context.read<BranchProvider>().currentBranchId;
      if (mounted && branchId != null) {
        context.read<GlobalExtrasProvider>().loadExtras();
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<GlobalExtra> _filtered(List<GlobalExtra> extras) {
    if (_searchFilter.isEmpty) return extras;
    final q = _searchFilter.toLowerCase();
    return extras
        .where(
          (e) =>
              e.nameAr.toLowerCase().contains(q) ||
              e.name.toLowerCase().contains(q),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    return BranchAwareScaffold(
      bodyBuilder: (branchId) => _buildContent(branchId),
    );
  }

  Widget _buildContent(String branchId) {
    return Consumer<GlobalExtrasProvider>(
      builder: (context, provider, _) {
        final extras = _filtered(provider.extras);

        return Column(
          children: [
            _buildToolbar(
              context,
              provider.extras.length,
              extras.length,
              provider,
              branchId,
            ),
            const Divider(height: 1),
            if (provider.isLoading)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else if (extras.isEmpty)
              Expanded(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.add_circle_outline,
                        size: 64,
                        color: Colors.grey[300],
                      ),
                      const SizedBox(height: 16),
                      const Text('لا توجد إضافات'),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.add),
                        label: const Text('إضافة جديدة'),
                        onPressed: () => _showAddExtraDialog(branchId),
                      ),
                    ],
                  ),
                ),
              )
            else
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: _buildTable(extras, branchId),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildToolbar(
    BuildContext context,
    int total,
    int filtered,
    GlobalExtrasProvider provider,
    String branchId,
  ) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.black12)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 600) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'الإضافات ($filtered)',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (filtered != total)
                      Text(
                        ' من $total',
                        style: const TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                    IconButton(
                      icon: const Icon(Icons.download, size: 20),
                      onPressed: _downloadExtrasTemplate,
                      tooltip: 'تحميل قالب Excel',
                    ),
                    IconButton(
                      icon: const Icon(Icons.upload_file, size: 20),
                      onPressed: () => _uploadExtrasExcel(branchId),
                      tooltip: 'رفع ملف Excel',
                    ),
                    const Spacer(),
                    FloatingActionButton.small(
                      heroTag: 'add_extra',
                      onPressed: () => _showAddExtraDialog(branchId),
                      child: const Icon(Icons.add),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _buildSearchField(),
              ],
            );
          }
          return Row(
            children: [
              Text(
                'الإضافات ($filtered)',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              if (filtered != total)
                Text(
                  ' من $total',
                  style: const TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 13,
                  ),
                ),
              const SizedBox(width: 12),
              SizedBox(width: 260, child: _buildSearchField()),
              IconButton(
                icon: const Icon(Icons.download),
                onPressed: _downloadExtrasTemplate,
                tooltip: 'تحميل قالب Excel',
              ),
              IconButton(
                icon: const Icon(Icons.upload_file),
                onPressed: () => _uploadExtrasExcel(branchId),
                tooltip: 'رفع ملف Excel',
              ),
              const Spacer(),
              FloatingActionButton.small(
                heroTag: 'add_extra',
                onPressed: () => _showAddExtraDialog(branchId),
                child: const Icon(Icons.add),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSearchField() {
    return TextField(
      controller: _searchController,
      decoration: InputDecoration(
        hintText: 'بحث...',
        prefixIcon: const Icon(Icons.search, size: 20),
        suffixIcon: _searchFilter.isNotEmpty
            ? IconButton(
                icon: const Icon(Icons.clear, size: 18),
                onPressed: () {
                  _searchController.clear();
                  setState(() => _searchFilter = '');
                },
              )
            : null,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        isDense: true,
      ),
      onChanged: (v) => setState(() => _searchFilter = v),
    );
  }

  Widget _buildTable(List<GlobalExtra> extras, String branchId) {
    return IntrinsicWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildTableHeader(),
          ...extras.asMap().entries.map(
            (entry) => _buildRow(entry.key, entry.value, branchId),
          ),
        ],
      ),
    );
  }

  Widget _buildTableHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: AppTheme.primaryColor.withAlpha(20)),
      child: const Row(
        children: [
          SizedBox(
            width: 40,
            child: Text('#', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          Expanded(
            flex: 3,
            child: Text('الاسم', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          Expanded(
            flex: 1,
            child: Text(
              'السعر',
              style: TextStyle(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
          ),
          SizedBox(
            width: 100,
            child: Text(
              'الحالة',
              style: TextStyle(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
          ),
          SizedBox(
            width: 100,
            child: Text(
              'الإجراءات',
              style: TextStyle(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(int index, GlobalExtra extra, String branchId) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: index.isEven ? Colors.grey.withAlpha(8) : null,
        border: Border(bottom: BorderSide(color: Colors.grey.withAlpha(25))),
      ),
      child: Row(
        children: [
          SizedBox(width: 40, child: Text('${index + 1}')),
          Expanded(
            flex: 3,
            child: Text(
              extra.nameAr.isNotEmpty ? extra.nameAr : extra.name,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
          Expanded(
            flex: 1,
            child: Text(
              '${extra.price.toStringAsFixed(0)} ج.م',
              textAlign: TextAlign.center,
            ),
          ),
          SizedBox(
            width: 100,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: extra.isActive
                      ? Colors.green.withAlpha(20)
                      : Colors.red.withAlpha(20),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  extra.isActive ? 'نشط' : 'غير نشط',
                  style: TextStyle(
                    color: extra.isActive ? Colors.green : Colors.red,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 100,
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!extra.isActive)
                    IconButton(
                      icon: const Icon(
                        Icons.restore,
                        size: 18,
                        color: AppTheme.successColor,
                      ),
                      onPressed: () => _reactivateExtra(extra, branchId),
                      tooltip: 'إعادة تفعيل',
                    ),
                  IconButton(
                    icon: const Icon(
                      Icons.edit,
                      size: 18,
                      color: AppTheme.accentColor,
                    ),
                    onPressed: () => _showEditExtraDialog(extra, branchId),
                    tooltip: 'تعديل',
                  ),
                  if (extra.isActive)
                    IconButton(
                      icon: const Icon(
                        Icons.delete,
                        size: 18,
                        color: AppTheme.errorColor,
                      ),
                      onPressed: () => _deleteExtra(extra.id, branchId),
                      tooltip: 'حذف',
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showAddExtraDialog(String branchId) {
    final nameArCtrl = TextEditingController();
    final priceCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إضافة جديدة'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameArCtrl,
              decoration: const InputDecoration(
                labelText: 'الاسم *',
                hintText: 'مثال: جبنة إضافية',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: priceCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'السعر *',
                prefixText: 'ج.م ',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () async {
              if (nameArCtrl.text.isEmpty || priceCtrl.text.isEmpty) return;
              final price = double.tryParse(priceCtrl.text) ?? 0;
              final api = context.read<RestaurantApiService>();
              final extrasProvider = context.read<GlobalExtrasProvider>();
              await LocalDataService.saveExtra({
                'nameAr': nameArCtrl.text,
                'name': nameArCtrl.text,
                'price': price,
                'isActive': true,
              });
              if (ctx.mounted) Navigator.pop(ctx);
              await api.createGlobalExtra(
                name: nameArCtrl.text,
                nameAr: nameArCtrl.text,
                price: price,
              );
              if (mounted) {
                extrasProvider.loadExtras();
              }
            },
            child: const Text('إضافة'),
          ),
        ],
      ),
    );
  }

  void _showEditExtraDialog(GlobalExtra extra, String branchId) {
    final nameArCtrl = TextEditingController(
      text: extra.nameAr.isNotEmpty ? extra.nameAr : extra.name,
    );
    final priceCtrl = TextEditingController(
      text: extra.price.toStringAsFixed(0),
    );
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تعديل الإضافة'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameArCtrl,
              decoration: const InputDecoration(labelText: 'الاسم'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: priceCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'السعر',
                prefixText: 'ج.م ',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () async {
              final price = double.tryParse(priceCtrl.text) ?? extra.price;
              final api = context.read<RestaurantApiService>();
              final extrasProvider = context.read<GlobalExtrasProvider>();
              await LocalDataService.saveExtra({
                'id': extra.id,
                'nameAr': nameArCtrl.text,
                'name': nameArCtrl.text,
                'price': price,
                'isActive': extra.isActive,
              });
              if (ctx.mounted) Navigator.pop(ctx);
              await api.updateGlobalExtra(
                id: extra.id,
                name: nameArCtrl.text,
                nameAr: nameArCtrl.text,
                price: price,
              );
              if (mounted) {
                extrasProvider.loadExtras();
              }
            },
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
  }

  void _deleteExtra(String id, String branchId) async {
    final api = context.read<RestaurantApiService>();
    final extrasProvider = context.read<GlobalExtrasProvider>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف إضافة'),
        content: const Text('هل أنت متأكد من حذف هذه الإضافة؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      try {
        await LocalDataService.deleteExtra(id);
      } catch (e) {
        Log.w('GlobalExtras', '_deleteExtra failed', e);
      }
      await api.deleteGlobalExtra(id);
      if (mounted) {
        extrasProvider.loadExtras();
      }
    }
  }

  Future<void> _reactivateExtra(GlobalExtra extra, String branchId) async {
    final api = context.read<RestaurantApiService>();
    final extrasProvider = context.read<GlobalExtrasProvider>();
    try {
      await LocalDataService.saveExtra({
        'id': extra.id,
        'nameAr': extra.nameAr,
        'name': extra.name,
        'price': extra.price,
        'isActive': true,
      });
      await api.updateGlobalExtra(id: extra.id, isActive: true);
      if (mounted) {
        extrasProvider.loadExtras();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('فشل الإعادة: $e'),
            backgroundColor: AppTheme.errorColor,
          ),
        );
      }
    }
  }

  Future<void> _uploadExtrasExcel(String branchId) async {
    try {
      final api = context.read<RestaurantApiService>();
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx', 'xls'],
        withData: true,
      );
      if (result == null) return;
      final bytes = result.files.first.bytes;
      if (bytes == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('فشل قراءة الملف'),
              backgroundColor: AppTheme.errorColor,
            ),
          );
        }
        return;
      }

      int saved = 0;
      int skipped = 0;
      final errors = <String>[];
      try {
        // Decode the workbook — wrap separately so decode errors are distinct
        Excel wb;
        try {
          wb = Excel.decodeBytes(bytes);
        } catch (e) {
          throw Exception('تعذّر فتح الملف — تأكد أنه ملف Excel صحيح (.xlsx)');
        }

        // Get first sheet via wb.tables (stable API across excel versions)
        Sheet? sheet;
        for (final key in wb.tables.keys) {
          final s = wb.tables[key];
          if (s != null && s.rows.isNotEmpty) {
            sheet = s;
            break;
          }
        }
        if (sheet == null || sheet.rows.length < 2) {
          throw Exception('الملف فارغ أو لا يحتوي على بيانات');
        }

        // Build header map directly — no type-dispatch, pure toString()
        final headers = <String, int>{};
        final headerRow = sheet.rows[0];
        for (int i = 0; i < headerRow.length; i++) {
          try {
            final cell = headerRow[i];
            if (cell == null) continue;
            final v = cell.value;
            if (v == null) continue;
            // Extract text: try .text on value (TextSpan), else toString()
            String key;
            if (v is TextCellValue) {
              key = v.value.text ?? '';
            } else if (v is IntCellValue) {
              key = v.value.toString();
            } else if (v is DoubleCellValue) {
              key = v.value.toString();
            } else {
              key = v.toString();
            }
            key = key.trim();
            if (key.isNotEmpty) headers[key.toLowerCase()] = i;
          } catch (e) {
            Log.w('GlobalExtras', '_uploadExtrasExcel failed', e);
          }
        }

        if (!headers.containsKey('namear') && !headers.containsKey('name')) {
          throw Exception(
            'عمود الاسم غير موجود\n'
            'الأعمدة الموجودة: ${headers.keys.join(", ")}\n'
            'المطلوب: nameAr أو name',
          );
        }

        final nameArCol = headers['namear'];
        final nameEnCol = headers['name'];
        final priceCol = headers['price'];

        for (int i = 1; i < sheet.rows.length; i++) {
          try {
            final row = sheet.rows[i];
            if (row.isEmpty) {
              skipped++;
              continue;
            }

            // Safe text extraction per cell — no ! anywhere
            String readText(int? idx) {
              if (idx == null || idx >= row.length) return '';
              final cell = row[idx];
              if (cell == null) return '';
              final v = cell.value;
              if (v == null) return '';
              if (v is TextCellValue) return v.value.text ?? '';
              if (v is IntCellValue) return v.value.toString();
              if (v is DoubleCellValue) return v.value.toString();
              return v.toString().trim();
            }

            double readPrice(int? idx) {
              if (idx == null || idx >= row.length) return 0.0;
              final cell = row[idx];
              if (cell == null) return 0.0;
              final v = cell.value;
              if (v == null) return 0.0;
              try {
                if (v is DoubleCellValue) return v.value;
                if (v is IntCellValue) return v.value.toDouble();
              } catch (e) {
                Log.w('GlobalExtras', 'readPrice failed', e);
              }
              return double.tryParse(v.toString()) ?? 0.0;
            }

            final nameAr = readText(nameArCol);
            final nameEn = readText(nameEnCol);
            final display = nameAr.isNotEmpty ? nameAr : nameEn;
            if (display.isEmpty) {
              skipped++;
              continue;
            }

            await api.createGlobalExtra(
              name: nameEn.isNotEmpty ? nameEn : display,
              nameAr: nameAr.isNotEmpty ? nameAr : display,
              price: readPrice(priceCol),
            );
            saved++;
          } catch (rowErr) {
            skipped++;
          }
        }
      } catch (e) {
        errors.add('$e');
      }

      if (!mounted) return;
      context.read<GlobalExtrasProvider>().loadExtras();
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('تم إضافة $saved إضافة'),
          content: errors.isEmpty
              ? Text(
                  'تمت إضافة $saved إضافة بنجاح.'
                  '${skipped > 0 ? "\n(تم تخطي $skipped سطر فارغ)" : ""}',
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (saved > 0) Text('تم إضافة $saved إضافة.'),
                    const SizedBox(height: 8),
                    ...errors.map(
                      (e) => Text('• $e', style: const TextStyle(fontSize: 13)),
                    ),
                  ],
                ),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('حسناً'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('خطأ في رفع الملف: $e'),
            backgroundColor: AppTheme.errorColor,
          ),
        );
      }
    }
  }

  Future<void> _downloadExtrasTemplate() async {
    try {
      final wb = Excel.createExcel();
      final sheet = wb['Sheet1'];
      // Fixed column names — import reads these exact headers (case-insensitive)
      sheet.appendRow([
        TextCellValue('nameAr'),
        TextCellValue('name'),
        TextCellValue('price'),
      ]);
      sheet.appendRow([
        TextCellValue('جبنة إضافية'),
        TextCellValue('Extra Cheese'),
        const DoubleCellValue(5.0),
      ]);
      sheet.appendRow([
        TextCellValue('صوص حار'),
        TextCellValue('Hot Sauce'),
        const DoubleCellValue(3.0),
      ]);
      sheet.appendRow([
        TextCellValue('بصل مقلي'),
        TextCellValue('Fried Onion'),
        const DoubleCellValue(2.0),
      ]);
      final encoded = wb.encode();
      if (encoded == null) throw Exception('فشل إنشاء الملف');
      final dir = _getDownloadsDir();
      final file = File('${dir.path}/extras_template.xlsx');
      await file.writeAsBytes(encoded);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('تم حفظ القالب: ${file.path}')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('خطأ: $e'),
            backgroundColor: AppTheme.errorColor,
          ),
        );
      }
    }
  }

  Directory _getDownloadsDir() {
    if (Platform.isWindows) {
      final home = Platform.environment['USERPROFILE'] ?? '';
      return Directory('$home\\Downloads');
    }
    final home = Platform.environment['HOME'] ?? '';
    return Directory('$home/Downloads');
  }
}

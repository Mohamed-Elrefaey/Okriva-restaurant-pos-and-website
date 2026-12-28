import 'dart:io' show Directory, File, Platform;
import 'package:excel/excel.dart' hide Border;
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';
import 'package:quickserve_shared/widgets/branch_aware_state.dart';
import '../../services/restaurant_api_service.dart';
import 'widgets/categories_table.dart';
import 'package:quickserve_shared/utils/log.dart';

class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key});
  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen>
    with BranchAwareState<CategoriesScreen> {
  final _searchController = TextEditingController();
  String _searchFilter = '';
  int _sortColumn = 0;
  bool _sortAscending = true;
  bool _showInactive = false;

  @override
  bool get reloadOnFirstAttach => true;

  @override
  void onBranchChanged(String branchId) =>
      context.read<ProductsProvider>().loadData();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Category> _filterAndSort(
    List<Category> categories,
    Map<String, int> counts,
  ) {
    var filtered = categories.where((c) {
      if (!_showInactive && !c.isActive) return false;
      if (_searchFilter.isNotEmpty) {
        final q = _searchFilter.toLowerCase();
        return c.name.toLowerCase().contains(q) || c.nameAr.contains(q);
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      int result;
      switch (_sortColumn) {
        case 1:
          result = a.nameAr.compareTo(b.nameAr);
          break;
        case 2:
          result = a.name.compareTo(b.name);
          break;
        case 3:
          result = (counts[a.id] ?? 0).compareTo(counts[b.id] ?? 0);
          break;
        case 4:
          result = a.orderIndex.compareTo(b.orderIndex);
          break;
        case 5:
          result = (a.isActive ? 1 : 0).compareTo(b.isActive ? 1 : 0);
          break;
        default:
          result = a.orderIndex.compareTo(b.orderIndex);
      }
      return _sortAscending ? result : -result;
    });

    return filtered;
  }

  Future<void> _handleReorder(
    List<Category> cats,
    int oldIndex,
    int newIndex,
    ProductsProvider provider,
  ) async {
    final reordered = List<Category>.from(cats);
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(newIndex, moved);
    final orderedIds = reordered.map((c) => c.id).toList();
    try {
      await context.read<RestaurantApiService>().reorderCategories(orderedIds);
      await provider.loadData();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('فشل حفظ الترتيب: $e'),
            backgroundColor: AppTheme.errorColor,
          ),
        );
      }
      await provider.loadData();
    }
  }

  Map<String, int> _buildProductCounts(ProductsProvider provider) {
    final counts = <String, int>{};
    for (final p in provider.products) {
      counts[p.categoryId] = (counts[p.categoryId] ?? 0) + 1;
    }
    return counts;
  }

  @override
  Widget build(BuildContext context) {
    return BranchAwareScaffold(
      bodyBuilder: (branchId) => _buildContent(branchId),
    );
  }

  Widget _buildContent(String branchId) {
    return Consumer<ProductsProvider>(
      builder: (context, provider, _) {
        if (provider.isLoading) {
          return const Center(child: CircularProgressIndicator());
        }
        final counts = _buildProductCounts(provider);
        final cats = _filterAndSort(provider.categories, counts);
        // Dragging reassigns displayOrder 0..N-1 to exactly the categories shown,
        // so it's only safe when the visible list is the full, unfiltered set in
        // its natural order (column 0 is the default/unclickable order sort).
        final canReorder =
            _searchFilter.isEmpty &&
            (_sortColumn == 0 || _sortColumn == 4) &&
            _sortAscending;

        return Column(
          children: [
            _buildToolbar(
              context,
              provider.categories.length,
              cats.length,
              provider,
              branchId,
            ),
            if (cats.isNotEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                color: AppTheme.primaryColor.withAlpha(10),
                child: Text(
                  canReorder
                      ? '💡 اسحب ⠿ لأعلى/أسفل لتغيير ترتيب عرض الفئات'
                      : 'امسح البحث واستخدم الترتيب الافتراضي لتتمكن من السحب لإعادة الترتيب',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
            const Divider(height: 1),
            Expanded(
              child: cats.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.category,
                            size: 64,
                            color: AppTheme.textSecondary.withAlpha(100),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            _searchFilter.isNotEmpty
                                ? 'لا توجد تصنيفات مطابقة'
                                : 'لا توجد تصنيفات',
                            style: const TextStyle(
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: () => provider.loadData(),
                      child: CategoriesTable(
                        categories: cats,
                        productCounts: counts,
                        sortColumn: _sortColumn,
                        sortAscending: _sortAscending,
                        reorderEnabled: canReorder,
                        onReorder: (oldIndex, newIndex) =>
                            _handleReorder(cats, oldIndex, newIndex, provider),
                        onSort: (col, asc) {
                          setState(() {
                            if (_sortColumn == col) {
                              _sortAscending = !_sortAscending;
                            } else {
                              _sortColumn = col;
                              _sortAscending = asc;
                            }
                          });
                        },
                        onEdit: (cat) => _showCategoryDialog(
                          context,
                          category: cat,
                          branchId: branchId,
                        ),
                        onDelete: (cat) =>
                            _confirmDelete(context, cat, provider, branchId),
                      ),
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
    ProductsProvider provider,
    String branchId,
  ) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.black12)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 700) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'التصنيفات ($filtered)',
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
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.download, size: 20),
                      onPressed: _downloadTemplate,
                      tooltip: 'تصدير التصنيفات (Excel)',
                    ),
                    IconButton(
                      icon: const Icon(Icons.upload_file, size: 20),
                      onPressed: () => _uploadExcelFile(),
                      tooltip: 'رفع ملف Excel',
                    ),
                    FloatingActionButton.small(
                      heroTag: 'add_category',
                      onPressed: () =>
                          _showCategoryDialog(context, branchId: branchId),
                      child: const Icon(Icons.add),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: _buildSearchField()),
                    const SizedBox(width: 8),
                    FilterChip(
                      label: const Text(
                        'غير النشطة',
                        style: TextStyle(fontSize: 12),
                      ),
                      selected: _showInactive,
                      onSelected: (v) => setState(() => _showInactive = v),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ],
            );
          }
          return Row(
            children: [
              Text(
                'التصنيفات ($filtered)',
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
              const SizedBox(width: 8),
              FilterChip(
                label: const Text('غير النشطة', style: TextStyle(fontSize: 12)),
                selected: _showInactive,
                onSelected: (v) => setState(() => _showInactive = v),
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                icon: const Icon(Icons.download),
                onPressed: _downloadTemplate,
                tooltip: 'تصدير التصنيفات (Excel)',
              ),
              IconButton(
                icon: const Icon(Icons.upload_file),
                onPressed: () => _uploadExcelFile(),
                tooltip: 'رفع ملف Excel',
              ),
              const Spacer(),
              FloatingActionButton.small(
                heroTag: 'add_category',
                onPressed: () =>
                    _showCategoryDialog(context, branchId: branchId),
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

  Future<void> _uploadExcelFile() async {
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
        Excel wb;
        try {
          wb = Excel.decodeBytes(bytes);
        } catch (e) {
          throw Exception('تعذّر فتح الملف — تأكد أنه ملف Excel صحيح (.xlsx)');
        }

        Sheet? sheet;
        for (final k in wb.tables.keys) {
          final s = wb.tables[k];
          if (s != null && s.rows.isNotEmpty) {
            sheet = s;
            break;
          }
        }
        if (sheet == null || sheet.rows.length < 2) {
          throw Exception('الملف فارغ أو لا يحتوي على بيانات');
        }

        // Build header map using direct text extraction (no CellValue type dispatch)
        final headers = <String, int>{};
        final hrow = sheet.rows[0];
        for (int i = 0; i < hrow.length; i++) {
          try {
            final v = hrow[i]?.value;
            if (v == null) continue;
            String k;
            try {
              k = ((v as dynamic).text as String? ?? '').trim();
            } catch (_) {
              k = v.toString().trim();
            }
            if (k.isNotEmpty) headers[k.toLowerCase()] = i;
          } catch (e) {
            Log.w('Categories', '_uploadExcelFile failed', e);
          }
        }

        final nameArCol = headers['namear'];
        final nameEnCol = headers['name'];
        if (nameArCol == null && nameEnCol == null) {
          throw Exception(
            'عمود الاسم غير موجود\nالموجود: ${headers.keys.join(", ")}\nالمطلوب: nameAr أو name',
          );
        }

        for (int i = 1; i < sheet.rows.length; i++) {
          try {
            final row = sheet.rows[i];
            if (row.isEmpty) {
              skipped++;
              continue;
            }
            String rt(int? idx) {
              if (idx == null || idx >= row.length) return '';
              final v = row[idx]?.value;
              if (v == null) return '';
              try {
                return ((v as dynamic).text as String? ?? '').trim();
              } catch (_) {
                return v.toString().trim();
              }
            }

            final nameAr = rt(nameArCol);
            final nameEn = rt(nameEnCol);
            final display = nameAr.isNotEmpty ? nameAr : nameEn;
            if (display.isEmpty) {
              skipped++;
              continue;
            }

            await api.createCategory({
              'nameAr': nameAr.isNotEmpty ? nameAr : display,
              'name': nameEn.isNotEmpty ? nameEn : display,
            });
            saved++;
          } catch (_) {
            skipped++;
          }
        }
      } catch (e) {
        errors.add('$e');
      }

      if (!mounted) return;
      await context.read<ProductsProvider>().loadData();
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('تم إضافة $saved أقسام'),
          content: errors.isEmpty
              ? Text(
                  'تمت إضافة $saved أقسام بنجاح.'
                  '${skipped > 0 ? "\n(تم تخطي $skipped سطر فارغ)" : ""}',
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (saved > 0) Text('تم إضافة $saved أقسام.'),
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

  /// Exports the actual categories currently loaded (not a fixed sample)
  /// into the same importable Excel layout. Falls back to a sample template
  /// only when there are no categories yet.
  Future<void> _downloadTemplate() async {
    try {
      final categories = context.read<ProductsProvider>().categories.toList()
        ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));

      final wb = Excel.createExcel();
      final sheet = wb['Sheet1'];
      // Fixed column names — import reads these exact headers (case-insensitive)
      sheet.appendRow([
        TextCellValue('nameAr'),
        TextCellValue('name'),
        TextCellValue('orderIndex'),
      ]);

      if (categories.isEmpty) {
        sheet.appendRow([
          TextCellValue('مشروبات'),
          TextCellValue('Drinks'),
          const IntCellValue(1),
        ]);
        sheet.appendRow([
          TextCellValue('وجبات رئيسية'),
          TextCellValue('Main Dishes'),
          const IntCellValue(2),
        ]);
        sheet.appendRow([
          TextCellValue('مقبلات'),
          TextCellValue('Appetizers'),
          const IntCellValue(3),
        ]);
      } else {
        for (final c in categories) {
          sheet.appendRow([
            TextCellValue(c.nameAr),
            TextCellValue(c.name),
            IntCellValue(c.orderIndex),
          ]);
        }
      }

      final encoded = wb.encode();
      if (encoded == null) throw Exception('فشل إنشاء الملف');
      final dir = _getDownloadsDir();
      final file = File('${dir.path}/categories_export.xlsx');
      await file.writeAsBytes(encoded);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('تم تصدير ${categories.length} تصنيف: ${file.path}'),
          ),
        );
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

  void _showCategoryDialog(
    BuildContext context, {
    Category? category,
    required String branchId,
  }) {
    final nameController = TextEditingController(text: category?.name ?? '');
    final nameArController = TextEditingController(
      text: category?.nameAr ?? '',
    );
    final detailsController = TextEditingController(
      text: category?.details ?? '',
    );
    final imageController = TextEditingController(
      text: category?.imageUrl ?? '',
    );
    final orderController = TextEditingController(
      text: category?.orderIndex.toString() ?? '',
    );
    bool isActive = category?.isActive ?? true;
    bool isUploadingImage = false;
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(category != null ? 'تعديل التصنيف' : 'إضافة تصنيف جديد'),
          content: Form(
            key: formKey,
            child: SizedBox(
              width: 400,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        labelText: 'الاسم (إنجليزي)',
                      ),
                      validator: (v) =>
                          v == null || v.trim().isEmpty ? 'مطلوب' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: nameArController,
                      decoration: const InputDecoration(
                        labelText: 'الاسم (عربي)',
                      ),
                      validator: (v) =>
                          v == null || v.trim().isEmpty ? 'مطلوب' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: detailsController,
                      decoration: const InputDecoration(
                        labelText: 'تفاصيل عن القسم',
                        hintText:
                            'مثال: جميع الأطباق تقدم ساخنة، يضاف 10 جنيه رسوم تغليف',
                        helperText:
                            'هذه التفاصيل ستظهر للعميل عند اختيار هذا القسم',
                        border: OutlineInputBorder(),
                      ),
                      maxLines: 3,
                      maxLength: 500,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: imageController,
                      readOnly: true,
                      decoration: InputDecoration(
                        labelText: 'صورة التصنيف',
                        hintText: 'تُستخدم تلقائياً للمنتجات بدون صورة',
                        suffixIcon: isUploadingImage
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              )
                            : IconButton(
                                tooltip: 'اختيار ورفع صورة',
                                icon: const Icon(Icons.upload_file),
                                onPressed: () async {
                                  // Read the service before any await, so we
                                  // never touch BuildContext across an async gap.
                                  final api = context
                                      .read<RestaurantApiService>();
                                  final picked = await FilePicker.pickFiles(
                                    type: FileType.image,
                                    withData: true,
                                  );
                                  if (picked == null || picked.files.isEmpty) {
                                    return;
                                  }
                                  final file = picked.files.first;
                                  final bytes =
                                      file.bytes ??
                                      (file.path != null
                                          ? await File(file.path!).readAsBytes()
                                          : null);
                                  if (bytes == null) return;
                                  setDialogState(() => isUploadingImage = true);
                                  try {
                                    final url = await api.uploadCatalogImage(
                                      bytes,
                                      file.name,
                                    );
                                    setDialogState(() {
                                      imageController.text = url;
                                      isUploadingImage = false;
                                    });
                                  } catch (e) {
                                    setDialogState(
                                      () => isUploadingImage = false,
                                    );
                                    if (ctx.mounted) {
                                      ScaffoldMessenger.of(ctx).showSnackBar(
                                        SnackBar(
                                          content: Text('فشل رفع الصورة: $e'),
                                          backgroundColor: AppTheme.errorColor,
                                        ),
                                      );
                                    }
                                  }
                                },
                              ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: orderController,
                      decoration: const InputDecoration(
                        labelText: 'ترتيب العرض',
                      ),
                      keyboardType: TextInputType.number,
                    ),
                    const SizedBox(height: 12),
                    CheckboxListTile(
                      title: const Text('نشط'),
                      value: isActive,
                      onChanged: (v) =>
                          setDialogState(() => isActive = v ?? true),
                      controlAffinity: ListTileControlAffinity.leading,
                      dense: true,
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                final data = {
                  if (category != null) 'id': category.id,
                  'name': nameController.text.trim(),
                  'nameAr': nameArController.text.trim(),
                  'imageUrl': imageController.text.trim().isEmpty
                      ? null
                      : imageController.text.trim(),
                  'orderIndex': int.tryParse(orderController.text) ?? 0,
                  'isActive': isActive,
                };
                try {
                  final api = context.read<RestaurantApiService>();
                  if (category != null) {
                    await api.updateCategory(category.id, data);
                  } else {
                    await api.createCategory(data);
                  }
                  if (ctx.mounted) {
                    context.read<ProductsProvider>().loadData();
                    Navigator.pop(ctx);
                  }
                } catch (e) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(
                        content: Text('فشل الحفظ: $e'),
                        backgroundColor: AppTheme.errorColor,
                      ),
                    );
                  }
                }
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDelete(
    BuildContext context,
    Category category,
    ProductsProvider provider,
    String branchId,
  ) {
    final productCount = provider.products
        .where((p) => p.categoryId == category.id)
        .length;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.delete_forever, color: AppTheme.errorColor, size: 22),
            SizedBox(width: 8),
            Text('تأكيد الحذف النهائي'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('هل أنت متأكد من حذف التصنيف "${category.nameAr}"؟'),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.errorColor.withAlpha(15),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.errorColor.withAlpha(60)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.warning_amber,
                        color: AppTheme.errorColor,
                        size: 18,
                      ),
                      SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'هذا الإجراء لا يمكن التراجع عنه',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (productCount > 0) ...[
                    Text(
                      'سيتم حذف $productCount منتج مرتبط بهذا التصنيف نهائياً.',
                      style: const TextStyle(fontSize: 13),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'سجلات الطلبات الحالية لن تتأثر.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ] else
                    const Text(
                      'لا توجد منتجات مرتبطة بهذا التصنيف.',
                      style: TextStyle(fontSize: 13),
                    ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          ElevatedButton.icon(
            icon: const Icon(Icons.delete_forever, size: 18),
            label: Text(
              productCount > 0
                  ? 'حذف التصنيف و$productCount منتج'
                  : 'حذف التصنيف',
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.errorColor,
            ),
            onPressed: () async {
              try {
                await context.read<RestaurantApiService>().deleteCategory(
                  category.id,
                );
                if (ctx.mounted) {
                  provider.loadData();
                  Navigator.pop(ctx);
                }
              } catch (e) {
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    SnackBar(
                      content: Text('فشل الحذف: $e'),
                      backgroundColor: AppTheme.errorColor,
                    ),
                  );
                }
              }
            },
          ),
        ],
      ),
    );
  }
}

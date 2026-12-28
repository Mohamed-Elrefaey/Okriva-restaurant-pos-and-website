import 'dart:io' show File, Directory, Platform;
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
import 'product_form_screen.dart';
import 'widgets/category_products_section.dart';
import 'package:quickserve_shared/utils/log.dart';

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key});
  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen>
    with BranchAwareState<ProductsScreen> {
  final _searchController = TextEditingController();
  String _searchFilter = '';
  String? _categoryFilter;
  bool _showInactive = false;
  final Map<String, bool> _expandedCategories = {};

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

  bool _isCategoryExpanded(String categoryId) {
    return _expandedCategories[categoryId] ?? (_categoryFilter != null);
  }

  void _toggleCategory(String categoryId) {
    setState(() {
      _expandedCategories[categoryId] = !_isCategoryExpanded(categoryId);
    });
  }

  List<Product> _filteredProducts(List<Product> products) {
    return products.where((p) {
      if (!_showInactive && !p.isActive) return false;
      if (_categoryFilter != null && p.categoryId != _categoryFilter) {
        return false;
      }
      if (_searchFilter.isNotEmpty) {
        final q = _searchFilter.toLowerCase();
        if (!p.name.toLowerCase().contains(q) && !p.nameAr.contains(q)) {
          return false;
        }
      }
      return true;
    }).toList();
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

        final filtered = _filteredProducts(provider.products);
        final grouped = <String, List<Product>>{};
        for (final p in filtered) {
          grouped.putIfAbsent(p.categoryId, () => []).add(p);
        }

        final sortedCategories =
            provider.categories
                .where(
                  (c) => grouped.containsKey(c.id) || _categoryFilter != null,
                )
                .toList()
              ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));

        return Column(
          children: [
            _buildToolbar(
              context,
              provider.products.length,
              filtered.length,
              provider,
              branchId,
            ),
            const Divider(height: 1),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.inventory_2,
                            size: 64,
                            color: AppTheme.textSecondary.withAlpha(100),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            _searchFilter.isNotEmpty
                                ? 'لا توجد منتجات مطابقة'
                                : 'لا توجد منتجات',
                            style: const TextStyle(
                              color: AppTheme.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          ElevatedButton.icon(
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('إضافة منتج جديد'),
                            onPressed: () =>
                                _openForm(context, branchId: branchId),
                          ),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: () => provider.loadData(),
                      child: ListView.builder(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        itemCount: sortedCategories.length,
                        itemBuilder: (context, index) {
                          final cat = sortedCategories[index];
                          final catProducts = grouped[cat.id] ?? [];
                          if (catProducts.isEmpty && _categoryFilter == null) {
                            return const SizedBox.shrink();
                          }
                          return CategoryProductsSection(
                            category: cat,
                            products: catProducts,
                            isExpanded: _isCategoryExpanded(cat.id),
                            onToggle: (v) => _toggleCategory(cat.id),
                            onEdit: (product) => _openForm(
                              context,
                              product: product,
                              branchId: branchId,
                            ),
                            onDelete: (product) =>
                                _confirmDelete(context, product, branchId),
                            onForceDelete: (product) =>
                                _confirmForceDelete(context, product, branchId),
                            onReactivate: (product) =>
                                _reactivateProduct(context, product, branchId),
                            onAddProduct: () => _openForm(
                              context,
                              preSelectedCategoryId: cat.id,
                              branchId: branchId,
                            ),
                          );
                        },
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
          if (constraints.maxWidth < 800) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'المنتجات ($filtered)',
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
                      onPressed: _downloadTemplate,
                      tooltip: 'تصدير المنتجات (Excel)',
                    ),
                    IconButton(
                      icon: const Icon(Icons.upload_file, size: 20),
                      onPressed: () => _uploadExcelFile(branchId, provider),
                      tooltip: 'رفع ملف Excel',
                    ),
                    const Spacer(),
                    FloatingActionButton.small(
                      heroTag: 'add_product',
                      onPressed: () => _openForm(context, branchId: branchId),
                      child: const Icon(Icons.add),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: _buildSearchField()),
                    const SizedBox(width: 8),
                    Expanded(child: _buildCategoryDropdown(provider)),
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
                'المنتجات ($filtered)',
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
              SizedBox(width: 300, child: _buildCategoryDropdown(provider)),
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
                tooltip: 'تصدير المنتجات (Excel)',
              ),
              IconButton(
                icon: const Icon(Icons.upload_file),
                onPressed: () => _uploadExcelFile(branchId, provider),
                tooltip: 'رفع ملف Excel',
              ),
              const Spacer(),
              FloatingActionButton.small(
                heroTag: 'add_product',
                onPressed: () => _openForm(context, branchId: branchId),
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
        hintText: 'بحث عن منتج...',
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

  Widget _buildCategoryDropdown(ProductsProvider provider) {
    return DropdownButtonFormField<String>(
      initialValue: _categoryFilter,
      decoration: const InputDecoration(
        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        border: OutlineInputBorder(),
        isDense: true,
        labelText: 'القسم',
      ),
      items: [
        const DropdownMenuItem(value: null, child: Text('جميع الأقسام')),
        ...provider.categories.map(
          (c) => DropdownMenuItem(
            value: c.id,
            child: Text(c.nameAr, overflow: TextOverflow.ellipsis),
          ),
        ),
      ],
      onChanged: (v) => setState(() => _categoryFilter = v),
    );
  }

  void _openForm(
    BuildContext context, {
    Product? product,
    String? preSelectedCategoryId,
    required String branchId,
  }) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProductFormScreen(
          product: product,
          preSelectedCategoryId: preSelectedCategoryId,
          branchId: branchId,
        ),
      ),
    );
  }

  void _confirmDelete(BuildContext context, Product product, String branchId) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد الحذف'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('هل أنت متأكد من حذف المنتج "${product.nameAr}"؟'),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.orange.withAlpha(25),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Row(
                children: [
                  Icon(Icons.info_outline, color: Colors.orange, size: 16),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'سيتم حذف المنتج من قاعدة البيانات المحلية.',
                      style: TextStyle(fontSize: 12, color: Colors.orange),
                    ),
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
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.errorColor,
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                await context.read<RestaurantApiService>().deleteProduct(
                  product.id,
                );
                if (!context.mounted) return;
                await context.read<ProductsProvider>().loadData();
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('فشل حذف المنتج: ${e.toString()}'),
                      backgroundColor: AppTheme.errorColor,
                    ),
                  );
                }
              }
            },
            child: const Text('حذف'),
          ),
        ],
      ),
    );
  }

  void _confirmForceDelete(
    BuildContext context,
    Product product,
    String branchId,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف نهائي'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('هل أنت متأكد من الحذف النهائي للمنتج "${product.nameAr}"؟'),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.red.withAlpha(25),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Row(
                children: [
                  Icon(Icons.warning, color: Colors.red, size: 16),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'سيتم حذف المنتج بشكل نهائي ولا يمكن التراجع عن هذا الإجراء.',
                      style: TextStyle(fontSize: 12, color: Colors.red),
                    ),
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
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.errorColor,
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                await context.read<RestaurantApiService>().deleteProduct(
                  product.id,
                );
                if (!context.mounted) return;
                await context.read<ProductsProvider>().loadData();
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('فشل الحذف النهائي: ${e.toString()}'),
                      backgroundColor: AppTheme.errorColor,
                    ),
                  );
                }
              }
            },
            child: const Text('حذف نهائي'),
          ),
        ],
      ),
    );
  }

  Future<void> _reactivateProduct(
    BuildContext context,
    Product product,
    String branchId,
  ) async {
    try {
      await context.read<RestaurantApiService>().updateProduct(product.id, {
        'isActive': true,
        'isAvailable': product.isAvailable,
      });
      if (!context.mounted) return;
      await context.read<ProductsProvider>().loadData();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('فشل إعادة التفعيل: ${e.toString()}'),
            backgroundColor: AppTheme.errorColor,
          ),
        );
      }
    }
  }

  Future<void> _uploadExcelFile(
    String branchId,
    ProductsProvider provider,
  ) async {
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

      // Build category lookup map: lowercase name/nameAr → id
      final catMap = <String, String>{};
      for (final c in provider.categories) {
        catMap[c.nameAr.toLowerCase()] = c.id;
        if (c.name.isNotEmpty) catMap[c.name.toLowerCase()] = c.id;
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
            Log.w('Products', '_uploadExcelFile failed', e);
          }
        }

        final nameArCol = headers['namear'];
        final nameEnCol = headers['name'];
        final categoryCol = headers['category'];
        final priceCol = headers['price'];
        final descCol = headers['description'];
        final activeCol = headers['isactive'];

        if (nameArCol == null && nameEnCol == null) {
          throw Exception(
            'عمود الاسم غير موجود\nالموجود: ${headers.keys.join(", ")}\nالمطلوب: nameAr أو name',
          );
        }

        // Helper: safe text and double readers for this sheet's rows
        String rt(List<Data?> row, int? idx) {
          if (idx == null || idx >= row.length) return '';
          final v = row[idx]?.value;
          if (v == null) return '';
          try {
            return ((v as dynamic).text as String? ?? '').trim();
          } catch (_) {
            return v.toString().trim();
          }
        }

        double rd(List<Data?> row, int? idx) {
          if (idx == null || idx >= row.length) return 0.0;
          final v = row[idx]?.value;
          if (v == null) return 0.0;
          try {
            if (v is DoubleCellValue) return v.value;
            if (v is IntCellValue) return v.value.toDouble();
          } catch (e) {
            Log.w('Products', 'rd failed', e);
          }
          return double.tryParse(v.toString()) ?? 0.0;
        }

        for (int i = 1; i < sheet.rows.length; i++) {
          try {
            final row = sheet.rows[i];
            if (row.isEmpty) {
              skipped++;
              continue;
            }

            final nameAr = rt(row, nameArCol);
            final nameEn = rt(row, nameEnCol);
            final display = nameAr.isNotEmpty ? nameAr : nameEn;
            if (display.isEmpty) {
              skipped++;
              continue;
            }

            // Category lookup
            final catSlug = rt(row, categoryCol);
            final catId = catSlug.isNotEmpty
                ? (catMap[catSlug.toLowerCase()] ??
                      (provider.categories.isNotEmpty
                          ? provider.categories.first.id
                          : ''))
                : (provider.categories.isNotEmpty
                      ? provider.categories.first.id
                      : '');

            // Sizes: size1_name/price … size3_name/price
            final sizes = <Map<String, dynamic>>[];
            for (int s = 1; s <= 3; s++) {
              final sName = rt(row, headers['size${s}_name']);
              final sPrice = rd(row, headers['size${s}_price']);
              if (sName.isNotEmpty && sPrice > 0) {
                sizes.add({
                  'id': '${DateTime.now().microsecondsSinceEpoch}_$s',
                  'name': sName,
                  'nameAr': sName,
                  'price': sPrice,
                  'sku': '',
                  'isAvailable': true,
                });
              }
            }
            // Fallback: single price column → standard size
            if (sizes.isEmpty) {
              final price = rd(row, priceCol);
              sizes.add({
                'id': '${DateTime.now().microsecondsSinceEpoch}_1',
                'name': 'standard',
                'nameAr': 'قياسي',
                'price': price,
                'sku': '',
                'isAvailable': true,
              });
            }

            // isActive: accept bool/1/0/true/false/yes/no
            bool isActive = true;
            if (activeCol != null) {
              final av = row.length > activeCol ? row[activeCol]?.value : null;
              if (av != null) {
                try {
                  if (av is BoolCellValue) isActive = av.value;
                } catch (e) {
                  Log.w('Products', 'rd failed', e);
                }
                final as_ = av.toString().toLowerCase().trim();
                if (as_ == 'false' ||
                    as_ == '0' ||
                    as_ == 'no' ||
                    as_ == 'لا') {
                  isActive = false;
                }
              }
            }

            final basePrice = (sizes.first['price'] as double?) ?? 0.0;
            final desc = rt(row, descCol);

            await api.createProduct({
              'nameAr': nameAr.isNotEmpty ? nameAr : display,
              'name': nameEn.isNotEmpty ? nameEn : display,
              'categoryId': catId,
              'isActive': isActive,
              'isAvailable': true,
              'price': basePrice,
              if (desc.isNotEmpty) 'description': desc,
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
      await provider.loadData();
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('تم إضافة $saved منتج'),
          content: errors.isEmpty
              ? Text(
                  'تمت إضافة $saved منتج بنجاح.'
                  '${skipped > 0 ? "\n(تم تخطي $skipped سطر فارغ)" : ""}',
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (saved > 0) Text('تم إضافة $saved منتج.'),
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

  /// Exports the actual products currently loaded (not a fixed sample) into
  /// the same importable Excel layout, so the file can be edited and
  /// re-uploaded. Falls back to a sample template only when there are no
  /// products yet.
  Future<void> _downloadTemplate() async {
    try {
      final provider = context.read<ProductsProvider>();
      final products = provider.products;
      // category id → Arabic name, so the export shows readable names.
      final catNameById = {for (final c in provider.categories) c.id: c.nameAr};

      final wb = Excel.createExcel();
      final sheet = wb['Sheet1'];
      // Fixed column names — import reads these exact headers (case-insensitive)
      sheet.appendRow([
        TextCellValue('nameAr'),
        TextCellValue('name'),
        TextCellValue('category'),
        TextCellValue('price'),
        TextCellValue('size1_name'),
        TextCellValue('size1_price'),
        TextCellValue('size2_name'),
        TextCellValue('size2_price'),
        TextCellValue('size3_name'),
        TextCellValue('size3_price'),
        TextCellValue('isActive'),
        TextCellValue('description'),
      ]);

      if (products.isEmpty) {
        // No real data yet — write sample rows as a starting template.
        sheet.appendRow([
          TextCellValue('برجر كلاسيك'),
          TextCellValue('Classic Burger'),
          TextCellValue('برجر'),
          const DoubleCellValue(75.0),
          TextCellValue(''),
          const DoubleCellValue(0),
          TextCellValue(''),
          const DoubleCellValue(0),
          TextCellValue(''),
          const DoubleCellValue(0),
          TextCellValue('true'),
          TextCellValue(''),
        ]);
        sheet.appendRow([
          TextCellValue('بيتزا مرغريتا'),
          TextCellValue('Margherita Pizza'),
          TextCellValue('بيتزا'),
          const DoubleCellValue(0),
          TextCellValue('صغير'),
          const DoubleCellValue(65.0),
          TextCellValue('وسط'),
          const DoubleCellValue(85.0),
          TextCellValue('كبير'),
          const DoubleCellValue(100.0),
          TextCellValue('true'),
          TextCellValue('بيتزا بالجبنة الطازجة'),
        ]);
      } else {
        for (final p in products) {
          final sizes = p.sizes;
          // Only products without sizes carry a single base price.
          final basePrice = sizes.isEmpty ? p.price : 0.0;
          String sName(int i) => i < sizes.length ? sizes[i].nameAr : '';
          double sPrice(int i) => i < sizes.length ? sizes[i].price : 0.0;
          sheet.appendRow([
            TextCellValue(p.nameAr),
            TextCellValue(p.name),
            TextCellValue(catNameById[p.categoryId] ?? ''),
            DoubleCellValue(basePrice),
            TextCellValue(sName(0)),
            DoubleCellValue(sPrice(0)),
            TextCellValue(sName(1)),
            DoubleCellValue(sPrice(1)),
            TextCellValue(sName(2)),
            DoubleCellValue(sPrice(2)),
            TextCellValue(p.isActive ? 'true' : 'false'),
            TextCellValue(p.description ?? ''),
          ]);
        }
      }

      final encoded = wb.encode();
      if (encoded == null) throw Exception('فشل إنشاء الملف');
      final dir = _getDownloadsDir();
      final file = File('${dir.path}/products_export.xlsx');
      await file.writeAsBytes(encoded);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('تم تصدير ${products.length} منتج: ${file.path}'),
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
}

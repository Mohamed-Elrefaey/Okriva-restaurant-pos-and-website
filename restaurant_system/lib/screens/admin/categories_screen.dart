import 'dart:convert';
import 'dart:io' show File, Directory, Platform;
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/services/auth_storage.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';
import '../../services/restaurant_api_service.dart';
import 'widgets/categories_table.dart';

class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key});
  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  final _searchController = TextEditingController();
  String _searchFilter = '';
  int _sortColumn = 0;
  bool _sortAscending = true;
  bool _showInactive = false;
  BranchProvider? _branchProvider;
  String? _lastBranchId;

  @override
  void initState() {
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bp = Provider.of<BranchProvider>(context, listen: false);
    if (_branchProvider != bp) {
      _branchProvider?.removeListener(_onBranchChanged);
      _branchProvider = bp;
      _branchProvider!.addListener(_onBranchChanged);
      final initialBranchId = bp.currentBranchId;
      _lastBranchId = initialBranchId;
      if (initialBranchId != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            context.read<ProductsProvider>().loadData(branchId: initialBranchId, forceApi: true);
          }
        });
      }
    }
  }

  void _onBranchChanged() {
    final id = _branchProvider?.currentBranchId;
    if (id == null || id == _lastBranchId) return;
    _lastBranchId = id;
    if (mounted) context.read<ProductsProvider>().loadData(branchId: id, forceApi: true);
  }

  @override
  void dispose() {
    _branchProvider?.removeListener(_onBranchChanged);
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

  Map<String, int> _buildProductCounts(ProductsProvider provider) {
    final counts = <String, int>{};
    for (final p in provider.products) {
      counts[p.categoryId] = (counts[p.categoryId] ?? 0) + 1;
    }
    return counts;
  }

  @override
  Widget build(BuildContext context) {
    return BranchAwareScaffold(bodyBuilder: (branchId) => _buildContent(branchId));
  }

  Widget _buildContent(String branchId) {
    return Consumer<ProductsProvider>(
      builder: (context, provider, _) {
        if (provider.isLoading) {
          return const Center(child: CircularProgressIndicator());
        }
        final counts = _buildProductCounts(provider);
        final cats = _filterAndSort(provider.categories, counts);

        return Column(
          children: [
            _buildToolbar(
              context,
              provider.categories.length,
              cats.length,
              provider,
              branchId,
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
                      onRefresh: () => provider.loadData(branchId: branchId, forceApi: true),
                      child: CategoriesTable(
                        categories: cats,
                        productCounts: counts,
                        sortColumn: _sortColumn,
                        sortAscending: _sortAscending,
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
                        onEdit: (cat) =>
                            _showCategoryDialog(context, category: cat, branchId: branchId),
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
                        style: TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.download, size: 20),
                      onPressed: _downloadTemplate,
                      tooltip: 'تحميل قالب Excel',
                    ),
                    IconButton(
                      icon: const Icon(Icons.upload_file, size: 20),
                      onPressed: () => _uploadExcelFile(branchId),
                      tooltip: 'رفع ملف Excel',
                    ),
                    FloatingActionButton.small(
                      heroTag: 'add_category',
                      onPressed: () => _showCategoryDialog(context, branchId: branchId),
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
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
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
                tooltip: 'تحميل قالب Excel',
              ),
              IconButton(
                icon: const Icon(Icons.upload_file),
                onPressed: () => _uploadExcelFile(branchId),
                tooltip: 'رفع ملف Excel',
              ),
              const Spacer(),
              FloatingActionButton.small(
                heroTag: 'add_category',
                onPressed: () => _showCategoryDialog(context, branchId: branchId),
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

  Future<void> _uploadExcelFile(String branchId) async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx', 'xls'],
        withData: true,
      );

      if (result == null) return;

      final file = result.files.first;
      final bytes = file.bytes;
      if (bytes == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('فشل قراءة الملف'),
            backgroundColor: AppTheme.errorColor,
          ),
        );
        return;
      }

      if (!context.mounted) return;
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('جاري الرفع...'),
          content: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 16),
              Text('يتم رفع الملف وإضافة الأقسام'),
            ],
          ),
        ),
      );

      final token = context.read<RestaurantApiService>().token;
      if (token == null) {
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('⚠️ Token not available'), backgroundColor: Colors.red));
        return;
      }
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('${UrlHelper.getApiUrl()}/branches/$branchId/categories/upload'),
      );
      request.headers['Authorization'] = 'Bearer $token';
      request.files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: file.name),
      );

      final streamed = await request.send();
      final responseBody = await streamed.stream.bytesToString();
      final data = jsonDecode(responseBody);

      if (context.mounted) {
        Navigator.pop(context);
      }

      if (streamed.statusCode == 200 && data['success'] == true) {
        final provider = context.read<ProductsProvider>();
        await provider.loadData(branchId: branchId, forceApi: true);

        if (context.mounted) {
          await showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text('تم إضافة ${data['count']} أقسام'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(data['message'] ?? ''),
                  if (data['errors'] != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      'الأخطاء:',
                      style: TextStyle(color: AppTheme.errorColor),
                    ),
                    ...((data['errors'] as List).map(
                      (e) => Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '• سطر ${e['row']}: ${e['message']}',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    )),
                  ],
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
        }
      } else {
        final errors = data['errors'] as List?;
        if (context.mounted) {
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('خطأ في الرفع'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(data['message'] ?? data['error'] ?? 'فشل رفع الملف'),
                  if (errors != null && errors.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ...errors.map(
                      (e) => Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '• سطر ${e['row']}: ${e['message']}',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('إغلاق'),
                ),
              ],
            ),
          );
        }
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('خطأ في رفع الملف: $e'),
            backgroundColor: AppTheme.errorColor,
          ),
        );
      }
    }
  }

  Future<void> _downloadTemplate() async {
    try {
      final token = context.read<RestaurantApiService>().token;
      if (token == null) {
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('⚠️ Token not available'), backgroundColor: Colors.red));
        return;
      }
      final response = await http.get(
        Uri.parse('${UrlHelper.getApiUrl()}/categories/download-template'),
        headers: {'Authorization': 'Bearer $token'},
      );

      if (response.statusCode == 200) {
        final dir = _getDownloadsDir();
        final file = File('${dir.path}/categories_template.xlsx');
        await file.writeAsBytes(response.bodyBytes);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('تم حفظ القالب في مجلد التحميلات'),
              backgroundColor: AppTheme.successColor,
            ),
          );
        }
      } else {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('فشل تحميل القالب'),
              backgroundColor: AppTheme.errorColor,
            ),
          );
        }
      }
    } catch (e) {
      if (context.mounted) {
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

  void _showCategoryDialog(BuildContext context, {Category? category, required String branchId}) {
    final nameController = TextEditingController(text: category?.name ?? '');
    final nameArController = TextEditingController(
      text: category?.nameAr ?? '',
    );
    final orderController = TextEditingController(
      text: category?.orderIndex.toString() ?? '',
    );
    bool isActive = category?.isActive ?? true;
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
                    controller: orderController,
                    decoration: const InputDecoration(labelText: 'ترتيب العرض'),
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
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                final api = context.read<RestaurantApiService>();
                final data = {
                  'name': nameController.text.trim(),
                  'nameAr': nameArController.text.trim(),
                  'sortOrder': int.tryParse(orderController.text) ?? 0,
                  'isActive': isActive,
                };
                bool success = false;
                try {
                  if (category != null) {
                    await api.updateBranchCategory(branchId, category.id, data);
                  } else {
                    await api.createBranchCategory(branchId, data);
                  }
                  success = true;
                  context.read<ProductsProvider>().loadData(branchId: branchId, forceApi: true);
                } catch (_) {}
                if (ctx.mounted) {
                  Navigator.pop(ctx);
                  if (success) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          category != null
                              ? 'تم تحديث التصنيف'
                              : 'تم إضافة التصنيف',
                        ),
                        backgroundColor: AppTheme.successColor,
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
    final productCount = provider.products.where((p) => p.categoryId == category.id).length;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.delete_forever, color: AppTheme.errorColor, size: 22),
            const SizedBox(width: 8),
            const Text('تأكيد الحذف النهائي'),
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
                  Row(
                    children: [
                      Icon(Icons.warning_amber, color: AppTheme.errorColor, size: 18),
                      const SizedBox(width: 6),
                      const Expanded(
                        child: Text(
                          'هذا الإجراء لا يمكن التراجع عنه',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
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
                    Text(
                      'سجلات الطلبات الحالية لن تتأثر.',
                      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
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
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorColor),
            onPressed: () async {
              final api = context.read<RestaurantApiService>();
              Map<String, dynamic>? result;
              try {
                result = await api.deleteBranchCategory(branchId, category.id);
                provider.loadData(branchId: branchId, forceApi: true);
              } catch (_) {}
              if (ctx.mounted) {
                Navigator.pop(ctx);
                if (result != null) {
                  final count = result['deletedProductsCount'] as int? ?? 0;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        count > 0
                            ? 'تم حذف "${category.nameAr}" و$count منتج نهائياً'
                            : 'تم حذف التصنيف "${category.nameAr}"',
                      ),
                      backgroundColor: AppTheme.successColor,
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

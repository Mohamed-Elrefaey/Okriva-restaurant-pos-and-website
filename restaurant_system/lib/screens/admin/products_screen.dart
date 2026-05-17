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
import 'product_form_screen.dart';
import 'widgets/category_products_section.dart';

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key});
  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  final _searchController = TextEditingController();
  String _searchFilter = '';
  String? _categoryFilter;
  bool _showInactive = false;
  final Map<String, bool> _expandedCategories = {};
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
      if (_categoryFilter != null && p.categoryId != _categoryFilter)
        return false;
      if (_searchFilter.isNotEmpty) {
        final q = _searchFilter.toLowerCase();
        if (!p.name.toLowerCase().contains(q) && !p.nameAr.contains(q))
          return false;
      }
      return true;
    }).toList();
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
                            onPressed: () => _openForm(context, branchId: branchId),
                          ),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: () => provider.loadData(branchId: branchId, forceApi: true),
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
                            onEdit: (product) =>
                                _openForm(context, product: product, branchId: branchId),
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
                        style: TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 13,
                        ),
                      ),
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
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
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
                tooltip: 'تحميل قالب Excel',
              ),
              IconButton(
                icon: const Icon(Icons.upload_file),
                onPressed: () => _uploadExcelFile(branchId),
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
                      'إذا كان المنتج مرتبطاً بطلبات سابقة سيتم تعطيله فقط للحفاظ على سجل الطلبات.',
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
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorColor),
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                final api = context.read<RestaurantApiService>();
                final result = await api.deleteBranchProduct(branchId, product.id);
                if (!context.mounted) return;
                await context.read<ProductsProvider>().loadData(branchId: branchId, forceApi: true);
                final isSoft = result['softDelete'] == true;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      isSoft
                          ? 'تم تعطيل "${product.nameAr}" (مرتبط بطلبات سابقة)'
                          : 'تم حذف "${product.nameAr}" بنجاح',
                    ),
                    backgroundColor: isSoft ? Colors.orange : AppTheme.successColor,
                    action: isSoft
                        ? SnackBarAction(
                            label: 'إظهار غير النشطة',
                            textColor: Colors.white,
                            onPressed: () => setState(() => _showInactive = true),
                          )
                        : null,
                  ),
                );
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

  void _confirmForceDelete(BuildContext context, Product product, String branchId) {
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
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorColor),
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                final api = context.read<RestaurantApiService>();
                await api.forceDeleteBranchProduct(branchId, product.id);
                if (!context.mounted) return;
                await context.read<ProductsProvider>().loadData(branchId: branchId, forceApi: true);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('تم حذف "${product.nameAr}" نهائياً'),
                    backgroundColor: AppTheme.successColor,
                  ),
                );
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
      BuildContext context, Product product, String branchId) async {
    try {
      final api = context.read<RestaurantApiService>();
      await api.reactivateBranchProduct(branchId, product.id);
      if (!context.mounted) return;
      await context.read<ProductsProvider>().loadData(branchId: branchId, forceApi: true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم إعادة تفعيل "${product.nameAr}"'),
          backgroundColor: AppTheme.successColor,
        ),
      );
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
              Text('يتم رفع الملف وإضافة المنتجات'),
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
        Uri.parse('${UrlHelper.getApiUrl()}/branches/$branchId/products/upload'),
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
              title: Text('تم إضافة ${data['count']} منتج'),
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
        Uri.parse('${UrlHelper.getApiUrl()}/products/download-template'),
        headers: {'Authorization': 'Bearer $token'},
      );

      if (response.statusCode == 200) {
        final dir = _getDownloadsDir();
        final file = File('${dir.path}/products_template.xlsx');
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
}

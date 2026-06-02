import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/providers/global_extras_provider.dart';
import 'package:quickserve_shared/models/product_model.dart';
import 'package:quickserve_shared/models/category_model.dart';
import 'package:quickserve_shared/models/product_size_model.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';

class ProductFormScreen extends StatefulWidget {
  final Product? product;
  final String? preSelectedCategoryId;
  final String branchId;
  const ProductFormScreen({
    super.key,
    this.product,
    this.preSelectedCategoryId,
    required this.branchId,
  });

  @override
  State<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends State<ProductFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameArController = TextEditingController();
  final _nameController = TextEditingController();
  final _descriptionController = TextEditingController();
  String? _selectedCategoryId;
  ProductType _productType = ProductType.fixed;
  List<ProductSize> _sizes = [];
  final Set<String> _selectedExtraIds = {};
  bool _isLoading = false;
  bool _isActive = true;
  bool _isAvailable = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<GlobalExtrasProvider>().loadExtras(widget.branchId);
    });
    if (widget.product != null) {
      _nameArController.text = widget.product!.nameAr;
      _nameController.text = widget.product!.name;
      _descriptionController.text = widget.product!.description ?? '';
      _selectedCategoryId = widget.product!.categoryId;
      _productType = widget.product!.type;
      _sizes = List.from(widget.product!.sizes);
      _selectedExtraIds.addAll(widget.product!.extras.map((e) => e.id));
      _isActive = widget.product!.isActive;
      _isAvailable = widget.product!.isAvailable;
    } else {
      if (widget.preSelectedCategoryId != null) {
        _selectedCategoryId = widget.preSelectedCategoryId;
      }
      _sizes.add(ProductSize(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          productId: '',
          name: 'Small',
          nameAr: 'صغير',
          price: 0,
          sku: '',
          isAvailable: true));
    }
  }

  @override
  void dispose() {
    _nameArController.dispose();
    _nameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Map<String, dynamic> _buildSizePayload(ProductSize s) {
    return {
      'name': s.name,
      'nameAr': s.nameAr,
      'price': s.price,
      'sku': s.sku,
      'prepTime': s.prepTime ?? 15,
      'cost': s.cost ?? 0,
      'isDefault': false,
    };
  }

  Future<void> _saveProduct() async {
    if (_isLoading) return;
    if (!mounted) return;
    debugPrint('🟢 Save button clicked — mode: ${widget.product != null ? "edit" : "create"}');
    debugPrint('🔍 Form currentState: ${_formKey.currentState != null ? "exists" : "null"}');

    if (_formKey.currentState == null) {
      debugPrint('❌ Form state is null!');
      if (mounted) _showError('خطأ في حالة النموذج');
      return;
    }

    debugPrint('🔍 Validating form...');
    if (!_formKey.currentState!.validate()) {
      debugPrint('❌ Form validation failed');
      return;
    }
    debugPrint('✅ Form validation passed');

    if (_selectedCategoryId == null) {
      debugPrint('❌ No category selected');
      _showError('الرجاء اختيار قسم');
      return;
    }
    if (_sizes.isEmpty && _productType == ProductType.fixed) {
      debugPrint('❌ No sizes for fixed product');
      _showError('الرجاء إضافة حجم واحد على الأقل');
      return;
    }

    final api = context.read<RestaurantApiService>();
    final productsProvider = context.read<ProductsProvider>();
    final data = <String, dynamic>{
      'name': _nameController.text.isNotEmpty
          ? _nameController.text
          : _nameArController.text,
      'nameAr': _nameArController.text,
      'description': _descriptionController.text.isNotEmpty
          ? _descriptionController.text
          : null,
      'categoryId': _selectedCategoryId,
      'type': _productType == ProductType.weight ? 'WEIGHT' : 'FIXED',
      'isActive': _isActive,
      'isAvailable': _isAvailable,
      'basePrice': _sizes.isNotEmpty ? _sizes.first.price : 0,
      'cost': 0,
      'prepTime': _sizes.isNotEmpty ? (_sizes.first.prepTime ?? 15) : 15,
      'sizes': _sizes.map(_buildSizePayload).toList(),
      'extraIds': _selectedExtraIds.toList(),
    };

    debugPrint('📤 Calling API — ${widget.product != null ? "update" : "create"}...');
    debugPrint('📦 Product ID: ${widget.product?.id ?? "new"}');
    debugPrint('📦 Branch ID: ${widget.branchId}');
    debugPrint('📦 Category: $_selectedCategoryId');
    debugPrint('📦 Sizes count: ${_sizes.length}');
    debugPrint('📦 Extras count: ${_selectedExtraIds.length}');

    setState(() => _isLoading = true);
    try {
      bool success;
      if (widget.product != null) {
        success = await api.updateBranchProduct(widget.branchId, widget.product!.id, data);
        debugPrint('✅ updateBranchProduct returned: $success');
      } else {
        success = await api.createBranchProduct(widget.branchId, data);
        debugPrint('✅ createBranchProduct returned: $success');
      }

      if (!success) {
        debugPrint('❌ API returned failure (non-200)');
        setState(() => _isLoading = false);
        if (mounted) _showError('فشل حفظ المنتج — استجابة خاطئة من الخادم');
        return;
      }

      debugPrint('✅ Refreshing product list...');
      await productsProvider.loadData(branchId: widget.branchId, forceApi: true);
      debugPrint('✅ Product list refreshed');

      setState(() => _isLoading = false);
      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      debugPrint('❌ API error: $e');
      setState(() => _isLoading = false);
      if (mounted) {
        String msg = e.toString();
        if (msg.contains('Exception: ')) {
          msg = msg.replaceFirst('Exception: ', '');
        } else if (msg.length > 100) {
          msg = 'حدث خطأ في حفظ المنتج';
        }
        _showError(msg);
      }
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message), backgroundColor: Colors.red));
  }

  @override
  Widget build(BuildContext context) {
    final categories = context.watch<ProductsProvider>().categories;
    return Scaffold(
        appBar: AppBar(
            title: Text(widget.product != null ? 'تعديل منتج' : 'إضافة منتج جديد'),
            actions: [
              if (_isLoading)
                const Padding(
                    padding: EdgeInsets.all(16),
                    child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2)))
              else
                IconButton(
                    icon: const Icon(Icons.save),
                    onPressed: _saveProduct,
                    tooltip: 'حفظ'),
            ]),
        body: Form(
            key: _formKey,
            child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
              Card(
                  child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('المعلومات الأساسية',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(fontWeight: FontWeight.bold)),
                            const SizedBox(height: 16),
                            TextFormField(
                                controller: _nameArController,
                                decoration: const InputDecoration(
                                    labelText: 'الاسم (عربي)',
                                    border: OutlineInputBorder()),
                                validator: (v) =>
                                    v == null || v.trim().isEmpty
                                        ? 'مطلوب'
                                        : null),
                            const SizedBox(height: 12),
                            TextFormField(
                                controller: _nameController,
                                decoration: const InputDecoration(
                                    labelText: 'الاسم (إنجليزي)',
                                    border: OutlineInputBorder())),
                            const SizedBox(height: 12),
                            TextFormField(
                                controller: _descriptionController,
                                decoration: const InputDecoration(
                                    labelText: 'الوصف',
                                    border: OutlineInputBorder()),
                                maxLines: 3),
                            const SizedBox(height: 12),
                            DropdownButtonFormField<String>(
                                value: categories.any(
                                        (c) => c.id == _selectedCategoryId)
                                    ? _selectedCategoryId
                                    : null,
                                decoration: const InputDecoration(
                                    labelText: 'القسم',
                                    border: OutlineInputBorder()),
                                hint: const Text('اختر القسم'),
                                items: categories
                                    .map((Category c) => DropdownMenuItem(
                                        value: c.id, child: Text(c.nameAr)))
                                    .toList(),
                                onChanged: (value) =>
                                    setState(() => _selectedCategoryId = value),
                                validator: (v) =>
                                    v == null ? 'الرجاء اختيار قسم' : null),
                            const SizedBox(height: 12),
                            SegmentedButton<ProductType>(
                                selected: {_productType},
                                onSelectionChanged:
                                    (Set<ProductType> value) => setState(() {
                                          _productType = value.first;
                                          if (_productType ==
                                              ProductType.weight) {
                                            _sizes.clear();
                                            _sizes.add(ProductSize(
                                                id: DateTime.now()
                                                    .millisecondsSinceEpoch
                                                    .toString(),
                                                productId: '',
                                                name: 'Per Kg',
                                                nameAr: 'كيلو',
                                                price: 0,
                                                sku: '',
                                                isAvailable: true));
                                          } else if (_sizes.isEmpty) {
                                            _sizes.add(ProductSize(
                                                id: DateTime.now()
                                                    .millisecondsSinceEpoch
                                                    .toString(),
                                                productId: '',
                                                name: 'Standard',
                                                nameAr: 'قياسي',
                                                price: 0,
                                                sku: '',
                                                isAvailable: true));
                                          }
                                        }),
                                segments: const [
                                  ButtonSegment(
                                      value: ProductType.fixed,
                                      label: Text('أسعار ثابتة'),
                                      icon: Icon(Icons.square)),
                                  ButtonSegment(
                                      value: ProductType.weight,
                                      label: Text('بالوزن'),
                                      icon: Icon(Icons.monitor_weight)),
                                ]),
                            if (_productType == ProductType.weight) ...[
                              const SizedBox(height: 8),
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: Colors.purple.withAlpha(20),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Row(
                                  children: [
                                    Icon(Icons.info_outline, color: Colors.purple, size: 18),
                                    SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'السعر بالجنيه المصري لكل كيلو (1000 جرام). مثال: 450 يعني 450 ج.م لكل كيلو',
                                        style: TextStyle(color: Colors.purple, fontSize: 12),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            Row(children: [
                              Checkbox(
                                  value: _isActive,
                                  onChanged: (v) =>
                                      setState(() => _isActive = v ?? true)),
                              const Text('نشط'),
                              const SizedBox(width: 24),
                              Checkbox(
                                  value: _isAvailable,
                                  onChanged: (v) => setState(
                                      () => _isAvailable = v ?? true)),
                              const Text('متوفر'),
                            ]),
                          ]))),
              const SizedBox(height: 16),
              if (_productType == ProductType.fixed) ...[
                Card(
                    child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text('المقاسات والأسعار',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium
                                            ?.copyWith(
                                                fontWeight: FontWeight.bold)),
                                    IconButton(
                                        icon: const Icon(Icons.add_circle,
                                            color: Colors.green),
                                        onPressed: () => _addSizeDialog(),
                                        tooltip: 'إضافة مقاس'),
                                  ]),
                              const SizedBox(height: 8),
                              if (_sizes.isEmpty)
                                const Center(
                                    child: Padding(
                                        padding: EdgeInsets.all(16),
                                        child: Text('لا توجد مقاسات',
                                            style:
                                                TextStyle(color: Colors.grey))))
                              else
                                ListView.builder(
                                    shrinkWrap: true,
                                    physics:
                                        const NeverScrollableScrollPhysics(),
                                    itemCount: _sizes.length,
                                    itemBuilder: (context, index) =>
                                        _SizeTile(
                                            size: _sizes[index],
                                            onDelete: () => setState(
                                                () => _sizes.removeAt(index)),
                                            onEdit: () =>
                                                _editSizeDialog(index))),
                            ]))),
                const SizedBox(height: 16),
              ],
              Card(
                  child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text('الإضافات العامة',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                              fontWeight: FontWeight.bold)),
                                  TextButton.icon(
                                      onPressed: () => Navigator.pushNamed(
                                          context, '/global-extras'),
                                      icon: const Icon(
                                          Icons.settings, size: 18),
                                      label: const Text('إدارة')),
                                ]),
                            const SizedBox(height: 8),
                            Consumer<GlobalExtrasProvider>(
                                builder: (context, extrasProvider, _) {
                              if (extrasProvider.isLoading) {
                                return const Center(
                                    child: Padding(
                                        padding: EdgeInsets.all(16),
                                        child: CircularProgressIndicator()));
                              }
                              final available = extrasProvider.extras
                                  .where((e) => e.isActive)
                                  .toList();
                              if (available.isEmpty) {
                                return Column(children: [
                                  const Text('لا توجد إضافات عامة',
                                      style: TextStyle(color: Colors.grey)),
                                  const SizedBox(height: 8),
                                  ElevatedButton.icon(
                                      onPressed: () => Navigator.pushNamed(
                                          context, '/global-extras'),
                                      icon: const Icon(Icons.add),
                                      label: const Text('إضافة إضافات عامة')),
                                ]);
                              }
                              return Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: available.map((extra) {
                                    final isSelected =
                                        _selectedExtraIds.contains(extra.id);
                                    return FilterChip(
                                        label: Text(
                                            '${extra.nameAr} +${extra.price.toStringAsFixed(0)} ج.م'),
                                        selected: isSelected,
                                        onSelected: (selected) {
                                          setState(() {
                                            if (selected) {
                                              _selectedExtraIds.add(extra.id);
                                            } else {
                                              _selectedExtraIds
                                                  .remove(extra.id);
                                            }
                                          });
                                        });
                                  }).toList());
                            }),
                          ]))),
              const SizedBox(height: 32),
            ])));
  }

  void _addSizeDialog() {
    final nameArCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final priceCtrl = TextEditingController();
    final skuCtrl = TextEditingController();
    final prepTimeCtrl = TextEditingController();
    showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
            title: const Text('إضافة مقاس جديد'),
            content: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                  controller: nameArCtrl,
                  decoration: const InputDecoration(
                      labelText: 'الاسم (عربي)',
                      hintText: 'مثال: كبير',
                      border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                      labelText: 'الاسم (إنجليزي)',
                      hintText: 'مثال: Large',
                      border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(
                  controller: priceCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'السعر',
                      prefixText: 'ج.م ',
                      border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(
                  controller: skuCtrl,
                  decoration: const InputDecoration(
                      labelText: 'SKU (كود)',
                      hintText: 'مثال: PIZ-MRG-L',
                      border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(
                  controller: prepTimeCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'وقت التحضير (دقائق)',
                      border: OutlineInputBorder())),
            ])),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('إلغاء')),
              ElevatedButton(
                  onPressed: () {
                    final nameAr = nameArCtrl.text.trim();
                    if (nameAr.isEmpty) return;
                    final price = double.tryParse(priceCtrl.text) ?? 0;
                    if (price <= 0) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                          content: Text('الرجاء إدخال سعر صحيح'),
                          backgroundColor: Colors.red));
                      return;
                    }
                    setState(() {
                      _sizes.add(ProductSize(
                          id: DateTime.now()
                              .millisecondsSinceEpoch
                              .toString(),
                          productId: '',
                          name: nameCtrl.text.trim().isEmpty
                              ? nameAr
                              : nameCtrl.text,
                          nameAr: nameAr,
                          price: price,
                          sku: skuCtrl.text.trim(),
                          prepTime: int.tryParse(prepTimeCtrl.text),
                          isAvailable: true));
                    });
                    Navigator.pop(ctx);
                  },
                  child: const Text('إضافة')),
            ]));
  }

  void _editSizeDialog(int index) {
    final size = _sizes[index];
    final nameArCtrl = TextEditingController(text: size.nameAr);
    final nameCtrl = TextEditingController(text: size.name);
    final priceCtrl = TextEditingController(text: size.price.toString());
    final skuCtrl = TextEditingController(text: size.sku);
    final prepTimeCtrl =
        TextEditingController(text: size.prepTime?.toString() ?? '');
    showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
            title: const Text('تعديل المقاس'),
            content: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                  controller: nameArCtrl,
                  decoration: const InputDecoration(
                      labelText: 'الاسم (عربي)',
                      border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                      labelText: 'الاسم (إنجليزي)',
                      border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(
                  controller: priceCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'السعر',
                      prefixText: 'ج.م ',
                      border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(
                  controller: skuCtrl,
                  decoration: const InputDecoration(
                      labelText: 'SKU', border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(
                  controller: prepTimeCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'وقت التحضير (دقائق)',
                      border: OutlineInputBorder())),
            ])),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('إلغاء')),
              ElevatedButton(
                  onPressed: () {
                    final price = double.tryParse(priceCtrl.text) ?? 0;
                    if (price <= 0) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                          content: Text('الرجاء إدخال سعر صحيح'),
                          backgroundColor: Colors.red));
                      return;
                    }
                    setState(() {
                      _sizes[index] = ProductSize(
                          id: size.id,
                          productId: size.productId,
                          name: nameCtrl.text.trim().isEmpty
                              ? nameArCtrl.text
                              : nameCtrl.text,
                          nameAr: nameArCtrl.text,
                          price: price,
                          sku: skuCtrl.text,
                          prepTime: int.tryParse(prepTimeCtrl.text),
                          isAvailable: size.isAvailable);
                    });
                    Navigator.pop(ctx);
                  },
                  child: const Text('حفظ')),
            ]));
  }
}

class _SizeTile extends StatelessWidget {
  final ProductSize size;
  final VoidCallback onDelete;
  final VoidCallback onEdit;
  const _SizeTile(
      {required this.size, required this.onDelete, required this.onEdit});

  @override
  Widget build(BuildContext context) {
    return Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
            leading: const Icon(Icons.square),
            title:
                Text('${size.nameAr} — ${size.price.toStringAsFixed(0)} ج.م'),
            subtitle: Text(
                'SKU: ${size.sku.isNotEmpty ? size.sku : '—'} | وقت التحضير: ${size.prepTime ?? 15} دقيقة'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                  icon: const Icon(Icons.edit, size: 20),
                  onPressed: onEdit,
                  tooltip: 'تعديل'),
              IconButton(
                  icon: const Icon(Icons.delete, color: Colors.red, size: 20),
                  onPressed: onDelete,
                  tooltip: 'حذف'),
            ])));
  }
}

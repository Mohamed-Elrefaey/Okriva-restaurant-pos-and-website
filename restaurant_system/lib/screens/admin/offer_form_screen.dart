import 'dart:io';
import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http_parser/http_parser.dart';
import 'package:provider/provider.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/utils/url_helper.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'package:restaurant_system/widgets/pos/category_product_dialog.dart';

class OfferFormScreen extends StatefulWidget {
  final Offer? offer;

  const OfferFormScreen({super.key, this.offer});

  @override
  State<OfferFormScreen> createState() => _OfferFormScreenState();
}

class _OfferFormScreenState extends State<OfferFormScreen> {
  final _nameArCtrl = TextEditingController();
  final _imageUrlCtrl = TextEditingController();
  final _offerPriceCtrl = TextEditingController();
  bool _isUploadingImage = false;

  List<_OfferItemRow> _items = [];
  DateTime? _startDate;
  DateTime? _endDate;
  bool _isActive = true;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    if (widget.offer != null) {
      final o = widget.offer!;
      _nameArCtrl.text = o.nameAr;
      _imageUrlCtrl.text = o.imageUrl ?? '';
      _offerPriceCtrl.text = o.offerPrice.toStringAsFixed(0);
      _startDate = o.startDate;
      _endDate = o.endDate;
      _isActive = o.isActive;
      _items = o.items
          .map(
            (i) => _OfferItemRow(
              productId: i.productId,
              productName: i.productName ?? '',
              sizeId: i.sizeId,
              sizeName: i.sizeName ?? '',
              quantity: i.quantity,
              unitPrice: i.unitPrice ?? 0,
            ),
          )
          .toList();
    }
    _recalcNormalPrice();
  }

  @override
  void dispose() {
    _nameArCtrl.dispose();
    _imageUrlCtrl.dispose();
    _offerPriceCtrl.dispose();
    super.dispose();
  }

  double get _normalPrice =>
      _items.fold(0.0, (sum, i) => sum + (i.unitPrice * i.quantity));

  double get _offerPrice =>
      double.tryParse(_offerPriceCtrl.text.replaceAll(',', '')) ?? 0;

  void _recalcNormalPrice() => setState(() {});

  Future<void> _pickImage() async {
    final api = context.read<RestaurantApiService>();
    final result = await FilePicker.pickFiles(
      type: FileType.image,
      allowMultiple: false,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;

    final file = result.files.first;
    final filePath = file.path;
    final fileName = file.name;

    final Uint8List? bytes =
        file.bytes ??
        (filePath != null ? await File(filePath).readAsBytes() : null);
    if (bytes == null) return;

    setState(() => _isUploadingImage = true);

    try {
      final uri = Uri.parse('${UrlHelper.getBaseUrl()}/api/uploads/image');
      final request = http.MultipartRequest('POST', uri)
        ..headers.addAll(api.uploadHeaders)
        ..files.add(
          http.MultipartFile.fromBytes(
            'image',
            bytes,
            filename: fileName,
            contentType: MediaType.parse(_mimeFromFilename(fileName)),
          ),
        );

      final streamed = await request.send().timeout(
        const Duration(seconds: 30),
      );
      final body = await streamed.stream.bytesToString();

      if (streamed.statusCode == 200 || streamed.statusCode == 201) {
        final data = jsonDecode(body) as Map<String, dynamic>;
        final url = data['url'] as String? ?? '';
        if (url.isNotEmpty) {
          setState(() {
            _imageUrlCtrl.text = url;

            _isUploadingImage = false;
          });
        }
      } else {
        setState(() => _isUploadingImage = false);
      }
    } catch (_) {
      setState(() => _isUploadingImage = false);
    }
  }

  String _mimeFromFilename(String filename) {
    final ext = filename.split('.').last.toLowerCase();
    switch (ext) {
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      default:
        return 'image/jpeg';
    }
  }

  void _addItem() {
    setState(() {
      _items.add(_OfferItemRow());
    });
  }

  void _removeItem(int index) {
    setState(() {
      _items.removeAt(index);
      _recalcNormalPrice();
    });
  }

  Future<void> _pickProduct(int index) async {
    final products = context.read<ProductsProvider>().products;
    if (products.isEmpty) return;

    await showDialog(
      context: context,
      builder: (ctx) => CategoryProductDialog(
        categories: context.read<ProductsProvider>().categories,
        products: products.where((p) => p.isAvailable && p.isActive).toList(),
        onProductSelected: (product) {
          Navigator.pop(ctx);
          final defaultSize = product.sizes.isNotEmpty
              ? product.sizes.first
              : null;
          setState(() {
            _items[index].productId = product.id;
            _items[index].productName = product.nameAr.isNotEmpty
                ? product.nameAr
                : product.name;
            _items[index].unitPrice =
                defaultSize?.price ?? product.displayPrice;
            _items[index].sizeId = defaultSize?.id;
            _items[index].sizeName =
                defaultSize?.nameAr ?? defaultSize?.name ?? '';
          });
          _recalcNormalPrice();
        },
      ),
    );
  }

  Future<void> _pickSize(int index) async {
    final products = context.read<ProductsProvider>().products;
    final product = products
        .where((p) => p.id == _items[index].productId)
        .firstOrNull;
    if (product == null || product.sizes.isEmpty) return;

    final selected = await showDialog<dynamic>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('اختر حجم'),
        content: SizedBox(
          width: 250,
          child: ListView(
            shrinkWrap: true,
            children: product.sizes
                .map(
                  (s) => ListTile(
                    title: Text(s.nameAr.isNotEmpty ? s.nameAr : s.name),
                    subtitle: Text('${s.price.toStringAsFixed(0)} ج.م'),
                    onTap: () => Navigator.pop(ctx, s),
                  ),
                )
                .toList(),
          ),
        ),
      ),
    );

    if (selected != null) {
      setState(() {
        _items[index].sizeId = selected.id;
        _items[index].sizeName = selected.nameAr.isNotEmpty
            ? selected.nameAr
            : selected.name;
        _items[index].unitPrice = selected.price;
      });
      _recalcNormalPrice();
    }
  }

  Future<void> _save() async {
    if (_nameArCtrl.text.isEmpty) {
      _showError('يرجى إدخال اسم العرض');
      return;
    }
    if (_items.isEmpty) {
      _showError('يرجى إضافة منتج واحد على الأقل');
      return;
    }
    if (_items.any((i) => i.productId.isEmpty)) {
      _showError('يرجى اختيار المنتجات');
      return;
    }
    if (_offerPriceCtrl.text.isEmpty) {
      _showError('يرجى إدخال سعر العرض');
      return;
    }
    if (_offerPrice >= _normalPrice) {
      _showError('سعر العرض يجب أن يكون أقل من السعر العادي');
      return;
    }

    setState(() => _isSaving = true);
    try {
      final branchId = context.read<BranchProvider>().currentBranchId ?? '';
      final api = context.read<RestaurantApiService>();

      final data = {
        'name': _nameArCtrl.text,
        'nameAr': _nameArCtrl.text,
        'imageUrl': _imageUrlCtrl.text.isNotEmpty ? _imageUrlCtrl.text : null,
        'normalPrice': _normalPrice,
        'offerPrice': _offerPrice,
        'startDate': _startDate?.toIso8601String(),
        'endDate': _endDate?.toIso8601String(),
        'isActive': _isActive,
        'branchId': branchId,
        'items': _items
            .map(
              (i) => {
                'productId': i.productId,
                'productName': i.productName,
                'sizeId': i.sizeId,
                'sizeName': i.sizeName,
                'quantity': i.quantity,
                'unitPrice': i.unitPrice,
                'totalPrice': i.unitPrice * i.quantity,
              },
            )
            .toList(),
      };

      if (widget.offer != null) {
        await api.updateOffer(widget.offer!.id, data);
      } else {
        await api.createOffer(data);
      }

      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _showError('فشل الحفظ: $e');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(msg), backgroundColor: Colors.red));
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.offer != null ? 'تعديل العرض' : 'إضافة عرض جديد'),
          actions: [
            TextButton.icon(
              onPressed: _isSaving ? null : _save,
              icon: _isSaving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save),
              label: const Text('حفظ'),
            ),
          ],
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildBasicInfo(),
              const SizedBox(height: 20),
              _buildItemsSection(),
              const SizedBox(height: 20),
              _buildPricingSection(),
              const SizedBox(height: 20),
              _buildDateSection(),
              const SizedBox(height: 20),
              _buildStatusSection(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBasicInfo() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'بيانات العرض',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nameArCtrl,
              decoration: const InputDecoration(
                labelText: 'اسم العرض *',
                hintText: 'مثال: عرض الصيف',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: _imageUrlCtrl,
                    decoration: InputDecoration(
                      labelText: 'رابط الصورة (اختياري)',
                      hintText: 'https://...',
                      border: const OutlineInputBorder(),
                      suffixIcon: _imageUrlCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear),
                              onPressed: () => setState(() {
                                _imageUrlCtrl.clear();
                              }),
                            )
                          : null,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 48,
                  child: _isUploadingImage
                      ? const SizedBox(
                          width: 48,
                          child: Center(
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        )
                      : ElevatedButton.icon(
                          onPressed: _pickImage,
                          icon: const Icon(Icons.image, size: 18),
                          label: const Text(
                            'رفع',
                            style: TextStyle(fontSize: 13),
                          ),
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                        ),
                ),
                const SizedBox(width: 8),
                if (_imageUrlCtrl.text.startsWith('http'))
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Image.network(
                        UrlHelper.toLocalImageUrl(_imageUrlCtrl.text),
                        fit: BoxFit.cover,
                        headers: const {'Cache-Control': 'no-cache'},
                        loadingBuilder: (context, child, progress) {
                          if (progress == null) return child;
                          return const Center(
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          );
                        },
                        errorBuilder: (ctx, err, stk) => Icon(
                          Icons.broken_image,
                          color: Colors.grey[400],
                          size: 32,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildItemsSection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'المنتجات في العرض',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                TextButton.icon(
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('إضافة منتج'),
                  onPressed: _addItem,
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_items.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: Text(
                    'لم يتم إضافة منتجات بعد',
                    style: TextStyle(color: Colors.grey),
                  ),
                ),
              ),
            ..._items.asMap().entries.map((entry) {
              final i = entry.key;
              final item = entry.value;
              return _buildItemRow(i, item);
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildItemRow(int index, _OfferItemRow item) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'المنتج ${index + 1}',
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.close, size: 18, color: Colors.red),
                onPressed: () => _removeItem(index),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: OutlinedButton(
                  onPressed: () => _pickProduct(index),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 12,
                    ),
                  ),
                  child: Text(
                    item.productName.isNotEmpty
                        ? item.productName
                        : 'اختر منتج',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: OutlinedButton(
                  onPressed: item.productId.isEmpty
                      ? null
                      : () => _pickSize(index),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 12,
                    ),
                  ),
                  child: Text(
                    item.sizeName.isNotEmpty ? item.sizeName : 'حجم',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 60,
                child: TextField(
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'ك',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 12,
                    ),
                  ),
                  controller: TextEditingController(
                    text: item.quantity.toString(),
                  ),
                  onChanged: (v) {
                    item.quantity = int.tryParse(v) ?? 1;
                    _recalcNormalPrice();
                  },
                ),
              ),
            ],
          ),
          if (item.unitPrice > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${item.unitPrice.toStringAsFixed(0)} ج.م للواحدة',
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPricingSection() {
    final normalPrice = _normalPrice;
    final offerPrice = _offerPrice;
    final discount = normalPrice - offerPrice;
    final percent = normalPrice > 0
        ? (discount / normalPrice * 100).round()
        : 0;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'التسعير',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    readOnly: true,
                    decoration: InputDecoration(
                      labelText: 'السعر العادي',
                      border: const OutlineInputBorder(),
                      filled: true,
                      fillColor: Theme.of(
                        context,
                      ).colorScheme.surfaceContainerHighest,
                    ),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                    controller: TextEditingController(
                      text: '${normalPrice.toStringAsFixed(0)} ج.م',
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _offerPriceCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'سعر العرض *',
                      border: OutlineInputBorder(),
                      hintText: '0',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            if (discount > 0) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.green.withAlpha(20),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.savings, color: Colors.green, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      'توفير $discount ج.م  •  خصم $percent%',
                      style: const TextStyle(
                        color: Colors.green,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDateSection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'مدة العرض',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickDate(true),
                    icon: const Icon(Icons.calendar_today, size: 16),
                    label: Text(
                      _startDate != null ? formatDate(_startDate!) : 'من تاريخ',
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickDate(false),
                    icon: const Icon(Icons.calendar_today, size: 16),
                    label: Text(
                      _endDate != null ? formatDate(_endDate!) : 'إلى تاريخ',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusSection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            const Text(
              'حالة العرض:',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(width: 16),
            Switch(
              value: _isActive,
              onChanged: (v) => setState(() => _isActive = v),
            ),
            Text(
              _isActive ? 'نشط' : 'غير نشط',
              style: TextStyle(
                color: _isActive ? Colors.green : Colors.red,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickDate(bool isStart) async {
    final initial = isStart
        ? (_startDate ?? DateTime.now())
        : (_endDate ?? DateTime.now().add(const Duration(days: 30)));
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
    );
    if (picked != null) {
      setState(() {
        if (isStart) {
          _startDate = picked;
        } else {
          _endDate = picked;
        }
      });
    }
  }
}

class _OfferItemRow {
  String productId;
  String productName;
  String? sizeId;
  String sizeName;
  int quantity;
  double unitPrice;

  _OfferItemRow({
    this.productId = '',
    this.productName = '',
    this.sizeId,
    this.sizeName = '',
    this.quantity = 1,
    this.unitPrice = 0.0,
  });
}

String formatDate(DateTime d) {
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

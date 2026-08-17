import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:quickserve_shared/models/cart_item_model.dart';
import 'package:quickserve_shared/models/display_product.dart';
import 'package:quickserve_shared/models/product_size_model.dart';
import 'package:quickserve_shared/utils/url_helper.dart';

import '../utils/customer_theme.dart';

/// The single result used for every menu-product type: fixed, weighted, or sized.
class ProductCustomizationResult {
  final ProductSize size;
  final int quantity;
  final List<ExtraSelection> extras;
  final double? weightGrams;

  const ProductCustomizationResult({
    required this.size,
    required this.quantity,
    required this.extras,
    this.weightGrams,
  });
}

class ProductCustomizationSheet extends StatefulWidget {
  final DisplayProduct product;

  const ProductCustomizationSheet({super.key, required this.product});

  static Future<ProductCustomizationResult?> show(
    BuildContext context,
    DisplayProduct product,
  ) =>
      showModalBottomSheet<ProductCustomizationResult>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        builder: (_) => ProductCustomizationSheet(product: product),
      );

  @override
  State<ProductCustomizationSheet> createState() =>
      _ProductCustomizationSheetState();
}

class _ProductCustomizationSheetState extends State<ProductCustomizationSheet> {
  final Set<String> _selectedExtraIds = <String>{};
  late final TextEditingController _weightController;
  late final ProductSize _fixedSize;
  ProductSize? _selectedSize;
  late double _weightGrams;
  int _quantity = 1;

  List get _activeExtras =>
      widget.product.extras.where((extra) => extra.isActive).toList();
  List<ProductSize> get _availableSizes =>
      widget.product.sizes.where((size) => size.isAvailable).toList();
  bool get _isWeight => widget.product.isWeightProduct;
  bool get _hasSizes => !_isWeight && _availableSizes.length > 1;

  @override
  void initState() {
    super.initState();
    _fixedSize = ProductSize(
      id: '${widget.product.id}_default',
      productId: widget.product.id,
      name: 'standard',
      nameAr: 'سعر موحد',
      price: widget.product.minPrice,
    );
    _selectedSize = _hasSizes
        ? _availableSizes.first
        : (_availableSizes.isNotEmpty ? _availableSizes.first : _fixedSize);
    _weightGrams = widget.product.defaultWeightGrams
        .clamp(widget.product.minWeightGrams, widget.product.maxWeightGrams)
        .toDouble();
    _weightController =
        TextEditingController(text: _weightGrams.toInt().toString());
  }

  @override
  void dispose() {
    _weightController.dispose();
    super.dispose();
  }

  double get _basePrice => _isWeight
      ? widget.product.calculateWeightPrice(_weightGrams.toInt())
      : _selectedSize!.price;
  double get _extrasTotal => _activeExtras
      .where((extra) => _selectedExtraIds.contains(extra.id))
      .fold(0.0, (sum, extra) => sum + extra.price);
  double get _unitTotal => _basePrice + _extrasTotal;
  List<ExtraSelection> get _extras => _activeExtras
      .where((extra) => _selectedExtraIds.contains(extra.id))
      .map((extra) => ExtraSelection(
            extraId: extra.id,
            extraName: extra.nameAr.isNotEmpty ? extra.nameAr : extra.name,
            unitPrice: extra.price,
            totalPrice: extra.price,
          ))
      .toList(growable: false);

  void _changeQuantity(int delta) =>
      setState(() => _quantity = (_quantity + delta).clamp(1, 99));

  void _setWeight(double grams) {
    const step = 50.0;
    final snapped = (grams / step).round() * step;
    final value = snapped.clamp(widget.product.minWeightGrams.toDouble(),
        widget.product.maxWeightGrams.toDouble());
    setState(() {
      _weightGrams = value;
      _weightController
        ..text = value.toInt().toString()
        ..selection =
            TextSelection.collapsed(offset: _weightController.text.length);
    });
  }

  @override
  Widget build(BuildContext context) {
    final productName = widget.product.nameAr.isNotEmpty
        ? widget.product.nameAr
        : widget.product.name;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .9),
        decoration: const BoxDecoration(
          color: CustomerColors.surfaceContainer,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: Column(
          children: [
            Container(
              width: 42,
              height: 4,
              margin: const EdgeInsets.only(top: 12, bottom: 12),
              decoration: BoxDecoration(
                color: CustomerColors.outline.withAlpha(100),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(20, 0, 12, 14),
              child: Row(children: [
                _buildProductImage(),
                const SizedBox(width: 12),
                Expanded(
                    child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(productName,
                        style: _text(CustomerFonts.titleLg, FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text('حدد الكمية ثم خيارات المنتج والإضافات',
                        style: _text(
                          CustomerFonts.bodySm,
                          FontWeight.w500,
                          color: CustomerColors.onSurfaceVariant,
                        )),
                  ],
                )),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                  color: CustomerColors.onSurfaceVariant,
                  tooltip: 'إغلاق',
                ),
              ]),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsetsDirectional.fromSTEB(20, 0, 20, 12),
                children: [
                  _buildQuantityControl(),
                  const SizedBox(height: 22),
                  if (_isWeight)
                    _buildWeightSection()
                  else if (_hasSizes)
                    _buildSizesSection()
                  else
                    _buildFixedPriceSection(),
                  if (_activeExtras.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    _sectionTitle(Icons.add_circle_outline_rounded, 'الإضافات'),
                    const SizedBox(height: 5),
                    Text('اختيارية — اختر ما يناسبك',
                        style: _text(
                          CustomerFonts.bodySm,
                          FontWeight.w500,
                          color: CustomerColors.onSurfaceVariant,
                        )),
                    const SizedBox(height: 10),
                    ..._activeExtras.map(_buildExtraOption),
                  ],
                ],
              ),
            ),
            _buildFooter(),
          ],
        ),
      ),
    );
  }

  TextStyle _text(double size, FontWeight weight, {Color? color}) =>
      GoogleFonts.getFont(
        CustomerFonts.bodyFont,
        color: color ?? CustomerColors.onSurface,
        fontSize: size,
        fontWeight: weight,
      );

  Widget _buildProductImage() {
    final url = UrlHelper.fixImageUrl(widget.product.imageUrl);
    Widget placeholder() => Container(
          color: CustomerColors.primary.withAlpha(24),
          alignment: Alignment.center,
          child: Icon(
            Icons.restaurant_rounded,
            color: CustomerColors.primary.withAlpha(190),
            size: 26,
          ),
        );

    Widget image = placeholder();
    if (url.startsWith('http://') || url.startsWith('https://')) {
      image = Image.network(
        url,
        fit: BoxFit.cover,
        cacheWidth: 160,
        cacheHeight: 160,
        errorBuilder: (_, __, ___) => placeholder(),
        loadingBuilder: (_, child, progress) =>
            progress == null ? child : placeholder(),
      );
    } else if (url.contains(',')) {
      try {
        image = Image.memory(
          base64Decode(url.split(',').last),
          fit: BoxFit.cover,
          cacheWidth: 160,
          cacheHeight: 160,
          errorBuilder: (_, __, ___) => placeholder(),
        );
      } catch (_) {
        image = placeholder();
      }
    }

    return Semantics(
      image: true,
      label:
          'صورة ${widget.product.nameAr.isNotEmpty ? widget.product.nameAr : widget.product.name}',
      child: Container(
        width: 58,
        height: 58,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: CustomerColors.outline.withAlpha(58)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withAlpha(35),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: image,
      ),
    );
  }

  Widget _sectionTitle(IconData icon, String title) => Row(children: [
        Icon(icon, size: 19, color: CustomerColors.primary),
        const SizedBox(width: 7),
        Text(title, style: _text(CustomerFonts.bodyLg, FontWeight.w800)),
      ]);

  Widget _buildQuantityControl() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: _box(),
        child: Row(children: [
          const Icon(Icons.shopping_bag_outlined,
              color: CustomerColors.tertiary),
          const SizedBox(width: 9),
          Text('الكمية', style: _text(CustomerFonts.bodyMd, FontWeight.w800)),
          const Spacer(),
          _quantityButton(Icons.add_rounded, () => _changeQuantity(1)),
          SizedBox(
              width: 44,
              child: Text(
                '$_quantity',
                textAlign: TextAlign.center,
                style: _text(CustomerFonts.titleMd, FontWeight.w800),
              )),
          _quantityButton(Icons.remove_rounded,
              _quantity > 1 ? () => _changeQuantity(-1) : null),
        ]),
      );

  Widget _buildSizesSection() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(Icons.straighten_rounded, 'اختر الحجم'),
          const SizedBox(height: 10),
          Wrap(
            spacing: 9,
            runSpacing: 9,
            children:
                _availableSizes.map(_buildSizeOption).toList(growable: false),
          ),
        ],
      );

  Widget _buildSizeOption(ProductSize size) {
    final selected = _selectedSize?.id == size.id;
    return InkWell(
      onTap: () => setState(() => _selectedSize = size),
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        constraints: const BoxConstraints(minWidth: 112),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: _box(selected: selected),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(size.nameAr.isNotEmpty ? size.nameAr : size.name,
              style: _text(CustomerFonts.bodyMd,
                  selected ? FontWeight.w800 : FontWeight.w600)),
          const SizedBox(height: 3),
          Text(size.displayPrice,
              style: _text(CustomerFonts.bodySm, FontWeight.w800,
                  color: selected
                      ? CustomerColors.tertiary
                      : CustomerColors.onSurfaceVariant)),
        ]),
      ),
    );
  }

  Widget _buildFixedPriceSection() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(Icons.sell_outlined, 'منتج بسعر موحد'),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: _box(selected: true),
            child: Row(children: [
              const Icon(Icons.check_circle_rounded,
                  color: CustomerColors.primary),
              const SizedBox(width: 9),
              Expanded(
                  child: Text('السعر الأساسي',
                      style: _text(CustomerFonts.bodyMd, FontWeight.w700))),
              Text('${_basePrice.toStringAsFixed(0)} ج.م',
                  style: _text(CustomerFonts.bodyLg, FontWeight.w800,
                      color: CustomerColors.tertiary)),
            ]),
          ),
        ],
      );

  Widget _buildWeightSection() {
    final min = widget.product.minWeightGrams.toDouble();
    final max = widget.product.maxWeightGrams.toDouble();
    final divisions = ((max - min) / 50).round().clamp(1, 200);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _sectionTitle(Icons.scale_outlined, 'حدد الوزن'),
      const SizedBox(height: 10),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: _box(),
        child: Column(children: [
          Row(children: [
            _quantityButton(
                Icons.add_rounded, () => _setWeight(_weightGrams + 50)),
            const SizedBox(width: 10),
            Expanded(
                child: TextField(
              controller: _weightController,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              style: _text(CustomerFonts.titleMd, FontWeight.w800),
              decoration:
                  const InputDecoration(suffixText: 'جرام', isDense: true),
              onChanged: (value) {
                final grams = double.tryParse(value);
                if (grams != null) _setWeight(grams);
              },
            )),
            const SizedBox(width: 10),
            _quantityButton(
                Icons.remove_rounded,
                _weightGrams > min
                    ? () => _setWeight(_weightGrams - 50)
                    : null),
          ]),
          Slider(
            value: _weightGrams.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: _setWeight,
          ),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text('${min.toInt()} جرام',
                style: _text(CustomerFonts.bodySm, FontWeight.w500,
                    color: CustomerColors.onSurfaceVariant)),
            Text('${max.toInt()} جرام',
                style: _text(CustomerFonts.bodySm, FontWeight.w500,
                    color: CustomerColors.onSurfaceVariant)),
          ]),
          const SizedBox(height: 8),
          Text('${_basePrice.toStringAsFixed(0)} ج.م',
              style: _text(CustomerFonts.titleMd, FontWeight.w800,
                  color: CustomerColors.tertiary)),
        ]),
      ),
    ]);
  }

  Widget _buildExtraOption(dynamic extra) {
    final selected = _selectedExtraIds.contains(extra.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: () => setState(() => selected
            ? _selectedExtraIds.remove(extra.id)
            : _selectedExtraIds.add(extra.id)),
        borderRadius: BorderRadius.circular(13),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: _box(selected: selected),
          child: Row(children: [
            Icon(
                selected
                    ? Icons.check_box_rounded
                    : Icons.check_box_outline_blank_rounded,
                color:
                    selected ? CustomerColors.primary : CustomerColors.outline),
            const SizedBox(width: 10),
            Expanded(
                child: Text(extra.nameAr.isNotEmpty ? extra.nameAr : extra.name,
                    style: _text(CustomerFonts.bodyMd,
                        selected ? FontWeight.w800 : FontWeight.w600))),
            Text('+${extra.price.toStringAsFixed(0)} ج.م',
                style: _text(CustomerFonts.bodyMd, FontWeight.w800,
                    color: CustomerColors.tertiary)),
          ]),
        ),
      ),
    );
  }

  BoxDecoration _box({bool selected = false}) => BoxDecoration(
        color: selected
            ? CustomerColors.primary.withAlpha(28)
            : CustomerColors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          width: selected ? 1.6 : 1,
          color: selected
              ? CustomerColors.primary
              : CustomerColors.outline.withAlpha(60),
        ),
      );

  Widget _quantityButton(IconData icon, VoidCallback? onTap) => IconButton(
        onPressed: onTap,
        style: IconButton.styleFrom(
          backgroundColor:
              CustomerColors.primary.withAlpha(onTap == null ? 45 : 220),
          foregroundColor: CustomerColors.onPrimary,
        ),
        icon: Icon(icon),
      );

  Widget _buildFooter() => Container(
        padding: const EdgeInsetsDirectional.fromSTEB(20, 12, 20, 20),
        decoration: BoxDecoration(
          color: CustomerColors.surfaceContainerLow,
          border: Border(
              top: BorderSide(color: CustomerColors.outline.withAlpha(45))),
        ),
        child: FilledButton.icon(
          onPressed: () {
            final selected = _isWeight
                ? ProductSize(
                    id: '${widget.product.id}_w${_weightGrams.toInt()}',
                    productId: widget.product.id,
                    name: '${_weightGrams.toInt()}g',
                    nameAr: '${_weightGrams.toInt()} جرام',
                    price: _basePrice,
                  )
                : _selectedSize!;
            Navigator.pop(
                context,
                ProductCustomizationResult(
                  size: selected,
                  quantity: _quantity,
                  extras: _extras,
                  weightGrams: _isWeight ? _weightGrams : null,
                ));
          },
          icon: const Icon(Icons.add_shopping_cart_rounded),
          label: Text(
              'إضافة للسلة · ${(_unitTotal * _quantity).toStringAsFixed(0)} ج.م',
              style: _text(CustomerFonts.bodyMd, FontWeight.w800)),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
        ),
      );
}

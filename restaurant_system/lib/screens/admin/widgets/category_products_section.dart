import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/product_model.dart';
import 'package:quickserve_shared/models/category_model.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/utils/formatters.dart';

class CategoryProductsSection extends StatelessWidget {
  final Category category;
  final List<Product> products;
  final bool isExpanded;
  final ValueChanged<bool> onToggle;
  final void Function(Product) onEdit;
  final void Function(Product) onDelete;
  final void Function(Product) onReactivate;
  final void Function(Product) onForceDelete;
  final VoidCallback onAddProduct;

  const CategoryProductsSection({
    super.key,
    required this.category,
    required this.products,
    required this.isExpanded,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
    required this.onReactivate,
    required this.onForceDelete,
    required this.onAddProduct,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          _buildHeader(context),
          if (isExpanded) ...[
            const Divider(height: 1),
            _buildProductTable(context),
            Padding(
              padding: const EdgeInsets.all(8),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('إضافة منتج'),
                  onPressed: onAddProduct,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final icons = {
      'Meals': Icons.restaurant,
      'Appetizers': Icons.kitchen,
      'Pizza': Icons.local_pizza,
      'Lebanese Crepe': Icons.cake,
      'Syrian Sandwiches': Icons.bakery_dining,
      'Fatta': Icons.rice_bowl,
      'Burger': Icons.lunch_dining,
      'Pasta': Icons.dining,
      'Arabic': Icons.auto_awesome,
      'Weights': Icons.monitor_weight,
    };
    final icon = icons.entries
        .firstWhere(
          (e) => category.name.toLowerCase().contains(e.key.toLowerCase()),
          orElse: () => const MapEntry('', Icons.fastfood),
        )
        .value;

    return InkWell(
      onTap: () => onToggle(!isExpanded),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        color: AppTheme.primaryColor.withAlpha(10),
        child: Row(
          children: [
            Icon(icon, color: AppTheme.primaryColor, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    category.nameAr,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  Text(
                    '${category.name} • ${products.length} منتج',
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            _buildOrderBadge(),
            const SizedBox(width: 12),
            Icon(
              isExpanded ? Icons.expand_less : Icons.expand_more,
              color: AppTheme.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOrderBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: AppTheme.accentColor.withAlpha(20),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        'ترتيب ${category.orderIndex}',
        style: const TextStyle(
          color: AppTheme.accentColor,
          fontSize: 11,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  Widget _buildProductTable(BuildContext context) {
    if (products.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(
          child: Text(
            'لا توجد منتجات في هذا القسم',
            style: TextStyle(color: AppTheme.textSecondary),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 600) {
          return _buildCardList();
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: _buildCustomTable(),
        );
      },
    );
  }

  Widget _buildCustomTable() {
    return IntrinsicWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildTableHeader(),
          ...List.generate(products.length, (index) => _buildProductRow(index)),
        ],
      ),
    );
  }

  Widget _buildTableHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: Colors.grey.withAlpha(20)),
      child: const Row(
        children: [
          SizedBox(
            width: 40,
            child: Text('#', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          Expanded(
            flex: 3,
            child: Text(
              'المنتج',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          Expanded(
            flex: 4,
            child: Text('السعر', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          SizedBox(
            width: 110,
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

  Widget _buildProductRow(int index) {
    final product = products[index];
    final isInactive = !product.isActive;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isInactive
            ? AppTheme.errorColor.withAlpha(8)
            : (index.isEven ? Colors.grey.withAlpha(8) : null),
        border: Border(
          bottom: BorderSide(color: Colors.grey.withAlpha(25)),
          right: isInactive
              ? const BorderSide(color: AppTheme.errorColor, width: 3)
              : BorderSide.none,
        ),
      ),
      child: Row(
        children: [
          SizedBox(width: 40, child: Text('${index + 1}')),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  product.nameAr,
                  style: TextStyle(
                    fontWeight: FontWeight.w500,
                    color: isInactive ? AppTheme.textSecondary : null,
                    decoration: isInactive ? TextDecoration.lineThrough : null,
                  ),
                ),
                Text(
                  product.name,
                  style: const TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          Expanded(flex: 4, child: _buildPriceCell(product)),
          SizedBox(width: 110, child: Center(child: _buildStatusRow(product))),
          SizedBox(
            width: 100,
            child: Center(child: _buildActionButtons(product)),
          ),
        ],
      ),
    );
  }

  Widget _buildPriceCell(Product product) {
    if (product.sizes.length > 1) {
      return Wrap(
        spacing: 8,
        runSpacing: 4,
        children: product.sizes
            .map(
              (s) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.primaryColor.withAlpha(13),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '${s.nameAr}: ${s.price.toStringAsFixed(0)}',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            )
            .toList(),
      );
    }
    if (product.type == ProductType.weight) {
      return Text(
        '${Formatters.formatCurrencyShort(product.displayPrice)} / كيلو',
        style: const TextStyle(
          fontWeight: FontWeight.w500,
          color: Colors.purple,
        ),
      );
    }
    return Text(
      Formatters.formatCurrencyShort(product.displayPrice),
      style: const TextStyle(fontWeight: FontWeight.w500),
    );
  }

  Widget _buildStatusRow(Product product) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!product.isActive)
          const Icon(
            Icons.visibility_off,
            color: AppTheme.errorColor,
            size: 16,
          ),
        if (!product.isAvailable)
          const Icon(Icons.block, color: AppTheme.warningColor, size: 16),
        _buildStatusBadge(product.isActive && product.isAvailable),
      ],
    );
  }

  Widget _buildStatusBadge(bool active) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: active
            ? AppTheme.successColor.withAlpha(20)
            : AppTheme.errorColor.withAlpha(20),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        active ? 'نشط' : 'غير نشط',
        style: TextStyle(
          color: active ? AppTheme.successColor : AppTheme.errorColor,
          fontSize: 11,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  Widget _buildActionButtons(Product product) {
    if (!product.isActive) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(
              Icons.restore,
              size: 18,
              color: AppTheme.successColor,
            ),
            tooltip: 'إعادة تفعيل',
            onPressed: () => onReactivate(product),
          ),
          IconButton(
            icon: const Icon(Icons.edit, size: 18, color: AppTheme.accentColor),
            tooltip: 'تعديل',
            onPressed: () => onEdit(product),
          ),
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: const Icon(Icons.edit, size: 18, color: AppTheme.accentColor),
          tooltip: 'تعديل',
          onPressed: () => onEdit(product),
        ),
        IconButton(
          icon: const Icon(Icons.delete, size: 18, color: AppTheme.errorColor),
          tooltip: 'حذف',
          onPressed: () => onDelete(product),
        ),
      ],
    );
  }

  Widget _buildCardList() {
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: products.length,
      itemBuilder: (context, index) {
        final product = products[index];
        final prices = product.sizes
            .map((s) => '${s.nameAr}: ${s.price.toStringAsFixed(0)}')
            .join(' | ');
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: ListTile(
            dense: true,
            title: Text(
              product.nameAr,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            subtitle: Text(
              '${product.name}\n${prices.isNotEmpty ? prices : Formatters.formatCurrencyShort(product.displayPrice)}',
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 12,
              ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!product.isActive)
                  IconButton(
                    icon: const Icon(
                      Icons.restore,
                      size: 16,
                      color: AppTheme.successColor,
                    ),
                    tooltip: 'إعادة تفعيل',
                    onPressed: () => onReactivate(product),
                  ),
                IconButton(
                  icon: const Icon(
                    Icons.edit,
                    size: 16,
                    color: AppTheme.accentColor,
                  ),
                  onPressed: () => onEdit(product),
                ),
                if (product.isActive)
                  IconButton(
                    icon: const Icon(
                      Icons.delete,
                      size: 16,
                      color: AppTheme.errorColor,
                    ),
                    onPressed: () => onDelete(product),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

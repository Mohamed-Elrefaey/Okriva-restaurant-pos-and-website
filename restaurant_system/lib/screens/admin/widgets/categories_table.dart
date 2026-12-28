import 'package:flutter/material.dart';
import 'package:quickserve_shared/models/category_model.dart';
import 'package:quickserve_shared/utils/app_theme.dart';

class CategoriesTable extends StatelessWidget {
  final List<Category> categories;
  final Map<String, int> productCounts;
  final int sortColumn;
  final bool sortAscending;
  final DataColumnSortCallback onSort;
  final void Function(Category) onEdit;
  final void Function(Category) onDelete;
  final bool reorderEnabled;
  final void Function(int oldIndex, int newIndex)? onReorder;

  const CategoriesTable({
    super.key,
    required this.categories,
    required this.productCounts,
    required this.sortColumn,
    required this.sortAscending,
    required this.onSort,
    required this.onEdit,
    required this.onDelete,
    this.reorderEnabled = false,
    this.onReorder,
  });

  @override
  Widget build(BuildContext context) {
    if (reorderEnabled) return _buildReorderableList(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth > 800;
        if (isWide) {
          return _buildDataTable(context);
        }
        return _buildCardList(context);
      },
    );
  }

  Widget _buildReorderableList(BuildContext context) {
    return ReorderableListView.builder(
      itemCount: categories.length,
      // onReorderItem already adjusts newIndex for the removed item,
      // so no manual `newIndex -= 1` is needed (onReorder is deprecated).
      onReorderItem: (oldIndex, newIndex) {
        onReorder?.call(oldIndex, newIndex);
      },
      itemBuilder: (context, index) {
        final cat = categories[index];
        final count = productCounts[cat.id] ?? 0;
        return Card(
          key: ValueKey(cat.id),
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: ListTile(
            leading: ReorderableDragStartListener(
              index: index,
              child: const Icon(
                Icons.drag_handle,
                color: AppTheme.textSecondary,
              ),
            ),
            title: Text(
              cat.nameAr,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            subtitle: Text('${cat.name} • $count منتج'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!cat.isActive)
                  const Padding(
                    padding: EdgeInsets.only(left: 4),
                    child: Icon(
                      Icons.visibility_off,
                      color: AppTheme.errorColor,
                      size: 18,
                    ),
                  ),
                IconButton(
                  icon: const Icon(
                    Icons.edit,
                    size: 18,
                    color: AppTheme.accentColor,
                  ),
                  onPressed: () => onEdit(cat),
                ),
                IconButton(
                  icon: const Icon(
                    Icons.delete,
                    size: 18,
                    color: AppTheme.errorColor,
                  ),
                  onPressed: () => onDelete(cat),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildDataTable(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        sortColumnIndex: sortColumn,
        sortAscending: sortAscending,
        headingRowColor: WidgetStateProperty.all(
          AppTheme.primaryColor.withAlpha(20),
        ),
        horizontalMargin: 0,
        columnSpacing: 16,
        columns: [
          const DataColumn(
            label: Text('#', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          DataColumn(
            label: const Text(
              'القسم (عربي)',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            onSort: (col, asc) => onSort(col, asc),
          ),
          DataColumn(
            label: const Text(
              'القسم (إنجليزي)',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            onSort: (col, asc) => onSort(col, asc),
          ),
          DataColumn(
            label: const Text(
              'عدد المنتجات',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            numeric: true,
            onSort: (col, asc) => onSort(col, asc),
          ),
          DataColumn(
            label: const Text(
              'الترتيب',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            numeric: true,
            onSort: (col, asc) => onSort(col, asc),
          ),
          DataColumn(
            label: const Text(
              'الحالة',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            onSort: (col, asc) => onSort(col, asc),
          ),
          const DataColumn(
            label: Text(
              'الإجراءات',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
        rows: List.generate(categories.length, (index) {
          final cat = categories[index];
          final count = productCounts[cat.id] ?? 0;
          return DataRow(
            color: WidgetStateProperty.resolveWith<Color?>(
              (states) => index.isEven ? Colors.grey.withAlpha(10) : null,
            ),
            cells: [
              DataCell(Text('${index + 1}')),
              DataCell(
                Text(
                  cat.nameAr,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
              DataCell(Text(cat.name)),
              DataCell(Text('$count', textAlign: TextAlign.center)),
              DataCell(Text('${cat.orderIndex}', textAlign: TextAlign.center)),
              DataCell(_buildStatusBadge(cat.isActive)),
              DataCell(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(
                        Icons.edit,
                        size: 18,
                        color: AppTheme.accentColor,
                      ),
                      tooltip: 'تعديل',
                      onPressed: () => onEdit(cat),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.delete,
                        size: 18,
                        color: AppTheme.errorColor,
                      ),
                      tooltip: 'حذف',
                      onPressed: () => onDelete(cat),
                    ),
                  ],
                ),
              ),
            ],
          );
        }),
      ),
    );
  }

  Widget _buildCardList(BuildContext context) {
    return ListView.builder(
      itemCount: categories.length,
      itemBuilder: (context, index) {
        final cat = categories[index];
        final count = productCounts[cat.id] ?? 0;
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: cat.isActive
                  ? AppTheme.successColor.withAlpha(26)
                  : AppTheme.errorColor.withAlpha(26),
              child: Text(
                cat.nameAr.substring(0, 1),
                style: TextStyle(
                  color: cat.isActive
                      ? AppTheme.successColor
                      : AppTheme.errorColor,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            title: Text(cat.nameAr),
            subtitle: Text(
              '${cat.name} • $count منتج • ترتيب ${cat.orderIndex}',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!cat.isActive)
                  const Icon(
                    Icons.visibility_off,
                    color: AppTheme.errorColor,
                    size: 18,
                  ),
                IconButton(
                  icon: const Icon(
                    Icons.edit,
                    size: 18,
                    color: AppTheme.accentColor,
                  ),
                  onPressed: () => onEdit(cat),
                ),
                IconButton(
                  icon: const Icon(
                    Icons.delete,
                    size: 18,
                    color: AppTheme.errorColor,
                  ),
                  onPressed: () => onDelete(cat),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildStatusBadge(bool isActive) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: isActive
            ? AppTheme.successColor.withAlpha(26)
            : AppTheme.errorColor.withAlpha(26),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        isActive ? 'نشط' : 'غير نشط',
        style: TextStyle(
          color: isActive ? AppTheme.successColor : AppTheme.errorColor,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

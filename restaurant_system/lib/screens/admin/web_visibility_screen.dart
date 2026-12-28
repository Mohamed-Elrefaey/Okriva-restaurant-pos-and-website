import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';
import 'package:quickserve_shared/widgets/branch_aware_state.dart';
import '../../services/restaurant_api_service.dart';

/// Controls which catalog items appear on the customer website, independently of
/// the POS. Hiding something here never removes it from the cashier menu — that
/// is what `isActive` does, and it stays untouched.
class WebVisibilityScreen extends StatefulWidget {
  const WebVisibilityScreen({super.key});

  @override
  State<WebVisibilityScreen> createState() => _WebVisibilityScreenState();
}

enum _VisFilter { all, shown, hidden }

class _WebVisibilityScreenState extends State<WebVisibilityScreen>
    with BranchAwareState<WebVisibilityScreen> {
  final _searchController = TextEditingController();

  List<_VisCategory> _categories = [];
  List<_VisExtra> _extras = [];

  bool _loading = true;
  bool _refreshing = false;
  String? _error;

  /// "type:id" keys with an in-flight write, so each row can show its own spinner.
  final Set<String> _pending = {};

  String _search = '';
  _VisFilter _filter = _VisFilter.all;

  @override
  bool get reloadOnFirstAttach => true;

  @override
  void onBranchChanged(String branchId) => _load();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  // ── Data ────────────────────────────────────────────────────────────────

  Future<void> _load() async {
    final hadData = _categories.isNotEmpty || _extras.isNotEmpty;
    setState(() {
      if (hadData) {
        _refreshing = true;
      } else {
        _loading = true;
      }
      _error = null;
    });
    try {
      final api = context.read<RestaurantApiService>();
      final data = await api.getWebVisibility();
      if (!mounted) return;
      setState(() {
        _categories = ((data['categories'] as List?) ?? [])
            .map((c) => _VisCategory.fromJson(c as Map<String, dynamic>))
            .toList();
        _extras = ((data['extras'] as List?) ?? [])
            .map((e) => _VisExtra.fromJson(e as Map<String, dynamic>))
            .toList();
        _loading = false;
        _refreshing = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        _error = e.toString();
      });
    }
  }

  /// Applies [items] optimistically, then reverts the whole batch if the write
  /// fails. A full tree refetch on every switch would make the screen feel
  /// broken on a large catalog, so the local state leads and the server confirms.
  Future<void> _apply(List<_VisChange> changes) async {
    if (changes.isEmpty) return;
    final keys = changes.map((c) => '${c.type}:${c.id}').toSet();

    setState(() {
      for (final c in changes) {
        _setLocal(c.type, c.id, c.value);
      }
      _pending.addAll(keys);
    });

    final api = context.read<RestaurantApiService>();
    final ok = await api.setWebVisibility(
      changes
          .map((c) => {'type': c.type, 'id': c.id, 'showOnWeb': c.value})
          .toList(),
    );
    if (!mounted) return;

    if (ok) {
      setState(() => _pending.removeAll(keys));
      // Keep the products/categories admin screens from showing stale flags.
      unawaited(context.read<ProductsProvider>().loadData());
    } else {
      setState(() {
        for (final c in changes) {
          _setLocal(c.type, c.id, !c.value);
        }
        _pending.removeAll(keys);
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('تعذر حفظ التغيير — تحقق من الاتصال'),
          backgroundColor: AppTheme.errorColor,
          action: SnackBarAction(
            label: 'إعادة المحاولة',
            textColor: Colors.white,
            onPressed: () => _apply(changes),
          ),
        ),
      );
    }
  }

  void _setLocal(String type, String id, bool value) {
    switch (type) {
      case 'category':
        for (final c in _categories) {
          if (c.id == id) c.showOnWeb = value;
        }
      case 'product':
        for (final c in _categories) {
          for (final p in c.products) {
            if (p.id == id) p.showOnWeb = value;
          }
        }
      case 'size':
        for (final c in _categories) {
          for (final p in c.products) {
            for (final s in p.sizes) {
              if (s.id == id) s.showOnWeb = value;
            }
          }
        }
      case 'extra':
        for (final e in _extras) {
          if (e.id == id) e.showOnWeb = value;
        }
    }
  }

  // ── Filtering ───────────────────────────────────────────────────────────

  bool _matchesFilter(bool showOnWeb) => switch (_filter) {
    _VisFilter.all => true,
    _VisFilter.shown => showOnWeb,
    _VisFilter.hidden => !showOnWeb,
  };

  bool _matchesSearch(String name, String nameAr) {
    if (_search.isEmpty) return true;
    final q = _search.toLowerCase();
    return nameAr.toLowerCase().contains(q) || name.toLowerCase().contains(q);
  }

  /// Categories with their products narrowed to the current search + filter.
  /// A category is kept when it matches itself (so an empty one stays reachable)
  /// or when any of its products match.
  List<_VisCategory> get _visibleTree {
    final result = <_VisCategory>[];
    for (final c in _categories) {
      final catMatches = _matchesSearch(c.name, c.nameAr);
      final products = c.products
          .where(
            (p) =>
                (catMatches || _matchesSearch(p.name, p.nameAr)) &&
                _matchesFilter(p.showOnWeb),
          )
          .toList();
      final keepForSelf = catMatches && _matchesFilter(c.showOnWeb);
      if (products.isNotEmpty || keepForSelf) {
        result.add(c.withProducts(products));
      }
    }
    return result;
  }

  List<_VisExtra> get _visibleExtras => _extras
      .where(
        (e) => _matchesSearch(e.name, e.nameAr) && _matchesFilter(e.showOnWeb),
      )
      .toList();

  // ── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return BranchAwareScaffold(bodyBuilder: (_) => _buildBody(context));
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _categories.isEmpty && _extras.isEmpty) {
      return _buildError();
    }

    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          if (_refreshing) const LinearProgressIndicator(minHeight: 2),
          _buildToolbar(),
          _buildSummary(),
          const TabBar(
            tabs: [
              Tab(text: 'قائمة الموقع'),
              Tab(text: 'الإضافات العامة'),
            ],
          ),
          Expanded(
            child: TabBarView(children: [_buildTreeTab(), _buildExtrasTab()]),
          ),
        ],
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off,
              size: 56,
              color: AppTheme.textSecondary,
            ),
            const SizedBox(height: 12),
            const Text(
              'يتطلب اتصالاً بالسيرفر — إعدادات الظهور لا تُحفظ محلياً',
              textAlign: TextAlign.center,
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              _error ?? '',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              label: const Text('إعادة المحاولة'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToolbar() {
    final search = TextField(
      controller: _searchController,
      onChanged: (v) => setState(() => _search = v.trim()),
      decoration: InputDecoration(
        hintText: 'بحث في الأصناف والمنتجات والإضافات...',
        prefixIcon: const Icon(Icons.search, size: 20),
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        suffixIcon: _search.isEmpty
            ? null
            : IconButton(
                icon: const Icon(Icons.clear, size: 18),
                onPressed: () {
                  _searchController.clear();
                  setState(() => _search = '');
                },
              ),
      ),
    );

    final chips = Wrap(
      spacing: 6,
      children: [
        for (final entry in const [
          (_VisFilter.all, 'الكل'),
          (_VisFilter.shown, 'المتاح فقط'),
          (_VisFilter.hidden, 'غير المتاح فقط'),
        ])
          FilterChip(
            label: Text(entry.$2),
            selected: _filter == entry.$1,
            onSelected: (_) => setState(() => _filter = entry.$1),
          ),
      ],
    );

    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: 'تحديث',
          onPressed: _refreshing ? null : _load,
        ),
        PopupMenuButton<bool>(
          tooltip: 'إجراءات جماعية',
          icon: const Icon(Icons.more_vert),
          onSelected: _confirmBulkAll,
          itemBuilder: (_) => const [
            PopupMenuItem(value: true, child: Text('إتاحة كل شيء على الموقع')),
            PopupMenuItem(
              value: false,
              child: Text('جعل كل شيء غير متاح على الموقع'),
            ),
          ],
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 800) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: search),
                    actions,
                  ],
                ),
                const SizedBox(height: 8),
                chips,
              ],
            );
          }
          return Row(
            children: [
              SizedBox(width: 320, child: search),
              const SizedBox(width: 12),
              chips,
              const Spacer(),
              actions,
            ],
          );
        },
      ),
    );
  }

  Widget _buildSummary() {
    final products = _categories.expand((c) => c.products).toList();
    final sizes = products.expand((p) => p.sizes).toList();

    Widget chip(String label) => Chip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            chip(
              'الأصناف الظاهرة: ${_categories.where((c) => c.showOnWeb).length}/${_categories.length}',
            ),
            chip(
              'المنتجات المتاحة: ${products.where((p) => p.showOnWeb).length}/${products.length}',
            ),
            if (sizes.isNotEmpty)
              chip(
                'الأحجام: ${sizes.where((s) => s.showOnWeb).length}/${sizes.length}',
              ),
            chip(
              'الإضافات: ${_extras.where((e) => e.showOnWeb).length}/${_extras.length}',
            ),
          ],
        ),
      ),
    );
  }

  // ── Tree tab ────────────────────────────────────────────────────────────

  Widget _buildTreeTab() {
    if (_categories.isEmpty) {
      return const _EmptyState(
        icon: Icons.category_outlined,
        message: 'لا توجد أصناف أو منتجات بعد',
      );
    }
    final tree = _visibleTree;
    if (tree.isEmpty) {
      return _EmptyState(
        icon: Icons.search_off,
        message: _search.isEmpty
            ? 'لا توجد نتائج بهذا الفلتر'
            : 'لا توجد نتائج للبحث "$_search"',
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: tree.length,
      itemBuilder: (context, i) => _buildCategoryTile(tree[i]),
    );
  }

  Widget _buildCategoryTile(_VisCategory cat) {
    final shown = cat.products.where((p) => p.showOnWeb).length;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: ExpansionTile(
        // Expand automatically while searching so matches are visible.
        initiallyExpanded: _search.isNotEmpty,
        leading: const Icon(Icons.category),
        title: Row(
          children: [
            Flexible(
              child: Text(
                cat.nameAr.isEmpty ? cat.name : cat.nameAr,
                style: const TextStyle(fontWeight: FontWeight.bold),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (!cat.isActive) ...[
              const SizedBox(width: 6),
              const _Badge('مخفي من الكاشير', AppTheme.warningColor),
            ],
          ],
        ),
        subtitle: Text('$shown/${cat.products.length} منتج متاح على الموقع'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (cat.products.isNotEmpty)
              PopupMenuButton<bool>(
                tooltip: 'كل منتجات الصنف',
                icon: const Icon(Icons.playlist_add_check, size: 20),
                onSelected: (value) => _apply([
                  for (final p in cat.products)
                    if (p.showOnWeb != value)
                      _VisChange('product', p.id, value),
                ]),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: true, child: Text('إتاحة كل المنتجات')),
                  PopupMenuItem(
                    value: false,
                    child: Text('جعل كل المنتجات غير متاحة'),
                  ),
                ],
              ),
            _VisSwitch(
              value: cat.showOnWeb,
              busy: _pending.contains('category:${cat.id}'),
              onChanged: (v) => _apply([_VisChange('category', cat.id, v)]),
            ),
          ],
        ),
        children: [
          if (cat.products.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'لا توجد منتجات في هذا الصنف',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            )
          else
            // Children stay interactive — the flags are independent — but a
            // hidden category means none of them reach the site right now.
            Opacity(
              opacity: cat.showOnWeb ? 1 : 0.45,
              child: Column(
                children: [
                  if (!cat.showOnWeb)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 4),
                      child: _Badge(
                        'الصنف مخفي — منتجاته لا تظهر على الموقع',
                        AppTheme.textSecondary,
                      ),
                    ),
                  for (final p in cat.products) _buildProductRow(p),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildProductRow(_VisProduct p) {
    final allSizesHidden =
        p.sizes.isNotEmpty && p.sizes.every((s) => !s.showOnWeb);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          dense: true,
          contentPadding: const EdgeInsetsDirectional.only(start: 32, end: 8),
          title: Row(
            children: [
              Flexible(
                child: Text(
                  p.nameAr.isEmpty ? p.name : p.nameAr,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (allSizesHidden) ...[
                const SizedBox(width: 6),
                const Tooltip(
                  message:
                      'كل الأحجام مخفية — المنتج سيظهر «غير متاح» على الموقع',
                  child: Icon(
                    Icons.warning_amber,
                    size: 18,
                    color: AppTheme.warningColor,
                  ),
                ),
              ],
            ],
          ),
          subtitle: Wrap(
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${p.price.toStringAsFixed(0)} ج.م',
                style: const TextStyle(fontSize: 12),
              ),
              if (!p.isActive)
                const _Badge('مخفي من الكاشير', AppTheme.warningColor),
              if (!p.isAvailable)
                const _Badge('غير متوفر', AppTheme.errorColor),
            ],
          ),
          trailing: _VisSwitch(
            value: p.showOnWeb,
            busy: _pending.contains('product:${p.id}'),
            onChanged: (v) => _apply([_VisChange('product', p.id, v)]),
          ),
        ),
        if (p.sizes.isNotEmpty)
          Padding(
            padding: const EdgeInsetsDirectional.only(
              start: 48,
              end: 16,
              bottom: 10,
            ),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final s in p.sizes)
                  FilterChip(
                    label: Text(
                      '${s.nameAr.isEmpty ? s.name : s.nameAr} · ${s.price.toStringAsFixed(0)}',
                      style: const TextStyle(fontSize: 11),
                    ),
                    selected: s.showOnWeb,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onSelected: _pending.contains('size:${s.id}')
                        ? null
                        : (v) => _apply([_VisChange('size', s.id, v)]),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  // ── Extras tab ──────────────────────────────────────────────────────────

  Widget _buildExtrasTab() {
    if (_extras.isEmpty) {
      return const _EmptyState(
        icon: Icons.add_circle_outline,
        message: 'لا توجد إضافات عامة بعد',
      );
    }
    final extras = _visibleExtras;

    return Column(
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Row(
            children: [
              Icon(Icons.info_outline, size: 16, color: AppTheme.textSecondary),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                  'الإضافات عامة للفرع — إخفاؤها يخفيها من كل المنتجات على الموقع',
                  style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: extras.isEmpty
              ? _EmptyState(
                  icon: Icons.search_off,
                  message: _search.isEmpty
                      ? 'لا توجد نتائج بهذا الفلتر'
                      : 'لا توجد نتائج للبحث "$_search"',
                )
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: extras.length,
                  itemBuilder: (context, i) {
                    final e = extras[i];
                    return Card(
                      margin: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 3,
                      ),
                      child: ListTile(
                        dense: true,
                        title: Text(e.nameAr.isEmpty ? e.name : e.nameAr),
                        subtitle: Wrap(
                          spacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '+${e.price.toStringAsFixed(0)} ج.م',
                              style: const TextStyle(fontSize: 12),
                            ),
                            if (!e.isActive)
                              const _Badge(
                                'مخفي من الكاشير',
                                AppTheme.warningColor,
                              ),
                          ],
                        ),
                        trailing: _VisSwitch(
                          value: e.showOnWeb,
                          busy: _pending.contains('extra:${e.id}'),
                          onChanged: (v) =>
                              _apply([_VisChange('extra', e.id, v)]),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // ── Bulk ────────────────────────────────────────────────────────────────

  Future<void> _confirmBulkAll(bool value) async {
    final changes = <_VisChange>[
      for (final c in _categories) ...[
        if (c.showOnWeb != value) _VisChange('category', c.id, value),
        for (final p in c.products) ...[
          if (p.showOnWeb != value) _VisChange('product', p.id, value),
          for (final s in p.sizes)
            if (s.showOnWeb != value) _VisChange('size', s.id, value),
        ],
      ],
      for (final e in _extras)
        if (e.showOnWeb != value) _VisChange('extra', e.id, value),
    ];

    if (changes.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('لا يوجد ما يتغير')));
      return;
    }

    final productCount = changes.where((c) => c.type == 'product').length;
    final message = value
        ? 'سيتم إتاحة $productCount منتجاً على الموقع (بالإضافة إلى الأصناف والأحجام والإضافات).'
        : 'سيتم جعل $productCount منتجاً غير متاح — لن يستطيع العملاء طلب أي منتج من الموقع.';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(value ? 'إظهار كل شيء' : 'إخفاء كل شيء'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: value
                ? null
                : ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.errorColor,
                    foregroundColor: Colors.white,
                  ),
            child: const Text('تأكيد'),
          ),
        ],
      ),
    );
    if (ok == true) await _apply(changes);
  }
}

// ── Small widgets ─────────────────────────────────────────────────────────

class _VisSwitch extends StatelessWidget {
  final bool value;
  final bool busy;
  final ValueChanged<bool> onChanged;

  const _VisSwitch({
    required this.value,
    required this.busy,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    if (busy) {
      return const SizedBox(
        width: 24,
        height: 24,
        child: Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    return Switch(value: value, onChanged: onChanged);
  }
}

class _Badge extends StatelessWidget {
  final String label;
  final Color color;
  const _Badge(this.label, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String message;
  const _EmptyState({required this.icon, required this.message});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: AppTheme.textSecondary),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppTheme.textSecondary),
          ),
        ],
      ),
    );
  }
}

// ── View models ───────────────────────────────────────────────────────────
// Deliberately local rather than the shared Product/Category models: this
// screen must render rows that are inactive on the POS and carry per-size
// flags, neither of which ProductsProvider keeps.

class _VisChange {
  final String type;
  final String id;
  final bool value;
  const _VisChange(this.type, this.id, this.value);
}

class _VisCategory {
  final String id;
  final String name;
  final String nameAr;
  final bool isActive;
  bool showOnWeb;
  final List<_VisProduct> products;

  _VisCategory({
    required this.id,
    required this.name,
    required this.nameAr,
    required this.isActive,
    required this.showOnWeb,
    required this.products,
  });

  factory _VisCategory.fromJson(Map<String, dynamic> j) => _VisCategory(
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    nameAr: j['nameAr'] as String? ?? '',
    isActive: j['isActive'] as bool? ?? true,
    showOnWeb: j['showOnWeb'] as bool? ?? true,
    products: ((j['products'] as List?) ?? [])
        .map((p) => _VisProduct.fromJson(p as Map<String, dynamic>))
        .toList(),
  );

  /// A filtered view that keeps sharing the same product instances, so an
  /// optimistic flip on the source list shows through immediately.
  _VisCategory withProducts(List<_VisProduct> filtered) => _VisCategory(
    id: id,
    name: name,
    nameAr: nameAr,
    isActive: isActive,
    showOnWeb: showOnWeb,
    products: filtered,
  );
}

class _VisProduct {
  final String id;
  final String name;
  final String nameAr;
  final double price;
  final bool isActive;
  final bool isAvailable;
  bool showOnWeb;
  final List<_VisSize> sizes;

  _VisProduct({
    required this.id,
    required this.name,
    required this.nameAr,
    required this.price,
    required this.isActive,
    required this.isAvailable,
    required this.showOnWeb,
    required this.sizes,
  });

  factory _VisProduct.fromJson(Map<String, dynamic> j) => _VisProduct(
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    nameAr: j['nameAr'] as String? ?? '',
    price: (j['price'] as num?)?.toDouble() ?? 0,
    isActive: j['isActive'] as bool? ?? true,
    isAvailable: j['isAvailable'] as bool? ?? true,
    showOnWeb: j['showOnWeb'] as bool? ?? true,
    sizes: ((j['sizes'] as List?) ?? [])
        .map((s) => _VisSize.fromJson(s as Map<String, dynamic>))
        .toList(),
  );
}

class _VisSize {
  final String id;
  final String name;
  final String nameAr;
  final double price;
  bool showOnWeb;

  _VisSize({
    required this.id,
    required this.name,
    required this.nameAr,
    required this.price,
    required this.showOnWeb,
  });

  factory _VisSize.fromJson(Map<String, dynamic> j) => _VisSize(
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    nameAr: j['nameAr'] as String? ?? '',
    price: (j['price'] as num?)?.toDouble() ?? 0,
    showOnWeb: j['showOnWeb'] as bool? ?? true,
  );
}

class _VisExtra {
  final String id;
  final String name;
  final String nameAr;
  final double price;
  final bool isActive;
  bool showOnWeb;

  _VisExtra({
    required this.id,
    required this.name,
    required this.nameAr,
    required this.price,
    required this.isActive,
    required this.showOnWeb,
  });

  factory _VisExtra.fromJson(Map<String, dynamic> j) => _VisExtra(
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    nameAr: j['nameAr'] as String? ?? '',
    price: (j['price'] as num?)?.toDouble() ?? 0,
    isActive: j['isActive'] as bool? ?? true,
    showOnWeb: j['showOnWeb'] as bool? ?? true,
  );
}

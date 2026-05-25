import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';
import 'package:restaurant_system/services/local_database.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';

class AreasScreen extends StatefulWidget {
  const AreasScreen({super.key});
  @override
  State<AreasScreen> createState() => _AreasScreenState();
}

class _AreasScreenState extends State<AreasScreen> {
  List<Area> _areas = [];
  List<Area> _filteredAreas = [];
  bool _isLoading = false;
  final _searchController = TextEditingController();
  String _searchFilter = '';
  BranchProvider? _branchProvider;
  String? _lastBranchId;

  @override
  void initState() {
    super.initState();
    _loadAreas();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bp = Provider.of<BranchProvider>(context, listen: false);
    if (_branchProvider != bp) {
      _branchProvider?.removeListener(_onBranchChanged);
      _branchProvider = bp;
      _branchProvider!.addListener(_onBranchChanged);
      _lastBranchId = bp.currentBranchId;
    }
  }

  void _onBranchChanged() {
    final id = _branchProvider?.currentBranchId;
    if (id == null || id == _lastBranchId) return;
    _lastBranchId = id;
    if (mounted) _loadAreas();
  }

  @override
  void dispose() {
    _branchProvider?.removeListener(_onBranchChanged);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadAreas() async {
    final branchId = context.read<BranchProvider>().currentBranchId;
    if (branchId == null) return;

    final restaurantId = await LocalDatabase.resolveRestaurantId();
    final rows = restaurantId != null
        ? await LocalDatabase.getLocalAreas(restaurantId)
        : <Map<String, dynamic>>[];

    if (!mounted) return;
    setState(() {
      if (rows.isNotEmpty) {
        _areas = rows.map((r) => Area(
          id: r['id'] as String? ?? '',
          name: r['name'] as String? ?? '',
          nameAr: r['name_ar'] as String? ?? r['name'] as String? ?? '',
          deliveryFee: (r['delivery_fee'] as num?)?.toDouble() ?? 0,
          minOrder: (r['min_order'] as num?)?.toDouble() ?? 0,
          estimatedTime: (r['estimated_time'] as int?) ?? 30,
          isActive: (r['is_active'] as int?) == 1,
        )).toList();
        _applyFilter();
      }
      _isLoading = false;
    });

    _refreshAreasInBackground(branchId);
  }

  Future<void> _refreshAreasInBackground(String branchId) async {
    try {
      final api = context.read<RestaurantApiService>();
      final areas = await api.getBranchAreas(branchId)
          .timeout(const Duration(seconds: 5));
      if (!mounted) return;
      setState(() {
        _areas = areas;
        _applyFilter();
      });
    } catch (_) {}
  }

  void _applyFilter() {
    if (_searchFilter.isEmpty) {
      _filteredAreas = List.from(_areas);
    } else {
      final q = _searchFilter.toLowerCase();
      _filteredAreas = _areas
          .where(
            (a) =>
                a.nameAr.toLowerCase().contains(q) ||
                a.name.toLowerCase().contains(q),
          )
          .toList();
    }
  }

  @override
  Widget build(BuildContext context) {
    return BranchAwareScaffold(bodyBuilder: (branchId) => _buildContent(branchId));
  }

  Widget _buildContent(String branchId) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.black12)),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 600) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'المناطق (${_filteredAreas.length})',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const Spacer(),
                        FloatingActionButton.small(
                          heroTag: 'add_area',
                          onPressed: () => _showAreaDialog(context, branchId: branchId),
                          child: const Icon(Icons.add),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _buildSearchField(),
                  ],
                );
              }
              return Row(
                children: [
                  Text(
                    'المناطق (${_filteredAreas.length})',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(width: 260, child: _buildSearchField()),
                  const Spacer(),
                  FloatingActionButton.small(
                    heroTag: 'add_area',
                    onPressed: () => _showAreaDialog(context, branchId: branchId),
                    child: const Icon(Icons.add),
                  ),
                ],
              );
            },
          ),
        ),
        if (_filteredAreas.isEmpty)
          const Expanded(
            child: Center(
              child: Text(
                'لا توجد مناطق',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          Expanded(
            child: RefreshIndicator(
              onRefresh: _loadAreas,
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                itemCount: _filteredAreas.length,
                itemBuilder: (context, index) {
                  final area = _filteredAreas[index];
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: AppTheme.secondaryColor.withAlpha(26),
                        child: Icon(
                          Icons.location_on,
                          color: area.isActive
                              ? AppTheme.secondaryColor
                              : AppTheme.textSecondary,
                        ),
                      ),
                      title: Row(
                        children: [
                          Text(
                            area.nameAr,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          if (!area.isActive) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.red.withAlpha(26),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Text(
                                'غير نشط',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: Colors.red,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'رسوم التوصيل: ${area.deliveryFee.toStringAsFixed(0)} ج.م  |  الحد الأدنى: ${area.minOrder.toStringAsFixed(0)} ج.م',
                            style: const TextStyle(fontSize: 12),
                          ),
                          Text(
                            'الوقت المتوقع: ${area.estimatedTime} دقيقة',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: Icon(
                              area.isActive
                                  ? Icons.visibility
                                  : Icons.visibility_off,
                              color: area.isActive
                                  ? Colors.green
                                  : AppTheme.textSecondary,
                              size: 20,
                            ),
                            onPressed: () => _toggleActive(area),
                            tooltip: area.isActive ? 'تعطيل' : 'تفعيل',
                          ),
                          PopupMenuButton<String>(
                            onSelected: (value) {
                              switch (value) {
                                case 'edit':
                                  _showAreaDialog(context, area: area, branchId: branchId);
                                case 'delete':
                                  _confirmDelete(context, area.id);
                              }
                            },
                            itemBuilder: (_) => [
                              const PopupMenuItem(
                                value: 'edit',
                                child: Text('تعديل'),
                              ),
                              const PopupMenuItem(
                                value: 'delete',
                                child: Text('حذف'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
      ],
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
                  setState(() {
                    _searchFilter = '';
                    _applyFilter();
                  });
                },
              )
            : null,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        isDense: true,
      ),
      onChanged: (v) => setState(() {
        _searchFilter = v;
        _applyFilter();
      }),
    );
  }

  void _toggleActive(Area area) async {
    final branchId = context.read<BranchProvider>().currentBranchId;
    if (branchId == null) return;
    try {
      final api = context.read<RestaurantApiService>();
      await api.updateBranchArea(branchId, area.id, {'isActive': !area.isActive});
      await _loadAreas();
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

  void _showAreaDialog(BuildContext context, {Area? area, required String branchId}) {
    final nameController = TextEditingController(
      text: area?.name ?? area?.nameAr ?? '',
    );
    final nameArController = TextEditingController(text: area?.nameAr ?? '');
    final nameEnController = TextEditingController(text: area?.nameEn ?? '');
    final feeController = TextEditingController(
      text: area?.deliveryFee.toString() ?? '',
    );
    final minOrderController = TextEditingController(
      text: area?.minOrder.toString() ?? '0',
    );
    final timeController = TextEditingController(
      text: area?.estimatedTime.toString() ?? '30',
    );
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(area != null ? 'تعديل المنطقة' : 'إضافة منطقة'),
        content: Form(
          key: formKey,
          child: SizedBox(
            width: 450,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: nameArController,
                    decoration: const InputDecoration(
                      labelText: 'الاسم (عربي) *',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) =>
                        v == null || v.trim().isEmpty ? 'مطلوب' : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: 'الاسم (إنجليزي)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: nameEnController,
                    decoration: const InputDecoration(
                      labelText: 'الاسم (إنجليزي - اختياري)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: feeController,
                    decoration: const InputDecoration(
                      labelText: 'رسوم التوصيل *',
                      prefixText: 'ج.م ',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.number,
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) return 'مطلوب';
                      if (double.tryParse(v.trim()) == null ||
                          double.parse(v.trim()) < 0)
                        return 'قيمة غير صحيحة';
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: minOrderController,
                    decoration: const InputDecoration(
                      labelText: 'الحد الأدنى للطلب',
                      prefixText: 'ج.م ',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.number,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: timeController,
                    decoration: const InputDecoration(
                      labelText: 'الوقت المتوقع (دقائق)',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.number,
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) return 'مطلوب';
                      if (int.tryParse(v.trim()) == null ||
                          int.parse(v.trim()) <= 0)
                        return 'قيمة غير صحيحة';
                      return null;
                    },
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
              final api = context.read<RestaurantApiService>();
              final data = {
                'name': nameController.text.trim().isNotEmpty
                    ? nameController.text.trim()
                    : nameArController.text.trim(),
                'nameAr': nameArController.text.trim(),
                'nameEn': nameEnController.text.trim().isNotEmpty
                    ? nameEnController.text.trim()
                    : null,
                'deliveryFee': double.tryParse(feeController.text.trim()) ?? 0,
                'minOrder':
                    double.tryParse(minOrderController.text.trim()) ?? 0,
                'estimatedTime': int.tryParse(timeController.text.trim()) ?? 30,
              };
              try {
                if (area != null) {
                  await api.updateBranchArea(branchId, area.id, data);
                } else {
                  await api.createBranchArea(branchId, data);
                }
                await _loadAreas();
                if (ctx.mounted) {
                  Navigator.pop(ctx);
                }
              } catch (e) {
                if (ctx.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('خطأ: $e'),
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
    );
  }

  void _confirmDelete(BuildContext context, String areaId) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد الحذف'),
        content: const Text('إذا كانت المنطقة مرتبطة بطلبات أو عناوين سيتم تعطيلها فقط. هل أنت متأكد؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorColor),
            onPressed: () async {
              final branchId = context.read<BranchProvider>().currentBranchId ?? '';
              final api = context.read<RestaurantApiService>();
              try {
                await api.deleteBranchArea(branchId, areaId);
                await _loadAreas();
              } catch (_) {}
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('حذف'),
          ),
        ],
      ),
    );
  }

}

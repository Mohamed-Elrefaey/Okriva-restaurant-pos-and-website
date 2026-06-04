import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';
import 'package:restaurant_system/services/local_data_service.dart';
import 'package:restaurant_system/services/catalog/catalog_server_sync.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';

class AreasScreen extends StatefulWidget {
  const AreasScreen({super.key});
  @override
  State<AreasScreen> createState() => _AreasScreenState();
}

class _AreasScreenState extends State<AreasScreen> {
  List<Area> _areas         = [];
  List<Area> _filteredAreas = [];
  bool       _isLoading     = false;
  final _searchController   = TextEditingController();
  String _searchFilter      = '';
  String? _currentBranchId;

  BranchProvider? _branchProvider;
  String?         _lastBranchId;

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
      _lastBranchId = bp.currentBranchId;
    }
  }

  void _onBranchChanged() {
    final id = _branchProvider?.currentBranchId;
    if (id == null || id == _lastBranchId) return;
    _lastBranchId = id;
    if (mounted) _loadAreas(id);
  }

  @override
  void dispose() {
    _branchProvider?.removeListener(_onBranchChanged);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadAreas(String? branchId) async {
    if (branchId == null || branchId.isEmpty) return;
    _currentBranchId = branchId;
    // Verify branchId from SQLite preferences (most reliable source)
    final storedBranchId = await OfflineDatabaseService.getPreference('device_branch_id');
    // Use LocalDataService which queries restaurant_id IN (restaurantId, all branchIds)
    final rows = await LocalDataService.getAreas();
    if (!mounted) return;
    setState(() {
      _areas = rows.map((r) => Area(
        id:           r['id']           as String? ?? '',
        name:         r['name']         as String? ?? '',
        nameAr:       r['name_ar']      as String? ?? r['name'] as String? ?? '',
        deliveryFee:  (r['delivery_fee'] as num?)?.toDouble() ?? 0,
        minOrder:     (r['min_order']    as num?)?.toDouble() ?? 0,
        estimatedTime:(r['estimated_time'] as int?)            ?? 30,
        isActive:     (r['is_active']    as int?)              == 1,
      )).toList();
      _applyFilter();
      _isLoading = false;
    });
    debugPrint('AreasScreen: branchId=$branchId | stored=${storedBranchId ?? '?'} → ${_areas.length} areas');
  }

  void _applyFilter() {
    if (_searchFilter.isEmpty) {
      _filteredAreas = List.from(_areas);
    } else {
      final q = _searchFilter.toLowerCase();
      _filteredAreas = _areas.where((a) =>
          a.nameAr.toLowerCase().contains(q) ||
          a.name.toLowerCase().contains(q)).toList();
    }
  }

  @override
  Widget build(BuildContext context) {
    return BranchAwareScaffold(
      bodyBuilder: (branchId) {
        if (_currentBranchId != branchId) {
          WidgetsBinding.instance.addPostFrameCallback(
              (_) => _loadAreas(branchId));
        }
        return _buildContent(branchId);
      },
    );
  }

  Widget _buildContent(String branchId) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    return Column(children: [
      // ── Toolbar ─────────────────────────────────────────────
      Container(
        padding: const EdgeInsets.all(12),
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.black12))),
        child: LayoutBuilder(builder: (ctx, cs) {
          if (cs.maxWidth < 600) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Text('المناطق (${_filteredAreas.length})',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.bold)),
                  const Spacer(),
                  FloatingActionButton.small(
                    heroTag: 'add_area',
                    onPressed: () =>
                        _showAreaDialog(context, branchId: branchId),
                    child: const Icon(Icons.add),
                  ),
                ]),
                const SizedBox(height: 8),
                _buildSearchField(),
              ],
            );
          }
          return Row(children: [
            Text('المناطق (${_filteredAreas.length})',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(width: 12),
            SizedBox(width: 260, child: _buildSearchField()),
            const Spacer(),
            FloatingActionButton.small(
              heroTag: 'add_area',
              onPressed: () => _showAreaDialog(context, branchId: branchId),
              child: const Icon(Icons.add),
            ),
          ]);
        }),
      ),

      // ── List ────────────────────────────────────────────────
      if (_filteredAreas.isEmpty)
        const Expanded(
          child: Center(
            child: Text('لا توجد مناطق',
                style: TextStyle(color: AppTheme.textSecondary)),
          ),
        )
      else
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => _loadAreas(branchId),
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              itemCount: _filteredAreas.length,
              itemBuilder: (ctx, i) {
                final area = _filteredAreas[i];
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppTheme.secondaryColor.withAlpha(26),
                      child: Icon(Icons.location_on,
                          color: area.isActive
                              ? AppTheme.secondaryColor
                              : AppTheme.textSecondary),
                    ),
                    title: Row(children: [
                      Text(area.nameAr,
                          style:
                              const TextStyle(fontWeight: FontWeight.bold)),
                      if (!area.isActive) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                              color: Colors.red.withAlpha(26),
                              borderRadius: BorderRadius.circular(8)),
                          child: const Text('غير نشط',
                              style: TextStyle(
                                  fontSize: 10, color: Colors.red)),
                        ),
                      ],
                    ]),
                    subtitle: Text(
                      'رسوم التوصيل: ${area.deliveryFee.toStringAsFixed(0)} ج.م'
                      '  |  الحد الأدنى: ${area.minOrder.toStringAsFixed(0)} ج.م',
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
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
                        onSelected: (v) {
                          if (v == 'edit') {
                            _showAreaDialog(context,
                                area: area, branchId: branchId);
                          } else if (v == 'delete') {
                            _confirmDelete(context, area.id);
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'edit', child: Text('تعديل')),
                          PopupMenuItem(value: 'delete', child: Text('حذف')),
                        ],
                      ),
                    ]),
                  ),
                );
              },
            ),
          ),
        ),
    ]);
  }

  Widget _buildSearchField() {
    return TextField(
      controller: _searchController,
      decoration: InputDecoration(
        hintText:   'بحث...',
        prefixIcon: const Icon(Icons.search, size: 20),
        suffixIcon: _searchFilter.isNotEmpty
            ? IconButton(
                icon: const Icon(Icons.clear, size: 18),
                onPressed: () {
                  _searchController.clear();
                  setState(() { _searchFilter = ''; _applyFilter(); });
                })
            : null,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        isDense: true,
      ),
      onChanged: (v) => setState(() { _searchFilter = v; _applyFilter(); }),
    );
  }

  void _toggleActive(Area area) async {
    try {
      final data = {
        'id':           area.id,
        'name':         area.name,
        'nameAr':       area.nameAr,
        'deliveryFee':  area.deliveryFee,
        'minOrder':     area.minOrder,
        'estimatedTime': area.estimatedTime,
        'isActive':     !area.isActive,
      };
      final api = context.read<RestaurantApiService>();
      await api.updateArea(area.id, data);
      await LocalDataService.saveArea(data);
      await _loadAreas(_currentBranchId);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('خطأ: $e'),
              backgroundColor: AppTheme.errorColor),
        );
      }
    }
  }

  void _showAreaDialog(BuildContext context,
      {Area? area, String branchId = ''}) {
    final nameArController =
        TextEditingController(text: area?.nameAr ?? area?.name ?? '');
    final feeController = TextEditingController(
        text: area != null ? area.deliveryFee.toStringAsFixed(0) : '');
    final minOrderController = TextEditingController(
        text: area != null ? area.minOrder.toStringAsFixed(0) : '0');
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(area != null ? 'تعديل المنطقة' : 'إضافة منطقة'),
        content: Form(
          key: formKey,
          child: SizedBox(
            width: 400,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(
                controller: nameArController,
                decoration: const InputDecoration(
                    labelText: 'الاسم *', border: OutlineInputBorder()),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'مطلوب' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: feeController,
                decoration: const InputDecoration(
                    labelText: 'رسوم التوصيل *',
                    prefixText: 'ج.م ',
                    border: OutlineInputBorder()),
                keyboardType: TextInputType.number,
                validator: (v) {
                  if (v == null || v.trim().isEmpty) return 'مطلوب';
                  if (double.tryParse(v.trim()) == null ||
                      double.parse(v.trim()) < 0) {
                    return 'قيمة غير صحيحة';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: minOrderController,
                decoration: const InputDecoration(
                    labelText: 'الحد الأدنى للطلب',
                    prefixText: 'ج.م ',
                    border: OutlineInputBorder()),
                keyboardType: TextInputType.number,
              ),
            ]),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء')),
          ElevatedButton(
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                final nameAr = nameArController.text.trim();
                final data = {
                  if (area != null) 'id': area.id,
                  'name':          nameAr,
                  'nameAr':        nameAr,
                  'deliveryFee':
                      double.tryParse(feeController.text.trim()) ?? 0,
                  'minOrder':
                      double.tryParse(minOrderController.text.trim()) ?? 0,
                  'estimatedTime': area?.estimatedTime ?? 30,
                  'isActive':      area?.isActive ?? true,
                };
                try {
                  final savedId = await LocalDataService.saveArea(data);
                  await _loadAreas(_currentBranchId);
                  if (ctx.mounted) Navigator.pop(ctx);
                  // Fire-and-forget server sync
                  final api = context.read<RestaurantApiService>();
                  if (area != null) {
                    api.updateArea(area.id, data).catchError((_) {});
                  } else {
                    api.createArea({...data, 'id': savedId}).catchError((_) {});
                  }
                  // Trigger background catalog sync
                  CatalogServerSync.pushCatalogToServer().catchError((_) {});
                } catch (e) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text('خطأ: $e'),
                        backgroundColor: AppTheme.errorColor));
                  }
                }
              },
              child: const Text('حفظ')),
        ],
      ),
    );
  }

  void _confirmDelete(BuildContext context, String areaId) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد الحذف'),
        content: const Text(
            'إذا كانت المنطقة مرتبطة بطلبات أو عناوين سيتم تعطيلها فقط. هل أنت متأكد؟'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء')),
          ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.errorColor),
              onPressed: () async {
                try {
                  final api = context.read<RestaurantApiService>();
                  await api.deleteArea(areaId);
                  await LocalDataService.deleteArea(areaId);
                  await _loadAreas(_currentBranchId);
                } catch (_) {}
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('حذف')),
        ],
      ),
    );
  }
}

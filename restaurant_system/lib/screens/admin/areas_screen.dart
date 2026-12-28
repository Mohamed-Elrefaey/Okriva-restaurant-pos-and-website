import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';
import 'package:restaurant_system/services/connectivity_service.dart';
import 'package:restaurant_system/services/local_database.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'package:quickserve_shared/utils/log.dart';

class AreasScreen extends StatefulWidget {
  const AreasScreen({super.key});
  @override
  State<AreasScreen> createState() => _AreasScreenState();
}

class _AreasScreenState extends State<AreasScreen> {
  List<Area> _areas = [];
  List<Area> _filteredAreas = [];
  bool _isLoading = true;
  bool _hasLoaded = false;
  String? _error;
  final _searchController = TextEditingController();
  String _searchFilter = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initialLoad());
  }

  void _initialLoad() {
    if (_hasLoaded) return;
    final branchId = context.read<BranchProvider>().currentBranchId;
    if (branchId != null && branchId.isNotEmpty) {
      _hasLoaded = true;
      _loadAreas(branchId);
    } else {
      context.read<BranchProvider>().addListener(_onBranchReady);
    }
  }

  void _onBranchReady() {
    if (!mounted) return;
    final branchId = context.read<BranchProvider>().currentBranchId;
    if (branchId != null && branchId.isNotEmpty) {
      context.read<BranchProvider>().removeListener(_onBranchReady);
      if (!_hasLoaded) {
        _hasLoaded = true;
        _loadAreas(branchId);
      }
    }
  }

  @override
  void dispose() {
    try {
      context.read<BranchProvider>().removeListener(_onBranchReady);
    } catch (_) {}
    _searchController.dispose();
    super.dispose();
  }

  Area _areaFromRow(Map<String, dynamic> row) => Area.fromJson({
    'id': row['id'],
    'name': row['name'],
    'nameAr': row['name_ar'],
    'deliveryFee': row['delivery_fee'],
    'minOrder': row['min_order'],
    'estimatedTime': row['estimated_time'],
    'isActive': row['is_active'] == 1,
  });

  Future<void> _loadAreasFromLocalCache() async {
    final rid = await LocalDatabase.resolveRestaurantId();
    if (rid == null) return;
    final rows = await OfflineDatabaseService.getAllAreas(rid);
    if (!mounted) return;
    setState(() {
      _areas = rows.map(_areaFromRow).toList();
      _applyFilter();
      _isLoading = false;
      _error = null;
    });
  }

  Future<void> _loadAreas(String? branchId) async {
    if (!mounted) return;
    // Capture the provider before any async gap so BuildContext isn't used
    // across an await.
    final api = context.read<RestaurantApiService>();
    setState(() {
      _isLoading = true;
      _error = null;
    });

    // getAreas() swallows its own errors and returns [] on any failure
    // (timeout, no connection, HTTP error) rather than throwing — so a
    // try/catch here would never see the failure. Check connectivity
    // explicitly instead, and go straight to the local cache when offline.
    final online = await ConnectivityService.isOnline();
    if (!online) {
      try {
        await _loadAreasFromLocalCache();
      } catch (e) {
        if (mounted) {
          setState(() {
            _isLoading = false;
            _error = 'فشل تحميل المناطق: $e';
          });
        }
      }
      return;
    }

    try {
      final areas = await api.getAreas().timeout(const Duration(seconds: 5));
      if (!mounted) return;
      setState(() {
        _areas = areas;
        _applyFilter();
        _isLoading = false;
      });
    } catch (e) {
      Log.e(
        'Areas',
        'AreasScreen: server load failed ($e) — using local cache',
      );
      try {
        await _loadAreasFromLocalCache();
      } catch (e2) {
        if (mounted) {
          setState(() {
            _isLoading = false;
            _error = 'فشل تحميل المناطق: $e2';
          });
        }
      }
    }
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
    return BranchAwareScaffold(
      bodyBuilder: (branchId) => _buildContent(branchId),
    );
  }

  Widget _buildContent(String branchId) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 48, color: Colors.red[300]),
            const SizedBox(height: 12),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.red[700], fontSize: 14),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('إعادة المحاولة'),
              onPressed: () => _loadAreas(branchId),
            ),
          ],
        ),
      );
    }
    return Column(
      children: [
        // ── Toolbar ─────────────────────────────────────────────
        Container(
          padding: const EdgeInsets.all(12),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.black12)),
          ),
          child: LayoutBuilder(
            builder: (ctx, cs) {
              if (cs.maxWidth < 600) {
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
                          onPressed: () =>
                              _showAreaDialog(context, branchId: branchId),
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
                    onPressed: () =>
                        _showAreaDialog(context, branchId: branchId),
                    child: const Icon(Icons.add),
                  ),
                ],
              );
            },
          ),
        ),

        // ── List ────────────────────────────────────────────────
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
                      subtitle: Text(
                        'رسوم التوصيل: ${area.deliveryFee.toStringAsFixed(0)} ج.م'
                        '  |  الحد الأدنى: ${area.minOrder.toStringAsFixed(0)} ج.م',
                        style: const TextStyle(fontSize: 12),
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
                            onSelected: (v) {
                              if (v == 'edit') {
                                _showAreaDialog(
                                  context,
                                  area: area,
                                  branchId: branchId,
                                );
                              } else if (v == 'delete') {
                                _confirmDelete(context, area.id);
                              }
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'edit',
                                child: Text('تعديل'),
                              ),
                              PopupMenuItem(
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
    final api = context.read<RestaurantApiService>();
    final branchId = context.read<BranchProvider>().currentBranchId;
    final data = {
      'id': area.id,
      'name': area.name,
      'nameAr': area.nameAr,
      'deliveryFee': area.deliveryFee,
      'isActive': !area.isActive,
    };
    try {
      await api.updateArea(area.id, data);
      if (!mounted) return;
      await _loadAreas(branchId);
    } catch (e) {
      Log.e(
        'Areas',
        'AreasScreen: toggleActive server call failed ($e) — saving locally',
      );
      try {
        final rid = await LocalDatabase.resolveRestaurantId() ?? '';
        await OfflineDatabaseService.upsertArea({'id': area.id, ...data}, rid);
        if (!mounted) return;
        await _loadAreasFromLocalCache();
      } catch (e2) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('خطأ: $e2'),
              backgroundColor: AppTheme.errorColor,
            ),
          );
        }
      }
    }
  }

  void _showAreaDialog(
    BuildContext context, {
    Area? area,
    String branchId = '',
  }) {
    final nameArController = TextEditingController(
      text: area?.nameAr ?? area?.name ?? '',
    );
    final feeController = TextEditingController(
      text: area != null ? area.deliveryFee.toStringAsFixed(0) : '',
    );
    final minOrderController = TextEditingController(
      text: area != null ? area.minOrder.toStringAsFixed(0) : '0',
    );
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(area != null ? 'تعديل المنطقة' : 'إضافة منطقة'),
        content: Form(
          key: formKey,
          child: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: nameArController,
                  decoration: const InputDecoration(
                    labelText: 'الاسم *',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? 'مطلوب' : null,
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
                    border: OutlineInputBorder(),
                  ),
                  keyboardType: TextInputType.number,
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
              final nameAr = nameArController.text.trim();
              final data = {
                if (area != null) 'id': area.id,
                'name': nameAr,
                'nameAr': nameAr,
                'deliveryFee': double.tryParse(feeController.text.trim()) ?? 0,
                'minOrder':
                    double.tryParse(minOrderController.text.trim()) ?? 0,
                'estimatedTime': area?.estimatedTime ?? 30,
                'isActive': area?.isActive ?? true,
              };
              // Capture context-derived objects up front so they aren't
              // read across an await gap.
              final api = context.read<RestaurantApiService>();
              final branchProvider = context.read<BranchProvider>();
              final messenger = ScaffoldMessenger.of(context);
              try {
                if (area != null) {
                  await api.updateArea(area.id, data);
                } else {
                  await api.createArea(data);
                }
                if (!mounted) return;
                await _loadAreas(branchProvider.currentBranchId);
                if (ctx.mounted) Navigator.pop(ctx);
              } catch (e) {
                // Server unreachable — save locally so the admin isn't
                // blocked; it'll sync up next time the server is back.
                Log.e(
                  'Areas',
                  'AreasScreen: save server call failed ($e) — saving locally',
                );
                try {
                  final rid = await LocalDatabase.resolveRestaurantId() ?? '';
                  final id =
                      area?.id ??
                      'local-${DateTime.now().microsecondsSinceEpoch}';
                  await OfflineDatabaseService.upsertArea({
                    'id': id,
                    ...data,
                  }, rid);
                  if (!mounted) return;
                  await _loadAreasFromLocalCache();
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) {
                    messenger.showSnackBar(
                      const SnackBar(
                        content: Text(
                          'تم الحفظ محلياً — سيتم المزامنة مع الخادم عند توفر الاتصال',
                        ),
                      ),
                    );
                  }
                } catch (e2) {
                  if (ctx.mounted) {
                    messenger.showSnackBar(
                      SnackBar(
                        content: Text('خطأ: $e2'),
                        backgroundColor: AppTheme.errorColor,
                      ),
                    );
                  }
                }
              }
            },
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, String areaId) async {
    final api = context.read<RestaurantApiService>();
    final branchProvider = context.read<BranchProvider>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد الحذف'),
        content: const Text(
          'إذا كانت المنطقة مرتبطة بطلبات أو عناوين سيتم تعطيلها فقط. هل أنت متأكد؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.errorColor,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await api.deleteArea(areaId);
      await OfflineDatabaseService.hardDeleteArea(areaId);
      if (!mounted) return;
      await _loadAreas(branchProvider.currentBranchId);
    } catch (e) {
      Log.e(
        'Areas',
        'AreasScreen: delete server call failed ($e) — deleting locally only',
      );
      try {
        // Soft-delete locally (not hardDeleteArea) so the row still exists
        // to sync/resolve against once the server is reachable again.
        await OfflineDatabaseService.deleteArea(areaId);
        if (!mounted) return;
        await _loadAreasFromLocalCache();
      } catch (e2) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('فشل حذف المنطقة: $e2'),
              backgroundColor: AppTheme.errorColor,
            ),
          );
        }
      }
    }
  }
}

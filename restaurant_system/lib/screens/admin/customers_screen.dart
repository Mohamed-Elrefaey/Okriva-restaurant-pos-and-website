import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/utils/formatters.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';
import 'package:restaurant_system/services/local_data_service.dart';
import 'package:restaurant_system/services/socket_service.dart';

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});
  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  final _searchController = TextEditingController();
  List<Map<String, dynamic>> _all      = [];
  List<Map<String, dynamic>> _filtered = [];
  bool    _isLoading   = false;
  bool    _showInactive = false;
  String  _sortBy      = 'last_order_at';
  bool    _sortAsc     = false;
  String? _currentBranchId;

  BranchProvider? _branchProvider;
  String?         _lastBranchId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _setupSocketListeners();
    });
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
    if (mounted) _load(id);
  }

  @override
  void dispose() {
    _branchProvider?.removeListener(_onBranchChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _setupSocketListeners() {
    try {
      SocketService.on('customer:new',     (_) { if (mounted) _load(_currentBranchId); });
      SocketService.on('customer:updated', (_) { if (mounted) _load(_currentBranchId); });
    } catch (_) {}
  }

  Future<void> _load(String? branchId) async {
    if (branchId == null || branchId.isEmpty) return;
    _currentBranchId = branchId;
    final storedBranchId = await OfflineDatabaseService.getPreference('device_branch_id');
    final rows = await LocalDataService.getCustomers(search:
        _searchController.text.trim().isNotEmpty
            ? _searchController.text.trim()
            : null);
    if (!mounted) return;
    setState(() {
      _all      = rows.where(_isValid).toList();
      _applyFilter();
      _isLoading = false;
    });
    debugPrint('CustomersScreen: branchId=$branchId | stored=${storedBranchId ?? '?'} → ${_all.length} customers');
  }

  bool _isValid(Map<String, dynamic> r) {
    final phone = r['phone'] as String? ?? '';
    final name  = r['name']  as String? ?? '';
    return phone != '0000000000' && phone.isNotEmpty && name != 'عميل نقدي';
  }

  void _applyFilter() {
    var list = _all;
    if (!_showInactive) {
      list = list.where((r) => (r['is_active'] as int? ?? 1) != 0).toList();
    }
    final q = _searchController.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list.where((r) {
        final name  = (r['name']  as String? ?? '').toLowerCase();
        final phone = (r['phone'] as String? ?? '').toLowerCase();
        return name.contains(q) || phone.contains(q);
      }).toList();
    }
    list = List.from(list)..sort((a, b) {
      int cmp;
      switch (_sortBy) {
        case 'total_spent':
          cmp = ((a['total_spent'] as num?) ?? 0)
              .compareTo((b['total_spent'] as num?) ?? 0);
        case 'total_orders':
          cmp = ((a['total_orders'] as num?) ?? 0)
              .compareTo((b['total_orders'] as num?) ?? 0);
        case 'last_order_at':
          final aRaw = a['last_order_at'];
          final bRaw = b['last_order_at'];
          final aMs = aRaw is int ? aRaw
              : aRaw is String ? (DateTime.tryParse(aRaw)?.millisecondsSinceEpoch ?? 0)
              : 0;
          final bMs = bRaw is int ? bRaw
              : bRaw is String ? (DateTime.tryParse(bRaw)?.millisecondsSinceEpoch ?? 0)
              : 0;
          cmp = aMs.compareTo(bMs);
        default:
          cmp = (a['name'] as String? ?? '').compareTo(b['name'] as String? ?? '');
      }
      return _sortAsc ? cmp : -cmp;
    });
    _filtered = list;
  }

  void _sort(String field) {
    setState(() {
      if (_sortBy == field) {
        _sortAsc = !_sortAsc;
      } else {
        _sortBy  = field;
        _sortAsc = false;
      }
      _applyFilter();
    });
  }

  @override
  Widget build(BuildContext context) {
    return BranchAwareScaffold(
      bodyBuilder: (branchId) {
        if (_currentBranchId != branchId) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _load(branchId));
        }
        return _buildContent(branchId);
      },
    );
  }

  Widget _buildContent(String branchId) {
    return Column(children: [
      // ── Toolbar ─────────────────────────────────────────────
      Container(
        padding: const EdgeInsets.all(12),
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.black12))),
        child: LayoutBuilder(builder: (context, cs) {
          final searchField = TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText:   'البحث بالاسم أو رقم الهاتف...',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _applyFilter());
                      })
                  : null,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8)),
              isDense: true,
            ),
            onChanged: (_) => setState(() => _applyFilter()),
          );
          if (cs.maxWidth < 600) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Text('العملاء (${_filtered.length})',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.bold)),
                  const Spacer(),
                  FilterChip(
                    label: const Text('غير النشطين',
                        style: TextStyle(fontSize: 11)),
                    selected: _showInactive,
                    onSelected: (v) =>
                        setState(() { _showInactive = v; _applyFilter(); }),
                    visualDensity: VisualDensity.compact,
                  ),
                  IconButton(
                      icon: const Icon(Icons.refresh),
                      onPressed: () => _load(branchId),
                      tooltip: 'تحديث'),
                ]),
                const SizedBox(height: 8),
                searchField,
              ],
            );
          }
          return Row(children: [
            Text('العملاء (${_filtered.length})',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(width: 12),
            SizedBox(width: 300, child: searchField),
            const SizedBox(width: 8),
            FilterChip(
              label: const Text('غير النشطين',
                  style: TextStyle(fontSize: 12)),
              selected: _showInactive,
              onSelected: (v) =>
                  setState(() { _showInactive = v; _applyFilter(); }),
              visualDensity: VisualDensity.compact,
            ),
            const Spacer(),
            IconButton(
                icon: const Icon(Icons.refresh),
                onPressed: () => _load(branchId),
                tooltip: 'تحديث'),
          ]);
        }),
      ),
      const Divider(height: 1),

      // ── Body ────────────────────────────────────────────────
      if (_isLoading)
        const Expanded(child: Center(child: CircularProgressIndicator()))
      else if (_filtered.isEmpty)
        Expanded(
          child: Center(
            child: Text(
              _searchController.text.isNotEmpty
                  ? 'لا توجد نتائج'
                  : 'لا يوجد عملاء',
              style: const TextStyle(color: AppTheme.textSecondary),
            ),
          ),
        )
      else
        Expanded(child: _buildTable()),
    ]);
  }

  Widget _buildTable() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: IntrinsicWidth(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _tableHeader(),
          ..._filtered.map(_tableRow),
        ]),
      ),
    );
  }

  Widget _tableHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: Colors.grey.withAlpha(20)),
      child: Row(children: [
        const SizedBox(width: 40,
            child: Text('#', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
        const SizedBox(width: 160,
            child: Text('الاسم', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
        const SizedBox(width: 120,
            child: Text('الهاتف', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
        _sortHeader('الطلبات',    'total_orders', 80),
        _sortHeader('المشتريات', 'total_spent',  120),
        _sortHeader('آخر طلب',   'last_order_at', 140),
      ]),
    );
  }

  Widget _sortHeader(String label, String field, double width) {
    return SizedBox(
      width: width,
      child: InkWell(
        onTap: () => _sort(field),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(label,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
          if (_sortBy == field)
            Icon(_sortAsc ? Icons.arrow_upward : Icons.arrow_downward,
                size: 14, color: AppTheme.primaryColor),
        ]),
      ),
    );
  }

  Widget _tableRow(Map<String, dynamic> r) {
    final index     = _filtered.indexOf(r);
    final isInactive = (r['is_active'] as int? ?? 1) == 0;
    final name      = r['name']  as String? ?? 'بدون اسم';
    final phone     = r['phone'] as String? ?? '—';
    final orders    = (r['total_orders']  as num?)?.toInt()    ?? 0;
    final spent     = (r['total_spent']   as num?)?.toDouble() ?? 0.0;

    String lastOrderStr = '-';
    final lastRaw = r['last_order_at'];
    if (lastRaw != null) {
      try {
        final dt = lastRaw is int
            ? DateTime.fromMillisecondsSinceEpoch(lastRaw)
            : DateTime.tryParse(lastRaw.toString());
        if (dt != null) lastOrderStr = Formatters.formatRelativeTime(dt);
      } catch (_) {}
    }

    return InkWell(
      onTap: () => _showEditDialog(r),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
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
        child: Row(children: [
          SizedBox(width: 40,
              child: Text('${index + 1}', style: const TextStyle(fontSize: 12))),
          SizedBox(width: 160,
              child: Text(name,
                  style: TextStyle(
                    fontWeight: FontWeight.w500,
                    fontSize: 13,
                    color: isInactive ? AppTheme.textSecondary : null,
                    decoration: isInactive ? TextDecoration.lineThrough : null,
                  ))),
          SizedBox(width: 120,
              child: Text(Formatters.formatPhoneNumber(phone),
                  style: const TextStyle(fontSize: 12))),
          SizedBox(width: 80,
              child: Text('$orders', textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12))),
          SizedBox(width: 120,
              child: Text(Formatters.formatCurrency(spent),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12))),
          SizedBox(width: 140,
              child: Text(lastOrderStr, textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11,
                      color: AppTheme.textSecondary))),
        ]),
      ),
    );
  }

  void _showEditDialog(Map<String, dynamic> r) {
    final nameCtrl = TextEditingController(text: r['name'] as String? ?? '');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تعديل العميل'),
        content: SizedBox(
          width: 350,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('رقم الهاتف: ${Formatters.formatPhoneNumber(r['phone'] as String? ?? '')}',
                style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13)),
            const SizedBox(height: 12),
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                  labelText: 'الاسم', border: OutlineInputBorder()),
            ),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء')),
          ElevatedButton(
              onPressed: () async {
                try {
                  await LocalDataService.saveCustomer({
                    'id':    r['id'],
                    'name':  nameCtrl.text.trim(),
                    'phone': r['phone'],
                  });
                } catch (_) {}
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) _load(_currentBranchId);
              },
              child: const Text('حفظ')),
        ],
      ),
    );
  }
}

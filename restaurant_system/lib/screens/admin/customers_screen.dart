import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/customer_model.dart';
import 'package:quickserve_shared/models/order_model.dart';
import 'package:quickserve_shared/providers/customers_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/utils/formatters.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';
import 'package:restaurant_system/services/local_database.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'package:restaurant_system/services/socket_service.dart';
import 'package:quickserve_shared/widgets/branch_aware_state.dart';
import 'package:quickserve_shared/utils/log.dart';

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});
  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen>
    with BranchAwareState<CustomersScreen> {
  @override
  void onBranchChanged(String branchId) => _load(branchId);

  final _searchController = TextEditingController();
  List<Map<String, dynamic>> _all = [];
  List<Map<String, dynamic>> _filtered = [];
  bool _showInactive = false;
  String _sortBy = 'last_order_at';
  bool _sortAsc = false;
  String? _currentBranchId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _setupSocketListeners();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _setupSocketListeners() {
    try {
      SocketService.on('customer:new', (_) {
        if (mounted) _load(_currentBranchId);
      });
      SocketService.on('customer:updated', (_) {
        if (mounted) _load(_currentBranchId);
      });
    } catch (e) {
      Log.w('Customers', '_setupSocketListeners failed', e);
    }
  }

  Map<String, dynamic> _customerToRow(Customer c) => {
    'id': c.id,
    'name': c.name ?? '',
    'phone': c.phone,
    'total_orders': c.totalOrders,
    'total_spent': c.totalSpent,
    'last_order_at': c.lastOrderAt?.toIso8601String(),
    'is_active': c.isActive ? 1 : 0,
    // Kept on the row so the table can list them without a second lookup —
    // GET /api/admin/customers already includes addresses.
    'addresses': c.addresses
        .map(
          (a) => {
            'id': a.id,
            'label': a.label ?? '',
            'address': a.address,
            'building': a.building ?? '',
            'landmark': a.landmark ?? '',
            'is_default': a.isDefault ? 1 : 0,
          },
        )
        .toList(),
  };

  /// Fill in addresses for customers that have none recorded.
  ///
  /// An address typed at the till is written into the order's
  /// `delivery_address` and never saved as a customer address, so most
  /// customers arrive here with an empty list even though the addresses they
  /// order to are sitting in the order history. Reading them back means the
  /// column shows something true rather than a dash for nearly everyone.
  /// Clear every customer held on this machine.
  ///
  /// Orders keep their totals and stay in the reports; they just stop naming
  /// anyone. Offered because a bad import or a round of testing otherwise
  /// leaves rows that have to be deleted one at a time.
  Future<void> _confirmWipeCustomers(String branchId) async {
    final count = _all.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text(
            'حذف كل بيانات العملاء',
            style: TextStyle(color: AppTheme.errorColor),
          ),
          content: Text(
            'سيتم حذف $count عميل بكل عناوينهم من هذا الجهاز نهائياً.\n\n'
            'الطلبات السابقة ستبقى كما هي بدون اسم عميل، '
            'ولن تتأثر الإيرادات ولا التقارير.\n\n'
            'لا يمكن التراجع عن هذا الإجراء.',
          ),
          actionsAlignment: MainAxisAlignment.spaceBetween,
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
              child: const Text(
                'حذف الكل',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    final removed = await OfflineDatabaseService.deleteAllCustomers();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('تم حذف $removed عميل من هذا الجهاز')),
    );
    await _load(branchId);
  }

  /// Count each row's orders from the orders table, keeping whichever figure
  /// is larger. The device may hold sales the server has never seen, and the
  /// server may hold history this device never synced.
  Future<void> _fillCountsFromOrders(List<Map<String, dynamic>> rows) async {
    for (final row in rows) {
      final phone = (row['phone'] as String? ?? '').trim();
      if (phone.isEmpty) continue;
      try {
        final stats = await OfflineDatabaseService.getCustomerOrderStats(phone);
        final counted = (stats['orders'] ?? 0).toInt();
        final countedSpent = (stats['spent'] ?? 0).toDouble();
        final storedOrders = (row['total_orders'] as num?)?.toInt() ?? 0;
        final storedSpent = (row['total_spent'] as num?)?.toDouble() ?? 0.0;
        row['total_orders'] = counted > storedOrders ? counted : storedOrders;
        row['total_spent'] = countedSpent > storedSpent
            ? countedSpent
            : storedSpent;
      } catch (e) {
        Log.w('Customers', '_fillCountsFromOrders failed for $phone', e);
      }
    }
  }

  /// One address rendered as a single line, skipping the parts left blank.
  String _formatAddress(Map<String, dynamic> a) {
    final parts = <String>[
      (a['address'] as String? ?? '').trim(),
      if ((a['building'] as String? ?? '').trim().isNotEmpty)
        'مبنى ${a['building']}',
      if ((a['landmark'] as String? ?? '').trim().isNotEmpty)
        'علامة: ${a['landmark']}',
    ].where((x) => x.isNotEmpty).toList();
    final line = parts.join(' — ');
    final label = (a['label'] as String? ?? '').trim();
    return label.isEmpty ? line : '$label: $line';
  }

  Future<void> _load(String? branchId) async {
    if (branchId == null || branchId.isEmpty) return;
    _currentBranchId = branchId;
    if (!mounted) return;

    final api = context.read<RestaurantApiService>();
    final provider = context.read<CustomersProvider>();

    // Local first. Customers are created at the till and live in SQLite; the
    // server holds only what has been pushed to it, so loading from the server
    // showed fewer customers than the branch actually has and wiped out the
    // addresses recorded here. The upload still runs, but it no longer decides
    // what this screen displays.
    try {
      await _loadFromLocal();
    } catch (e) {
      Log.w('Customers', '_loadFromLocal failed', e);
    }

    try {
      await api.syncCustomersToServer();
    } catch (e) {
      Log.w('Customers', 'syncCustomersToServer failed', e);
    }

    try {
      await provider.loadCustomers(branchId);
      if (!mounted) return;
      final rows = provider.customers
          .map(_customerToRow)
          .where(_isValid)
          .toList();
      // The server reports totalOrders from its own records, and an order rung
      // up at the till never reaches it, so those rows arrive reading zero.
      // Without this the server pass overwrote the counts worked out locally
      // moments earlier and the column went back to 0.
      await _fillCountsFromOrders(rows);
      if (!mounted) return;
      // Only replace what is on screen if the server actually returned
      // something; an empty or failed response must not blank a populated list.
      if (rows.isNotEmpty) {
        setState(() {
          _all = rows;
          _applyFilter();
        });
      }

      _syncToLocalCache(branchId);
    } catch (e) {
      Log.e('Customers', 'CustomersScreen: failed to load customers: $e');
    }
  }

  /// Build the table straight from SQLite, so the screen is populated before
  /// any network call and stays correct when there is no network at all.
  Future<void> _loadFromLocal() async {
    final restaurantId = await LocalDatabase.resolveRestaurantId();
    if (restaurantId == null || restaurantId.isEmpty) return;
    final local = await OfflineDatabaseService.searchCustomers(restaurantId);
    if (local.isEmpty || !mounted) return;

    final rows = <Map<String, dynamic>>[];
    for (final c in local) {
      final id = c['id'] as String? ?? '';
      final addresses = id.isEmpty
          ? const []
          : await OfflineDatabaseService.getCustomerAddresses(id);
      rows.add({
        'id': id,
        'name': c['name'] as String? ?? '',
        'phone': c['phone'] as String? ?? '',
        'total_orders': (c['total_orders'] as num?)?.toInt() ?? 0,
        'total_spent': (c['total_spent'] as num?)?.toDouble() ?? 0.0,
        'last_order_at': c['last_order_at'],
        'is_active': 1,
        'addresses': [
          for (final a in addresses)
            {
              'id': a['id'] ?? '',
              'label': a['label'] ?? '',
              'address': a['address'] ?? '',
              'building': a['building'] ?? '',
              'landmark': a['landmark'] ?? '',
              'is_default': (a['is_default'] as int?) ?? 0,
            },
        ],
      });
    }

    await _fillCountsFromOrders(rows);

    if (!mounted) return;
    setState(() {
      _all = rows.where(_isValid).toList();
      _applyFilter();
    });
  }

  Future<void> _syncToLocalCache(String branchId) async {
    try {
      final api = context.read<RestaurantApiService>();
      final customers = await api.getBranchCustomers(branchId);
      if (customers.isEmpty) return;
      final restaurantId = await LocalDatabase.resolveRestaurantId();
      if (restaurantId == null || restaurantId.isEmpty) return;
      await OfflineDatabaseService.syncCustomers(
        customers.map((c) => c.toJson()).toList(),
        restaurantId,
      );
    } catch (e) {
      Log.w('Customers', '_syncToLocalCache failed', e);
    }
  }

  bool _isValid(Map<String, dynamic> r) {
    final phone = r['phone'] as String? ?? '';
    final name = r['name'] as String? ?? '';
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
        final name = (r['name'] as String? ?? '').toLowerCase();
        final phone = (r['phone'] as String? ?? '').toLowerCase();
        return name.contains(q) || phone.contains(q);
      }).toList();
    }
    list = List.from(list)
      ..sort((a, b) {
        int cmp;
        switch (_sortBy) {
          case 'total_spent':
            cmp = ((a['total_spent'] as num?) ?? 0).compareTo(
              (b['total_spent'] as num?) ?? 0,
            );
          case 'total_orders':
            cmp = ((a['total_orders'] as num?) ?? 0).compareTo(
              (b['total_orders'] as num?) ?? 0,
            );
          case 'last_order_at':
            final aRaw = a['last_order_at'];
            final bRaw = b['last_order_at'];
            final aMs = aRaw is int
                ? aRaw
                : aRaw is String
                ? (DateTime.tryParse(aRaw)?.millisecondsSinceEpoch ?? 0)
                : 0;
            final bMs = bRaw is int
                ? bRaw
                : bRaw is String
                ? (DateTime.tryParse(bRaw)?.millisecondsSinceEpoch ?? 0)
                : 0;
            cmp = aMs.compareTo(bMs);
          default:
            cmp = (a['name'] as String? ?? '').compareTo(
              b['name'] as String? ?? '',
            );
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
        _sortBy = field;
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
        return Consumer<CustomersProvider>(
          builder: (context, provider, _) {
            return _buildContent(branchId, provider);
          },
        );
      },
    );
  }

  Widget _buildContent(String branchId, CustomersProvider provider) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.black12)),
          ),
          child: LayoutBuilder(
            builder: (context, cs) {
              final searchField = TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  hintText: 'البحث بالاسم أو رقم الهاتف...',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _applyFilter());
                          },
                        )
                      : null,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  isDense: true,
                ),
                onChanged: (_) => setState(() => _applyFilter()),
              );
              if (cs.maxWidth < 600) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'العملاء (${_filtered.length})',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const Spacer(),
                        FilterChip(
                          label: const Text(
                            'غير النشطين',
                            style: TextStyle(fontSize: 11),
                          ),
                          selected: _showInactive,
                          onSelected: (v) => setState(() {
                            _showInactive = v;
                            _applyFilter();
                          }),
                          visualDensity: VisualDensity.compact,
                        ),
                        IconButton(
                          icon: const Icon(Icons.refresh),
                          onPressed: () => _load(branchId),
                          tooltip: 'تحديث',
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    searchField,
                  ],
                );
              }
              return Row(
                children: [
                  Text(
                    'العملاء (${_filtered.length})',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(width: 300, child: searchField),
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text(
                      'غير النشطين',
                      style: TextStyle(fontSize: 12),
                    ),
                    selected: _showInactive,
                    onSelected: (v) => setState(() {
                      _showInactive = v;
                      _applyFilter();
                    }),
                    visualDensity: VisualDensity.compact,
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.refresh),
                    onPressed: () => _load(branchId),
                    tooltip: 'تحديث',
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_sweep_outlined),
                    color: AppTheme.errorColor,
                    tooltip: 'حذف كل بيانات العملاء المحلية',
                    onPressed: () => _confirmWipeCustomers(branchId),
                  ),
                ],
              );
            },
          ),
        ),
        const Divider(height: 1),

        if (provider.isLoading)
          const Expanded(child: Center(child: CircularProgressIndicator()))
        else if (provider.error != null)
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.error_outline, size: 48, color: Colors.red[300]),
                  const SizedBox(height: 12),
                  Text(
                    provider.error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.red[700], fontSize: 14),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('إعادة المحاولة'),
                    onPressed: () => _load(branchId),
                  ),
                ],
              ),
            ),
          )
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
      ],
    );
  }

  Widget _buildTable() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: IntrinsicWidth(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [_tableHeader(), ..._filtered.map(_tableRow)],
        ),
      ),
    );
  }

  Widget _tableHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: Colors.grey.withAlpha(20)),
      child: Row(
        children: [
          const SizedBox(
            width: 40,
            child: Text(
              '#',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
            ),
          ),
          const SizedBox(
            width: 160,
            child: Text(
              'الاسم',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
            ),
          ),
          const SizedBox(
            width: 120,
            child: Text(
              'الهاتف',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
            ),
          ),
          _sortHeader('الطلبات', 'total_orders', 80),
          _sortHeader('المشتريات', 'total_spent', 120),
          _sortHeader('آخر طلب', 'last_order_at', 140),
          const SizedBox(
            width: 260,
            child: Text(
              'العناوين',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
            ),
          ),
          const SizedBox(
            width: 70,
            child: Text(
              'إجراءات',
              textAlign: TextAlign.center,
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sortHeader(String label, String field, double width) {
    return SizedBox(
      width: width,
      child: InkWell(
        onTap: () => _sort(field),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
            ),
            if (_sortBy == field)
              Icon(
                _sortAsc ? Icons.arrow_upward : Icons.arrow_downward,
                size: 14,
                color: AppTheme.primaryColor,
              ),
          ],
        ),
      ),
    );
  }

  Widget _tableRow(Map<String, dynamic> r) {
    final index = _filtered.indexOf(r);
    final isInactive = (r['is_active'] as int? ?? 1) == 0;
    final name = r['name'] as String? ?? 'بدون اسم';
    final phone = r['phone'] as String? ?? '—';
    final orders = (r['total_orders'] as num?)?.toInt() ?? 0;
    final spent = (r['total_spent'] as num?)?.toDouble() ?? 0.0;

    String lastOrderStr = '-';
    final lastRaw = r['last_order_at'];
    if (lastRaw != null) {
      try {
        final dt = lastRaw is int
            ? DateTime.fromMillisecondsSinceEpoch(lastRaw)
            : DateTime.tryParse(lastRaw.toString());
        if (dt != null) lastOrderStr = Formatters.formatRelativeTime(dt);
      } catch (e) {
        Log.w('Customers', '_tableRow failed', e);
      }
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
        child: Row(
          children: [
            SizedBox(
              width: 40,
              child: Text('${index + 1}', style: const TextStyle(fontSize: 12)),
            ),
            SizedBox(
              width: 160,
              child: Text(
                name,
                style: TextStyle(
                  fontWeight: FontWeight.w500,
                  fontSize: 13,
                  color: isInactive ? AppTheme.textSecondary : null,
                  decoration: isInactive ? TextDecoration.lineThrough : null,
                ),
              ),
            ),
            SizedBox(
              width: 120,
              child: Text(
                Formatters.formatPhoneNumber(phone),
                style: const TextStyle(fontSize: 12),
              ),
            ),
            SizedBox(
              width: 80,
              child: Text(
                '$orders',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12),
              ),
            ),
            SizedBox(
              width: 120,
              child: Text(
                Formatters.formatCurrency(spent),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12),
              ),
            ),
            SizedBox(
              width: 140,
              child: Text(
                lastOrderStr,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTheme.textSecondary,
                ),
              ),
            ),
            SizedBox(width: 260, child: _addressCell(r)),
            SizedBox(
              width: 70,
              child: IconButton(
                icon: const Icon(Icons.delete_outline, size: 18),
                color: AppTheme.errorColor,
                tooltip: 'حذف العميل نهائياً',
                // Stops the row's own onTap from opening the edit dialog behind
                // the confirmation.
                onPressed: () => _confirmDeleteCustomer(r),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Every saved address for the row, stacked one per line.
  ///
  /// Listed in full rather than collapsed behind a count: the reason to open
  /// this screen is usually to read an address out loud to a driver, and a
  /// number would mean another click for the thing you came for.
  Widget _addressCell(Map<String, dynamic> r) {
    final list = (r['addresses'] as List?) ?? const [];
    if (list.isEmpty) {
      return const Text(
        '—',
        style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final a in list.cast<Map<String, dynamic>>())
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if ((a['is_default'] as int? ?? 0) == 1)
                  const Padding(
                    padding: EdgeInsetsDirectional.only(end: 4),
                    child: Icon(
                      Icons.star,
                      size: 11,
                      color: AppTheme.primaryColor,
                    ),
                  ),
                Expanded(
                  child: Text(
                    _formatAddress(a),
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// Delete the customer outright, keeping their orders in the books.
  ///
  /// The server unlinks the orders before removing the row, so takings,
  /// reports and shift totals are untouched — the orders simply stop naming a
  /// customer. Spelling that out in the dialog matters: "delete customer and
  /// their orders" reads like it will erase revenue, and it does not.
  Future<void> _confirmDeleteCustomer(Map<String, dynamic> r) async {
    final name = (r['name'] as String? ?? '').trim();
    final orders = (r['total_orders'] as num?)?.toInt() ?? 0;
    final id = r['id'] as String? ?? '';
    if (id.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text(
            'حذف العميل نهائياً',
            style: TextStyle(color: AppTheme.errorColor),
          ),
          content: Text(
            'سيتم حذف "${name.isEmpty ? 'بدون اسم' : name}" وكل عناوينه '
            'وبياناته نهائياً.\n\n'
            '$orders طلب مسجّل باسمه سيبقى في النظام بدون اسم عميل، '
            'ولن تتأثر الإيرادات ولا التقارير.\n\n'
            'لا يمكن التراجع عن هذا الإجراء.',
          ),
          actionsAlignment: MainAxisAlignment.spaceBetween,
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
              child: const Text(
                'حذف نهائي',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    final ok = await context.read<CustomersProvider>().deleteCustomer(id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok ? 'تم حذف العميل' : 'تعذر حذف العميل'),
        backgroundColor: ok ? null : AppTheme.errorColor,
      ),
    );
    if (ok) _load(_currentBranchId);
  }

  void _showEditDialog(Map<String, dynamic> r) {
    final nameCtrl = TextEditingController(text: r['name'] as String? ?? '');
    final phoneCtrl = TextEditingController(text: r['phone'] as String? ?? '');

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
        child: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _dialogHeader(ctx, r),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _statsRow(r),
                      const SizedBox(height: 16),
                      _editFields(nameCtrl, phoneCtrl),
                      const SizedBox(height: 20),
                      _addressesSection(r),
                      const SizedBox(height: 20),
                      _ordersSection(r['phone'] as String? ?? ''),
                    ],
                  ),
                ),
              ),
              _dialogActions(ctx, r, nameCtrl, phoneCtrl),
            ],
          ),
        ),
      ),
    );
  }

  /// All addresses on file for this customer, listed in the detail dialog.
  Widget _addressesSection(Map<String, dynamic> r) {
    final list = ((r['addresses'] as List?) ?? const [])
        .cast<Map<String, dynamic>>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.location_on_outlined, size: 16),
            const SizedBox(width: 6),
            Text(
              'العناوين المسجلة (${list.length})',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (list.isEmpty)
          const Text(
            'لا توجد عناوين مسجلة لهذا العميل',
            style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
          )
        else
          for (var i = 0; i < list.length; i++)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.grey.withAlpha(18),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if ((list[i]['is_default'] as int? ?? 0) == 1)
                    const Padding(
                      padding: EdgeInsetsDirectional.only(end: 6),
                      child: Icon(
                        Icons.star,
                        size: 13,
                        color: AppTheme.primaryColor,
                      ),
                    ),
                  Expanded(
                    child: Text(
                      _formatAddress(list[i]),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    tooltip: 'تعديل العنوان',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 30,
                      minHeight: 30,
                    ),
                    onPressed: () => _editAddress(r, list[i]),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 16),
                    color: AppTheme.errorColor,
                    tooltip: 'حذف العنوان',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 30,
                      minHeight: 30,
                    ),
                    onPressed: () => _deleteAddress(r, list[i]),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  Future<void> _editAddress(
    Map<String, dynamic> r,
    Map<String, dynamic> addr,
  ) async {
    final id = addr['id'] as String? ?? '';
    if (id.isEmpty) return;
    final ctrl = TextEditingController(text: addr['address'] as String? ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تعديل العنوان'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'العنوان',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    if (result == null || result.isEmpty || !mounted) return;
    await OfflineDatabaseService.updateCustomerAddressText(id, result);
    if (!mounted) return;
    Navigator.of(context).pop();
    await _load(_currentBranchId);
  }

  Future<void> _deleteAddress(
    Map<String, dynamic> r,
    Map<String, dynamic> addr,
  ) async {
    final id = addr['id'] as String? ?? '';
    if (id.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text(
            'حذف العنوان',
            style: TextStyle(color: AppTheme.errorColor),
          ),
          content: Text(
            'سيتم حذف هذا العنوان من بيانات العميل.\n\n'
            '${_formatAddress(addr)}\n\n'
            'الطلبات السابقة لن تتأثر.',
          ),
          actionsAlignment: MainAxisAlignment.spaceBetween,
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
              child: const Text('حذف', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await OfflineDatabaseService.deleteCustomerAddressLocal(id);
    if (!mounted) return;
    Navigator.of(context).pop();
    await _load(_currentBranchId);
  }

  Widget _dialogHeader(BuildContext ctx, Map<String, dynamic> r) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.black12)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'تعديل العميل',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 20),
            onPressed: () => Navigator.pop(ctx),
          ),
        ],
      ),
    );
  }

  Widget _statsRow(Map<String, dynamic> r) {
    final orders = (r['total_orders'] as num?)?.toInt() ?? 0;
    final spent = (r['total_spent'] as num?)?.toDouble() ?? 0.0;
    return Row(
      children: [
        _statChip('الطلبات', '$orders'),
        const SizedBox(width: 8),
        _statChip('المشتريات', Formatters.formatCurrency(spent)),
      ],
    );
  }

  Widget _statChip(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.grey.withAlpha(15),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
          ),
          Text(
            value,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }

  Widget _editFields(
    TextEditingController nameCtrl,
    TextEditingController phoneCtrl,
  ) {
    return Column(
      children: [
        TextField(
          controller: nameCtrl,
          decoration: const InputDecoration(
            labelText: 'الاسم',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: phoneCtrl,
          decoration: const InputDecoration(
            labelText: 'رقم الهاتف',
            border: OutlineInputBorder(),
          ),
          keyboardType: TextInputType.phone,
        ),
      ],
    );
  }

  /// Past orders, read from SQLite by phone.
  ///
  /// This used to ask the server for orders under the customer's id. An order
  /// rung up at the till carries no server customer id, so the section was
  /// empty for exactly the customers this screen is about. Phone is the key
  /// the orders actually carry.
  Widget _ordersSection(String phone) {
    final branchId = _currentBranchId;
    if (branchId == null || phone.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'الطلبات السابقة',
          style: Theme.of(
            context,
          ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        FutureBuilder<List<Order>>(
          future: LocalDatabase.getOrdersByCustomerPhone(phone),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              );
            }
            if (snapshot.hasError) {
              return Text(
                'فشل تحميل الطلبات: ${snapshot.error}',
                style: TextStyle(color: Colors.red[400], fontSize: 12),
              );
            }
            final orders = snapshot.data ?? [];
            if (orders.isEmpty) {
              return const Text(
                'لا يوجد طلبات سابقة',
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
              );
            }
            return Column(children: orders.map((o) => _orderRow(o)).toList());
          },
        ),
      ],
    );
  }

  Widget _orderRow(Order o) {
    String statusLabel;
    Color statusColor;
    switch (o.status) {
      case 'COMPLETED':
        statusLabel = 'مكتمل';
        statusColor = Colors.green;
        break;
      case 'CANCELLED':
        statusLabel = 'ملغي';
        statusColor = Colors.red;
        break;
      case 'DELIVERED':
        statusLabel = 'تم التوصيل';
        statusColor = Colors.blue;
        break;
      default:
        statusLabel = o.status;
        statusColor = Colors.orange;
    }
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.black12)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '#${o.simpleOrderNumber.isNotEmpty ? o.simpleOrderNumber : o.id.substring(0, 7)}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  Formatters.formatRelativeTime(o.createdAt),
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: statusColor.withAlpha(20),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              statusLabel,
              style: TextStyle(fontSize: 11, color: statusColor),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            Formatters.formatCurrency(o.total),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }

  Widget _dialogActions(
    BuildContext ctx,
    Map<String, dynamic> r,
    TextEditingController nameCtrl,
    TextEditingController phoneCtrl,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Colors.black12)),
      ),
      child: Row(
        children: [
          OutlinedButton.icon(
            icon: const Icon(Icons.delete_outline, size: 18),
            label: const Text('حذف'),
            style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
            onPressed: () => _confirmDelete(ctx, r),
          ),
          const Spacer(),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          const SizedBox(width: 8),
          ElevatedButton(
            onPressed: () => _saveCustomer(ctx, r, nameCtrl, phoneCtrl),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext dialogCtx,
    Map<String, dynamic> r,
  ) async {
    final confirmed = await showDialog<bool>(
      context: dialogCtx,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف العميل'),
        content: Text('هل أنت متأكد من حذف العميل "${r['name'] ?? ''}"؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (!dialogCtx.mounted || !mounted) return;
    final api = context.read<RestaurantApiService>();
    final branchId = _currentBranchId;
    final customerId = r['id'] as String;
    try {
      if (branchId != null) {
        await api.deleteBranchCustomer(branchId, customerId);
      }
      await OfflineDatabaseService.deleteCustomer(customerId);
      if (dialogCtx.mounted) Navigator.pop(dialogCtx);
      if (mounted) _load(branchId);
    } catch (e) {
      if (dialogCtx.mounted) {
        ScaffoldMessenger.of(
          dialogCtx,
        ).showSnackBar(SnackBar(content: Text('فشل حذف العميل: $e')));
      }
    }
  }

  Future<void> _saveCustomer(
    BuildContext dialogCtx,
    Map<String, dynamic> r,
    TextEditingController nameCtrl,
    TextEditingController phoneCtrl,
  ) async {
    final api = context.read<RestaurantApiService>();
    final branchId = _currentBranchId;
    if (branchId == null) return;
    try {
      await api.updateBranchCustomer(branchId, r['id'] as String, {
        'name': nameCtrl.text.trim(),
        'phone': phoneCtrl.text.trim(),
      });
    } catch (e) {
      if (dialogCtx.mounted) {
        ScaffoldMessenger.of(
          dialogCtx,
        ).showSnackBar(SnackBar(content: Text('فشل حفظ التغييرات: $e')));
      }
      return;
    }
    try {
      final restaurantId = await LocalDatabase.resolveRestaurantId();
      if (restaurantId != null && restaurantId.isNotEmpty) {
        await OfflineDatabaseService.saveCustomer({
          'id': r['id'],
          'name': nameCtrl.text.trim(),
          'phone': phoneCtrl.text.trim(),
        }, restaurantId);
      }
    } catch (e) {
      Log.w('Customers', '_saveCustomer failed', e);
    }
    if (dialogCtx.mounted) Navigator.pop(dialogCtx);
    if (mounted) _load(branchId);
  }
}

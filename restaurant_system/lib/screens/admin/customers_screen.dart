import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/providers/customers_provider.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/utils/formatters.dart';
import 'package:restaurant_system/providers/pos_provider.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';
import 'package:restaurant_system/services/local_database.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});
  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  final _searchController = TextEditingController();
  List<Customer> _allCustomers = [];
  List<Customer> _customers = [];
  bool _isLoading = false;
  bool _showInactive = false;
  String? _error;
  String _sortBy = 'lastOrderAt';
  bool _sortAsc = false;
  BranchProvider? _branchProvider;
  String? _lastBranchId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadCustomers();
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
    if (mounted) _loadCustomers();
  }

  @override
  void dispose() {
    _branchProvider?.removeListener(_onBranchChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _setupSocketListeners() {
    try {
      final posProvider = context.read<PosProvider>();
      posProvider.socketService.on('customer:new', (_) {
        if (mounted) _loadCustomers();
      });
      posProvider.socketService.on('customer:updated', (_) {
        if (mounted) _loadCustomers();
      });
      posProvider.socketService.on('order:new', (_) {
        if (mounted) _loadCustomers();
      });
    } catch (_) {}
  }

  void _applyFilter() {
    _customers = _allCustomers
        .where((c) => _showInactive ? true : c.isActive)
        .toList();
  }

  // ─── Helpers ──────────────────────────────────────────────────────────────

  static Customer _rowToCustomer(Map<String, dynamic> r) => Customer(
        id: r['id'] as String? ?? '',
        phone: r['phone'] as String? ?? '',
        name: r['name'] as String?,
        totalOrders: (r['total_orders'] as int?) ?? 0,
        totalSpent: (r['total_spent'] as num?)?.toDouble() ?? 0,
        firstOrderAt: r['first_order_at'] != null
            ? DateTime.tryParse(r['first_order_at'] as String)
            : null,
        lastOrderAt: r['last_order_at'] != null
            ? DateTime.tryParse(r['last_order_at'] as String)
            : null,
      );

  bool _isValidCustomer(Customer c) =>
      c.phone != '0000000000' &&
      c.phone.isNotEmpty &&
      (c.name ?? '') != 'عميل نقدي';

  List<Customer> _localSearch(List<Customer> list, String query) {
    if (query.isEmpty) return list;
    final q = query.toLowerCase();
    return list
        .where((c) =>
            (c.name?.toLowerCase().contains(q) ?? false) ||
            c.phone.contains(q))
        .toList();
  }

  // ─── Loading ──────────────────────────────────────────────────────────────

  Future<void> _loadCustomers() async {
    final branchId = context.read<BranchProvider>().currentBranchId;
    if (branchId == null) return;

    final restaurantId = await LocalDatabase.resolveRestaurantId();
    final rows = restaurantId != null
        ? await LocalDatabase.getLocalCustomers(restaurantId)
        : <Map<String, dynamic>>[];

    if (!mounted) return;
    setState(() {
      _error = null;
      if (rows.isNotEmpty) {
        final local = rows.map(_rowToCustomer).where(_isValidCustomer).toList();
        _allCustomers = _localSearch(local, _searchController.text.trim());
        _applyFilter();
      }
      _isLoading = false;
    });

    _refreshCustomersInBackground(branchId);
  }

  Future<void> _refreshCustomersInBackground(String branchId) async {
    try {
      final api = context.read<RestaurantApiService>();
      final all = await api.getBranchCustomers(branchId, search: _searchController.text.trim())
          .timeout(const Duration(seconds: 5));
      if (!mounted) return;
      setState(() {
        _allCustomers = all.where(_isValidCustomer).toList();
        _applyFilter();
      });
    } catch (_) {}
  }

  Future<void> _search(String query) async {
    final branchId = context.read<BranchProvider>().currentBranchId;
    if (branchId == null) return;
    setState(() { _isLoading = true; _error = null; });

    // Try server search first (includes customers not yet in local DB).
    try {
      final api = context.read<RestaurantApiService>();
      final all = await api.getBranchCustomers(branchId, search: query);
      if (mounted) {
        _allCustomers = all.where(_isValidCustomer).toList();
        _applyFilter();
      }
      if (mounted) setState(() => _isLoading = false);
      return;
    } catch (_) {}

    // Offline fallback: client-side filter on local customers.
    final restaurantId = await LocalDatabase.resolveRestaurantId();
    if (restaurantId != null) {
      final rows = await LocalDatabase.getLocalCustomers(restaurantId);
      final all = rows.map(_rowToCustomer).where(_isValidCustomer).toList();
      if (mounted) {
        _allCustomers = _localSearch(all, query);
        _applyFilter();
      }
    }
    if (mounted) setState(() => _isLoading = false);
  }

  void _sort(String field) {
    setState(() {
      if (_sortBy == field) {
        _sortAsc = !_sortAsc;
      } else {
        _sortBy = field;
        _sortAsc = field == 'totalSpent' || field == 'totalOrders'
            ? true
            : false;
      }
      _customers.sort((a, b) {
        int cmp;
        switch (field) {
          case 'totalSpent':
            cmp = a.totalSpent.compareTo(b.totalSpent);
          case 'totalOrders':
            cmp = a.totalOrders.compareTo(b.totalOrders);
          case 'lastOrderAt':
            cmp = (a.lastOrderAt ?? DateTime(2000)).compareTo(
              b.lastOrderAt ?? DateTime(2000),
            );
          default:
            cmp = 0;
        }
        return _sortAsc ? cmp : -cmp;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return BranchAwareScaffold(bodyBuilder: (branchId) => _buildContent(branchId));
  }

  Widget _buildContent(String branchId) {
    return Stack(
      children: [
        _buildAllCustomersTab(),
        Positioned(
          bottom: 24,
          right: 24,
          child: FloatingActionButton.extended(
            onPressed: () => _showCreateCustomerDialog(branchId),
            icon: const Icon(Icons.person_add),
            label: const Text('إنشاء عميل'),
          ),
        ),
      ],
    );
  }

  Widget _buildAllCustomersTab() {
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
                          'العملاء (${_customers.length})',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.refresh),
                          onPressed: _loadCustomers,
                          tooltip: 'تحديث',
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
                    'العملاء (${_customers.length})',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(width: 300, child: _buildSearchField()),
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text('غير النشطين', style: TextStyle(fontSize: 12)),
                    selected: _showInactive,
                    onSelected: (v) => setState(() { _showInactive = v; _applyFilter(); }),
                    visualDensity: VisualDensity.compact,
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.refresh),
                    onPressed: _loadCustomers,
                    tooltip: 'تحديث',
                  ),
                ],
              );
            },
          ),
        ),
        const Divider(height: 1),
        if (_isLoading)
          const Expanded(child: Center(child: CircularProgressIndicator()))
        else if (_error != null)
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline, size: 48, color: Colors.red),
                  const SizedBox(height: 12),
                  Text(
                    'خطأ في تحميل العملاء',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: const TextStyle(
                      color: AppTheme.textSecondary, fontSize: 13,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton.tonalIcon(
                    onPressed: _loadCustomers,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('إعادة المحاولة'),
                  ),
                ],
              ),
            ),
          )
        else if (_customers.isEmpty)
          const Expanded(
            child: Center(
              child: Text(
                'لا يوجد عملاء',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          Expanded(child: _buildTable()),
      ],
    );
  }

  void _showCreateCustomerDialog(String branchId) {
    final phoneController = TextEditingController();
    final nameController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إنشاء عميل جديد'),
        content: SizedBox(
          width: 400,
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: phoneController,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'رقم الهاتف *',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.phone),
                  ),
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? 'رقم الهاتف مطلوب' : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'الاسم',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.person),
                  ),
                ),
                const SizedBox(height: 24),
                StatefulBuilder(
                  builder: (ctx2, setS) {
                    bool saving = false;
                    return FilledButton.icon(
                      onPressed: saving ? null // ignore: dead_code
                          : () async {
                              if (!formKey.currentState!.validate()) return;
                              setS(() => saving = true);
                              final api = context.read<RestaurantApiService>();
                              Customer? customer;
                              String? errorMsg;
                              try {
                                customer = await api.createBranchCustomer(branchId, {
                                  'phone': phoneController.text.trim(),
                                  if (nameController.text.trim().isNotEmpty) 'name': nameController.text.trim(),
                                });
                              } catch (e) {
                                errorMsg = e.toString();
                              }
                              if (!ctx.mounted) return;
                              if (customer != null) {
                                Navigator.pop(ctx);
                                _loadCustomers();
                              } else {
                                setS(() => saving = false);
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  SnackBar(
                                    content: Text(errorMsg ?? 'فشل إنشاء العميل'),
                                    backgroundColor: Colors.red,
                                  ),
                                );
                              }
                            },
                      icon: saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.person_add),
                      label: const Text('إنشاء عميل'),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTable() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: IntrinsicWidth(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildTableHeader(),
            ..._customers.map((c) => _buildCustomerRow(c)),
          ],
        ),
      ),
    );
  }

  Widget _buildTableHeader() {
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
          _sortableHeader('الطلبات', 'totalOrders', width: 80),
          _sortableHeader('المشتريات', 'totalSpent', width: 120),
          _sortableHeader('آخر طلب', 'lastOrderAt', width: 140),
          const SizedBox(
            width: 100,
            child: Text(
              'إجراءات',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sortableHeader(String label, String field, {double width = 80}) {
    return SizedBox(
      width: width,
      child: InkWell(
        onTap: () => _sort(field),
        child: Row(
          mainAxisSize: MainAxisSize.min,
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

  Widget _buildCustomerRow(Customer customer) {
    final index = _customers.indexOf(customer);
    final isInactive = !customer.isActive;
    return InkWell(
      onTap: () => _showCustomerDetails(context, customer),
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
            const SizedBox(width: 40, child: Text('#', style: TextStyle(fontSize: 12))),
            SizedBox(
              width: 160,
              child: Text(
                customer.name ?? 'بدون اسم',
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
                Formatters.formatPhoneNumber(customer.phone),
                style: TextStyle(fontSize: 12, color: isInactive ? AppTheme.textSecondary : null),
              ),
            ),
            SizedBox(
              width: 80,
              child: Text(
                '${customer.totalOrders}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12),
              ),
            ),
            SizedBox(
              width: 120,
              child: Text(
                Formatters.formatCurrency(customer.totalSpent),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12),
              ),
            ),
            SizedBox(
              width: 140,
              child: Text(
                customer.lastOrderAt != null
                    ? Formatters.formatRelativeTime(customer.lastOrderAt!)
                    : '-',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
              ),
            ),
            SizedBox(
              width: 100,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (isInactive)
                    IconButton(
                      icon: const Icon(Icons.restore, size: 18, color: AppTheme.successColor),
                      onPressed: () {
                        final branchId = context.read<BranchProvider>().currentBranchId ?? '';
                        final api = context.read<RestaurantApiService>();
                        _reactivateCustomer(customer, branchId, api);
                      },
                      tooltip: 'إعادة تفعيل',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    )
                  else ...[
                    IconButton(
                      icon: const Icon(Icons.edit, size: 18),
                      onPressed: () => _showEditCustomerDialog(customer),
                      tooltip: 'تعديل',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.delete, size: 18, color: Colors.red),
                      onPressed: () => _confirmDeleteCustomer(customer),
                      tooltip: 'حذف',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchField() {
    return TextField(
      controller: _searchController,
      decoration: InputDecoration(
        hintText: 'البحث بالاسم أو رقم الهاتف...',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: _searchController.text.isNotEmpty
            ? IconButton(
                icon: const Icon(Icons.clear),
                onPressed: () {
                  _searchController.clear();
                  _search('');
                },
              )
            : null,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        isDense: true,
      ),
      onSubmitted: _search,
    );
  }

  void _showCustomerDetails(BuildContext context, Customer customer) {
    final provider = context.read<CustomersProvider>();
    provider.selectCustomer(customer.id);
    showDialog(
      context: context,
      builder: (ctx) => Consumer<CustomersProvider>(
        builder: (context, cp, _) {
          final c = cp.selectedCustomer;
          if (c == null) return const SizedBox();
          return Dialog(
            insetPadding: const EdgeInsets.all(24),
            child: _CustomerDetailsContent(
              customer: c,
              orders: cp.customerOrders,
            ),
          );
        },
      ),
    );
  }

  void _showEditCustomerDialog(Customer customer) {
    final nameController = TextEditingController(text: customer.name ?? '');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تعديل العميل'),
        content: SizedBox(
          width: 350,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'رقم الهاتف: ${Formatters.formatPhoneNumber(customer.phone)}',
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: nameController,
                decoration: const InputDecoration(
                  labelText: 'الاسم',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () async {
              final branchId = context.read<BranchProvider>().currentBranchId ?? '';
              final api = context.read<RestaurantApiService>();
              bool success = false;
              try {
                await api.updateBranchCustomer(branchId, customer.id, {'name': nameController.text.trim()});
                success = true;
              } catch (_) {}
              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) {
                if (success) {
                  _loadCustomers();
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('فشل التحديث'), backgroundColor: Colors.red),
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

  Future<void> _confirmDeleteCustomer(Customer customer) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد حذف العميل'),
        content: Text(
          'هل أنت متأكد من حذف العميل "${customer.name ?? customer.phone}"؟\n'
          'إذا كان لديه طلبات سيتم تعطيله فقط.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      final branchId = context.read<BranchProvider>().currentBranchId ?? '';
      final api = context.read<RestaurantApiService>();
      Map<String, dynamic>? result;
      try {
        result = await api.deleteBranchCustomer(branchId, customer.id);
      } catch (_) {}
      if (mounted) {
        _loadCustomers();
        if (result == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('فشل حذف العميل'), backgroundColor: Colors.red),
          );
        }
      }
    }
  }

  Future<void> _reactivateCustomer(Customer customer, String branchId, RestaurantApiService api) async {
    try {
      await api.reactivateBranchCustomer(branchId, customer.id);
      if (mounted) {
        _loadCustomers();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('فشل الإعادة: $e'), backgroundColor: AppTheme.errorColor),
        );
      }
    }
  }
}

class _CustomerDetailsContent extends StatefulWidget {
  final Customer customer;
  final List<Order> orders;
  const _CustomerDetailsContent({required this.customer, required this.orders});
  @override
  State<_CustomerDetailsContent> createState() =>
      _CustomerDetailsContentState();
}

class _CustomerDetailsContentState extends State<_CustomerDetailsContent> {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 700,
      constraints: const BoxConstraints(maxHeight: 600),
      child: DefaultTabController(
        length: 3,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor: AppTheme.accentColor.withAlpha(26),
                    child: Text(
                      (widget.customer.name ?? '?')
                          .substring(0, 1)
                          .toUpperCase(),
                      style: const TextStyle(
                        color: AppTheme.accentColor,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.customer.name ?? 'بدون اسم',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          Formatters.formatPhoneNumber(widget.customer.phone),
                          style: TextStyle(
                            color: AppTheme.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  _statCard(
                    'الطلبات',
                    '${widget.customer.totalOrders}',
                    Colors.blue,
                  ),
                  const SizedBox(width: 12),
                  _statCard(
                    'إجمالي المشتريات',
                    Formatters.formatCurrency(widget.customer.totalSpent),
                    Colors.green,
                  ),
                  const SizedBox(width: 12),
                  _statCard(
                    'أول طلب',
                    widget.customer.firstOrderAt != null
                        ? Formatters.formatDate(widget.customer.firstOrderAt!)
                        : '-',
                    Colors.orange,
                  ),
                  const SizedBox(width: 12),
                  _statCard(
                    'آخر طلب',
                    widget.customer.lastOrderAt != null
                        ? Formatters.formatDate(widget.customer.lastOrderAt!)
                        : '-',
                    Colors.purple,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            TabBar(
              tabs: const [
                Tab(text: 'العناوين'),
                Tab(text: 'الطلبات'),
                Tab(text: 'تعديل'),
              ],
              labelColor: AppTheme.primaryColor,
              unselectedLabelColor: AppTheme.textSecondary,
            ),
            Flexible(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: TabBarView(
                  children: [
                    _buildAddressesTab(),
                    _buildOrdersTab(),
                    _buildEditTab(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statCard(String label, String value, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: color.withAlpha(20),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 16,
                color: color,
              ),
            ),
            Text(
              label,
              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAddressesTab() {
    final addrs = widget.customer.addresses;
    if (addrs.isEmpty) {
      return const Center(child: Text('لا توجد عناوين مسجلة'));
    }
    return ListView.builder(
      itemCount: addrs.length,
      itemBuilder: (context, index) {
        final addr = addrs[index];
        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            leading: Icon(
              addr.isDefault ? Icons.home : Icons.location_on,
              color: AppTheme.secondaryColor,
            ),
            title: Text(
              addr.label ?? 'عنوان',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Text(
              '${addr.address}${addr.areaName != null ? ' - ${addr.areaName}' : ''}${addr.building != null ? ' - مبنى ${addr.building}' : ''}${addr.floor != null ? ' - دور ${addr.floor}' : ''}',
              style: const TextStyle(fontSize: 12),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!addr.isDefault)
                  TextButton(
                    onPressed: () => _setDefaultAddress(addr.id),
                    child: const Text(
                      'تعيين افتراضي',
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
                IconButton(
                  icon: const Icon(Icons.edit, size: 18),
                  onPressed: () => _editAddress(addr),
                ),
                IconButton(
                  icon: const Icon(Icons.delete, size: 18, color: Colors.red),
                  onPressed: () => _deleteAddress(addr.id),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildOrdersTab() {
    if (widget.orders.isEmpty) {
      return const Center(child: Text('لا توجد طلبات'));
    }
    return ListView.builder(
      itemCount: widget.orders.length,
      itemBuilder: (context, index) {
        final order = widget.orders[index];
        return Card(
          margin: const EdgeInsets.only(bottom: 6),
          child: ListTile(
            leading: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: order.status == 'COMPLETED'
                    ? Colors.green.withAlpha(26)
                    : Colors.orange.withAlpha(26),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                order.statusLabel,
                style: TextStyle(
                  fontSize: 10,
                  color: order.status == 'COMPLETED'
                      ? Colors.green
                      : Colors.orange,
                ),
              ),
            ),
            title: Text(
              '#${order.orderNumber}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
            subtitle: Text(
              '${Formatters.formatDateTime(order.createdAt)} - ${order.typeLabel}',
              style: const TextStyle(fontSize: 11),
            ),
            trailing: Text(
              Formatters.formatCurrency(order.total),
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: Colors.green,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildEditTab() {
    final nameController = TextEditingController(
      text: widget.customer.name ?? '',
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'تعديل اسم العميل',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: nameController,
          decoration: const InputDecoration(
            labelText: 'الاسم',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () async {
            final provider = context.read<CustomersProvider>();
            await provider.updateCustomer(widget.customer.id, {
              'name': nameController.text.trim(),
            });
            if (mounted) {
              Navigator.pop(context);
            }
          },
          child: const Text('حفظ'),
        ),
      ],
    );
  }

  Future<void> _setDefaultAddress(String addressId) async {
    try {
      final provider = context.read<CustomersProvider>();
      await provider.apiService.updateCustomerAddress(addressId, {
        'isDefault': true,
      });
      if (mounted) {
        provider.selectCustomer(widget.customer.id);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('خطأ: $e')));
      }
    }
  }

  void _editAddress(CustomerAddress addr) {
    final labelController = TextEditingController(text: addr.label ?? '');
    final addressController = TextEditingController(text: addr.address);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تعديل العنوان'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: labelController,
                decoration: const InputDecoration(
                  labelText: 'الوسم',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: addressController,
                decoration: const InputDecoration(
                  labelText: 'العنوان',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () async {
              try {
                final provider = context.read<CustomersProvider>();
                await provider.apiService.updateCustomerAddress(addr.id, {
                  'label': labelController.text.trim(),
                  'address': addressController.text.trim(),
                });
                if (ctx.mounted) {
                  Navigator.pop(ctx);
                  provider.selectCustomer(widget.customer.id);
                }
              } catch (e) {
                if (ctx.mounted)
                  ScaffoldMessenger.of(
                    ctx,
                  ).showSnackBar(SnackBar(content: Text('خطأ: $e')));
              }
            },
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteAddress(String addressId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد الحذف'),
        content: const Text('هل أنت متأكد من حذف هذا العنوان؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      try {
        final provider = context.read<CustomersProvider>();
        await provider.apiService.deleteCustomerAddress(addressId);
        if (mounted) {
          provider.selectCustomer(widget.customer.id);
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('خطأ: $e')));
        }
      }
    }
  }
}

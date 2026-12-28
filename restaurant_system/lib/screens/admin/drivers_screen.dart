import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/driver_model.dart';
import 'package:quickserve_shared/providers/drivers_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';

// ── Palette ────────────────────────────────────────────────────────────────
const _kBg = Color(0xFF0F172A);
const _kCard = Color(0xFF1E293B);
const _kHeader = Color(0xFF1E3A5F);
const _kRowEven = Color(0xFF1E293B);
const _kRowOdd = Color(0xFF1A2744);
const _kBorder = Color(0xFF2D3E55);
const _kText = Color(0xFFE2E8F0);
const _kTextMuted = Color(0xFF94A3B8);
const _kAccent = Color(0xFF3B82F6);

class DriversScreen extends StatefulWidget {
  const DriversScreen({super.key});
  @override
  State<DriversScreen> createState() => _DriversScreenState();
}

class _DriversScreenState extends State<DriversScreen> {
  bool _showInactive = false;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _searchController.addListener(
      () => setState(() => _searchQuery = _searchController.text.trim()),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<DriversProvider>().loadDrivers();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  DriversProvider get _provider => context.read<DriversProvider>();

  // ── CRUD actions ─────────────────────────────────────────────────────────

  Future<void> _addDriver() async {
    final result = await _showDriverDialog();
    if (result == null) return;
    try {
      await _provider.addDriver(result['name']!, result['phone'] ?? '');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _editDriver(Driver driver) async {
    final result = await _showDriverDialog(driver: driver);
    if (result == null) return;
    try {
      await _provider.updateDriver(
        driver.id,
        name: result['name'] ?? driver.name,
        phone: result['phone'] ?? driver.phone,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _toggleDriverStatus(Driver driver) async {
    try {
      await _provider.updateDriver(driver.id, isActive: !driver.isActive);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _deleteDriver(Driver driver) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: _kCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          title: const Text(
            'حذف السواق',
            style: TextStyle(color: _kText, fontWeight: FontWeight.bold),
          ),
          content: Text(
            'هل أنت متأكد من حذف "${driver.name}"؟\n'
            'إذا كان لديه توصيلات سيتم تعطيله فقط.',
            style: const TextStyle(color: _kTextMuted),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء', style: TextStyle(color: _kTextMuted)),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(backgroundColor: Colors.red[700]),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    try {
      await _provider.deleteDriver(driver.id);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
      );
    }
  }

  // ── Add / Edit dialog ─────────────────────────────────────────────────────

  Future<Map<String, String>?> _showDriverDialog({Driver? driver}) async {
    final nameController = TextEditingController(text: driver?.name ?? '');
    final phoneController = TextEditingController(text: driver?.phone ?? '');
    final formKey = GlobalKey<FormState>();
    return showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: _kCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          title: Row(
            children: [
              Icon(
                driver != null ? Icons.edit : Icons.person_add,
                color: _kAccent,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                driver != null ? 'تعديل السواق' : 'إضافة سواق',
                style: const TextStyle(
                  color: _kText,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ],
          ),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _darkField(
                  controller: nameController,
                  label: 'الاسم',
                  icon: Icons.person_outline,
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? 'الاسم مطلوب' : null,
                ),
                const SizedBox(height: 14),
                _darkField(
                  controller: phoneController,
                  label: 'رقم الهاتف',
                  icon: Icons.phone_outlined,
                  keyboardType: TextInputType.phone,
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'رقم الهاتف مطلوب'
                      : null,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء', style: TextStyle(color: _kTextMuted)),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.pop(ctx, {
                    'name': nameController.text.trim(),
                    'phone': phoneController.text.trim(),
                  });
                }
              },
              style: FilledButton.styleFrom(backgroundColor: _kAccent),
              child: Text(driver != null ? 'حفظ' : 'إضافة'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _darkField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    TextInputType? keyboardType,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      validator: validator,
      style: const TextStyle(color: _kText),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: _kTextMuted),
        prefixIcon: Icon(icon, color: _kTextMuted, size: 18),
        filled: true,
        fillColor: _kBg,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: _kBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: _kBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: _kAccent, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Colors.red),
        ),
      ),
    );
  }

  // ── Driver details dialog ─────────────────────────────────────────────────

  Future<void> _showDriverDetails(Driver driver) async {
    final orders = await OfflineDatabaseService.getDriverOrders(driver.id);
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: Dialog(
          backgroundColor: _kCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Header
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  decoration: const BoxDecoration(
                    color: _kHeader,
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(14),
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white70),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                      const Spacer(),
                      Text(
                        driver.name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 10),
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: _kAccent.withAlpha(80),
                        child: Text(
                          driver.name.isNotEmpty
                              ? driver.name[0].toUpperCase()
                              : '?',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // Stat cards
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      _StatCard(
                        label: 'التوصيلات',
                        value: '${driver.totalDeliveries}',
                        icon: Icons.delivery_dining,
                        color: Colors.orange,
                      ),
                      const SizedBox(width: 12),
                      _StatCard(
                        label: 'المحصل',
                        value:
                            '${driver.totalCollected.toStringAsFixed(0)} ج.م',
                        icon: Icons.account_balance_wallet,
                        color: Colors.green,
                      ),
                      const SizedBox(width: 12),
                      _StatCard(
                        label: 'الحالة',
                        value: driver.isActive ? 'نشط' : 'موقف',
                        icon: driver.isActive
                            ? Icons.check_circle
                            : Icons.cancel,
                        color: driver.isActive ? Colors.green : Colors.red,
                      ),
                    ],
                  ),
                ),
                if (driver.phone.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        const Icon(Icons.phone, size: 16, color: _kTextMuted),
                        const SizedBox(width: 8),
                        Text(
                          driver.phone,
                          style: const TextStyle(fontSize: 14, color: _kText),
                        ),
                        const Spacer(),
                        Text(
                          '${driver.totalDeliveries} توصيل',
                          style: const TextStyle(
                            color: _kTextMuted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                const Divider(color: _kBorder, height: 24),
                if (orders.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        const Text(
                          'الطلبات',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            color: _kText,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${orders.length} طلب',
                          style: const TextStyle(
                            color: _kTextMuted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (orders.isNotEmpty)
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      itemCount: orders.length,
                      separatorBuilder: (_, _) =>
                          const Divider(height: 1, color: _kBorder),
                      itemBuilder: (_, i) {
                        final o = orders[i];
                        final orderNum =
                            (o['simple_order_number'] as String?)?.isNotEmpty ==
                                true
                            ? o['simple_order_number'] as String
                            : (o['order_number'] as String? ?? '');
                        final customerName =
                            o['customer_name'] as String? ?? '';
                        final total = ((o['total'] as num?) ?? 0).toDouble();
                        final isPaid = (o['is_paid'] as int? ?? 0) == 1;
                        return ListTile(
                          dense: true,
                          title: Text(
                            '$orderNum  —  $customerName',
                            textAlign: TextAlign.right,
                            style: const TextStyle(fontSize: 13, color: _kText),
                          ),
                          trailing: Text(
                            '${total.toStringAsFixed(0)} ج.م',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: isPaid ? Colors.green : Colors.red,
                              fontSize: 13,
                            ),
                          ),
                          leading: Icon(
                            isPaid ? Icons.check_circle : Icons.pending,
                            size: 18,
                            color: isPaid ? Colors.green : Colors.orange,
                          ),
                        );
                      },
                    ),
                  )
                else
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(
                      child: Text(
                        'لا توجد طلبات لهذا السواق',
                        style: TextStyle(color: _kTextMuted),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<DriversProvider>();
    final isLoading = provider.isLoading && provider.drivers.isEmpty;
    final error = provider.error;
    final allDrivers = provider.drivers;

    return BranchAwareScaffold(
      bodyBuilder: (_) => _buildContent(allDrivers, isLoading, error),
    );
  }

  Widget _buildContent(List<Driver> allDrivers, bool isLoading, String? error) {
    // Filter: active/inactive + search
    final afterActive = _showInactive
        ? allDrivers
        : allDrivers.where((d) => d.isActive).toList();

    final q = _searchQuery.toLowerCase();
    final drivers = q.isEmpty
        ? afterActive
        : afterActive
              .where(
                (d) =>
                    d.name.toLowerCase().contains(q) ||
                    d.phone.toLowerCase().contains(q),
              )
              .toList();

    return Container(
      color: _kBg,
      child: Column(
        children: [
          // ── Top bar ─────────────────────────────────────────────
          _buildTopBar(drivers.length),

          // ── Body ────────────────────────────────────────────────
          if (isLoading)
            const Expanded(
              child: Center(child: CircularProgressIndicator(color: _kAccent)),
            )
          else if (error != null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.error_outline, size: 52, color: Colors.red[300]),
                    const SizedBox(height: 14),
                    Text(
                      error,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.red[300], fontSize: 14),
                    ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('إعادة المحاولة'),
                      onPressed: () => _provider.loadDrivers(),
                      style: FilledButton.styleFrom(backgroundColor: _kAccent),
                    ),
                  ],
                ),
              ),
            )
          else if (drivers.isEmpty)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.local_shipping_outlined,
                      size: 56,
                      color: _kTextMuted,
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _searchQuery.isNotEmpty
                          ? 'لا توجد نتائج للبحث'
                          : 'لا يوجد سواقين',
                      style: const TextStyle(color: _kTextMuted, fontSize: 15),
                    ),
                  ],
                ),
              ),
            )
          else
            Expanded(
              child: Column(
                children: [
                  _buildTableHeader(),
                  Expanded(
                    child: ListView.builder(
                      itemCount: drivers.length,
                      itemBuilder: (_, i) => _buildTableRow(drivers[i], i),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ── Top bar ───────────────────────────────────────────────────────────────

  Widget _buildTopBar(int count) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: _kCard,
        border: Border(bottom: BorderSide(color: _kBorder)),
      ),
      child: Row(
        children: [
          // Title + badge
          const Icon(Icons.local_shipping, color: _kAccent, size: 20),
          const SizedBox(width: 8),
          const Text(
            'السواقين',
            style: TextStyle(
              color: _kText,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: _kAccent.withAlpha(40),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '$count',
              style: const TextStyle(
                color: _kAccent,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),

          const Spacer(),

          // Search field
          SizedBox(
            width: 200,
            height: 36,
            child: TextField(
              controller: _searchController,
              textDirection: TextDirection.rtl,
              style: const TextStyle(color: _kText, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'بحث بالاسم أو الهاتف...',
                hintStyle: const TextStyle(color: _kTextMuted, fontSize: 12),
                prefixIcon: const Icon(
                  Icons.search,
                  color: _kTextMuted,
                  size: 18,
                ),
                suffixIcon: _searchQuery.isNotEmpty
                    ? GestureDetector(
                        onTap: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                        child: const Icon(
                          Icons.close,
                          color: _kTextMuted,
                          size: 16,
                        ),
                      )
                    : null,
                filled: true,
                fillColor: _kBg,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: _kBorder),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: _kBorder),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: _kAccent, width: 1.5),
                ),
              ),
            ),
          ),

          const SizedBox(width: 12),

          // Show inactive toggle
          Row(
            children: [
              const Text(
                'غير النشطين',
                style: TextStyle(color: _kTextMuted, fontSize: 12),
              ),
              const SizedBox(width: 4),
              Transform.scale(
                scale: 0.85,
                child: Switch(
                  value: _showInactive,
                  onChanged: (v) => setState(() => _showInactive = v),
                  activeThumbColor: _kAccent,
                  activeTrackColor: _kAccent.withAlpha(80),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),

          const SizedBox(width: 12),

          // Refresh
          Tooltip(
            message: 'تحديث',
            child: InkWell(
              onTap: () => _provider.loadDrivers(),
              borderRadius: BorderRadius.circular(8),
              child: const Padding(
                padding: EdgeInsets.all(6),
                child: Icon(Icons.refresh, color: _kTextMuted, size: 20),
              ),
            ),
          ),

          const SizedBox(width: 8),

          // Add button
          FilledButton.icon(
            icon: const Icon(Icons.add, size: 16),
            label: const Text('إضافة سواق', style: TextStyle(fontSize: 12)),
            onPressed: _addDriver,
            style: FilledButton.styleFrom(
              backgroundColor: _kAccent,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Table header ──────────────────────────────────────────────────────────

  Widget _buildTableHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      color: _kHeader,
      child: const Row(
        children: [
          SizedBox(
            width: 48,
            child: Text(
              '#',
              style: TextStyle(
                color: _kText,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              'الاسم',
              textAlign: TextAlign.right,
              style: TextStyle(
                color: _kText,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
          ),
          SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: Text(
              'الهاتف',
              textAlign: TextAlign.right,
              style: TextStyle(
                color: _kText,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
          ),
          SizedBox(width: 8),
          SizedBox(
            width: 88,
            child: Text(
              'الحالة',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _kText,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
          ),
          SizedBox(width: 8),
          SizedBox(
            width: 120,
            child: Text(
              'الإجراءات',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _kText,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Table row ─────────────────────────────────────────────────────────────

  Widget _buildTableRow(Driver driver, int index) {
    final rowColor = index.isOdd ? _kRowOdd : _kRowEven;
    return InkWell(
      onTap: () => _showDriverDetails(driver),
      hoverColor: _kAccent.withAlpha(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: rowColor,
          border: const Border(bottom: BorderSide(color: _kBorder, width: 0.5)),
        ),
        child: Row(
          children: [
            // # index
            SizedBox(
              width: 48,
              child: Text(
                '${index + 1}',
                style: const TextStyle(
                  color: _kTextMuted,
                  fontWeight: FontWeight.w500,
                  fontSize: 13,
                ),
              ),
            ),

            // Name
            Expanded(
              flex: 3,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Flexible(
                    child: Text(
                      driver.name,
                      textAlign: TextAlign.right,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _kText,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  CircleAvatar(
                    radius: 14,
                    backgroundColor: _kAccent.withAlpha(50),
                    child: Text(
                      driver.name.isNotEmpty
                          ? driver.name[0].toUpperCase()
                          : '?',
                      style: const TextStyle(
                        color: _kAccent,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(width: 8),

            // Phone
            Expanded(
              flex: 2,
              child: Text(
                driver.phone.isNotEmpty ? driver.phone : '—',
                textAlign: TextAlign.right,
                style: const TextStyle(color: _kTextMuted, fontSize: 13),
              ),
            ),

            const SizedBox(width: 8),

            // Status badge
            SizedBox(
              width: 88,
              child: Center(child: _statusBadge(driver.isActive)),
            ),

            const SizedBox(width: 8),

            // Actions
            SizedBox(
              width: 120,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // Edit
                  _actionBtn(
                    icon: Icons.edit_outlined,
                    color: _kAccent,
                    tooltip: 'تعديل',
                    onTap: () => _editDriver(driver),
                  ),
                  // Toggle active
                  _actionBtn(
                    icon: driver.isActive
                        ? Icons.toggle_on_outlined
                        : Icons.toggle_off_outlined,
                    color: driver.isActive ? Colors.green : Colors.grey,
                    tooltip: driver.isActive ? 'إيقاف' : 'تفعيل',
                    onTap: () => _toggleDriverStatus(driver),
                  ),
                  // Delete
                  _actionBtn(
                    icon: Icons.delete_outline,
                    color: Colors.red[400]!,
                    tooltip: 'حذف',
                    onTap: () => _deleteDriver(driver),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusBadge(bool isActive) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: isActive
            ? Colors.green.withAlpha(30)
            : Colors.grey.withAlpha(30),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isActive
              ? Colors.green.withAlpha(80)
              : Colors.grey.withAlpha(80),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isActive ? Colors.green : Colors.grey,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            isActive ? 'متاح' : 'غير نشط',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: isActive ? Colors.green : Colors.grey,
            ),
          ),
        ],
      ),
    );
  }

  Widget _actionBtn({
    required IconData icon,
    required Color color,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, size: 18, color: color),
        ),
      ),
    );
  }
}

// ── Stat card (used in driver details dialog) ─────────────────────────────

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _StatCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: BoxDecoration(
          color: color.withAlpha(25),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withAlpha(50), width: 0.8),
        ),
        child: Column(
          children: [
            Icon(icon, size: 24, color: color),
            const SizedBox(height: 6),
            Text(
              value,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 15,
                color: color,
              ),
            ),
            Text(
              label,
              style: const TextStyle(fontSize: 11, color: _kTextMuted),
            ),
          ],
        ),
      ),
    );
  }
}

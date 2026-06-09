import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/driver_model.dart';
import 'package:quickserve_shared/providers/drivers_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';

class DriversScreen extends StatefulWidget {
  const DriversScreen({super.key});
  @override
  State<DriversScreen> createState() => _DriversScreenState();
}

class _DriversScreenState extends State<DriversScreen> {
  bool _showInactive = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<DriversProvider>().loadDrivers();
    });
  }

  DriversProvider get _provider => context.read<DriversProvider>();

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
          title: const Text('حذف السواق'),
          content: Text(
            'هل أنت متأكد من حذف "${driver.name}"؟\n'
            'إذا كان لديه توصيلات سيتم تعطيله فقط.',
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('إلغاء')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: FilledButton.styleFrom(backgroundColor: Colors.red),
                child: const Text('حذف')),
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

  Future<Map<String, String>?> _showDriverDialog({Driver? driver}) async {
    final nameController  = TextEditingController(text: driver?.name  ?? '');
    final phoneController = TextEditingController(text: driver?.phone ?? '');
    final formKey = GlobalKey<FormState>();
    return showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(driver != null ? 'تعديل السواق' : 'إضافة سواق'),
          content: Form(
            key: formKey,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(
                controller: nameController,
                decoration: const InputDecoration(labelText: 'الاسم'),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'الاسم مطلوب' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: phoneController,
                decoration: const InputDecoration(labelText: 'رقم الهاتف'),
                keyboardType: TextInputType.phone,
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? 'رقم الهاتف مطلوب'
                    : null,
              ),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('إلغاء')),
            ElevatedButton(
                onPressed: () {
                  if (formKey.currentState!.validate()) {
                    Navigator.pop(ctx, {
                      'name':  nameController.text.trim(),
                      'phone': phoneController.text.trim(),
                    });
                  }
                },
                child: Text(driver != null ? 'حفظ' : 'إضافة')),
          ],
        ),
      ),
    );
  }

  Future<void> _showDriverDetails(Driver driver) async {
    final orders = await OfflineDatabaseService.getDriverOrders(driver.id);

    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              // ── Header ─────────────────────────────────────────
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: const BoxDecoration(
                  color: AppTheme.accentColor,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
                ),
                child: Row(children: [
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                  const Spacer(),
                  Text(driver.name,
                    style: const TextStyle(
                      color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(width: 8),
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: Colors.white.withAlpha(30),
                    child: Text(
                      driver.name.isNotEmpty ? driver.name[0].toUpperCase() : '?',
                      style: const TextStyle(
                          color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                  ),
                ]),
              ),
              // ── Stats cards ────────────────────────────────────
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(children: [
                  _StatCard(
                    label: 'التوصيلات',
                    value: '${driver.totalDeliveries}',
                    icon: Icons.delivery_dining,
                    color: Colors.orange,
                  ),
                  const SizedBox(width: 12),
                  _StatCard(
                    label: 'المحصل',
                    value: '${driver.totalCollected.toStringAsFixed(0)} ج.م',
                    icon: Icons.account_balance_wallet,
                    color: Colors.green,
                  ),
                  const SizedBox(width: 12),
                  _StatCard(
                    label: 'الحالة',
                    value: driver.isActive ? 'نشط' : 'موقف',
                    icon: driver.isActive ? Icons.check_circle : Icons.cancel,
                    color: driver.isActive ? Colors.green : Colors.red,
                  ),
                ]),
              ),
              // ── Info row ───────────────────────────────────────
              if (driver.phone.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(children: [
                    const Icon(Icons.phone, size: 16, color: Colors.grey),
                    const SizedBox(width: 8),
                    Text(driver.phone, style: const TextStyle(fontSize: 14)),
                    const Spacer(),
                    Text('${driver.totalDeliveries} توصيل',
                        style: const TextStyle(color: Colors.grey)),
                  ]),
                ),
              const Divider(),
              // ── Orders header ──────────────────────────────────
              if (orders.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Row(children: [
                    const Text('الطلبات',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    const Spacer(),
                    Text('${orders.length} طلب',
                        style: TextStyle(color: Colors.grey[600], fontSize: 12)),
                  ]),
                ),
              // ── Orders list ────────────────────────────────────
              if (orders.isNotEmpty)
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    itemCount: orders.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final o = orders[i];
                      final orderNum = (o['simple_order_number'] as String?)?.isNotEmpty == true
                          ? o['simple_order_number'] as String
                          : (o['order_number'] as String? ?? '');
                      final customerName = o['customer_name'] as String? ?? '';
                      final total = ((o['total'] as num?) ?? 0).toDouble();
                      final isPaid = (o['is_paid'] as int? ?? 0) == 1;
                      return ListTile(
                        dense: true,
                        title: Text('$orderNum  —  $customerName',
                            textAlign: TextAlign.right,
                            style: const TextStyle(fontSize: 13)),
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
                    child: Text('لا توجد طلبات لهذا السواق',
                        style: TextStyle(color: AppTheme.textSecondary)),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<DriversProvider>();
    final drivers = provider.drivers;
    final isLoading = provider.isLoading;
    final error = provider.error;

    return BranchAwareScaffold(
      bodyBuilder: (_) => _buildContent(drivers, isLoading && drivers.isEmpty, error),
    );
  }

  Widget _buildContent(List<Driver> allDrivers, bool isLoading, String? error) {
    final filteredDrivers = _showInactive
        ? allDrivers
        : allDrivers.where((d) => d.isActive).toList();

    return Column(children: [
      // ── Toolbar ─────────────────────────────────────────────
      Container(
        padding: const EdgeInsets.all(12),
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.black12))),
        child: Row(children: [
          Text(
            'السواقين (${filteredDrivers.length})',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const Spacer(),
          Text('عرض غير النشطين',
              style: TextStyle(fontSize: 12, color: Colors.grey[600])),
          Switch(
            value: _showInactive,
            onChanged: (v) => setState(() => _showInactive = v),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            icon:  const Icon(Icons.add, size: 16),
            label: const Text('إضافة سواق',
                style: TextStyle(fontSize: 12)),
            onPressed: _addDriver,
            style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                    horizontal: 16, vertical: 10)),
          ),
        ]),
      ),

      // ── Body ────────────────────────────────────────────────
      if (isLoading)
        const Expanded(child: Center(child: CircularProgressIndicator()))
      else if (error != null)
        Expanded(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline, size: 48, color: Colors.red[300]),
                const SizedBox(height: 12),
                Text(error, textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.red[700], fontSize: 14)),
                const SizedBox(height: 16),
                FilledButton.icon(
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('إعادة المحاولة'),
                  onPressed: () => _provider.loadDrivers(),
                ),
              ],
            ),
          ),
        )
      else if (filteredDrivers.isEmpty)
        const Expanded(
          child: Center(
            child: Text('لا يوجد سواقين',
                style: TextStyle(color: AppTheme.textSecondary)),
          ),
        )
      else
        Expanded(
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _buildHeader(),
              ...filteredDrivers.map((d) => _buildRow(d)),
              ]),
            )),
      ],
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: Colors.grey.withAlpha(20)),
      child: const Row(children: [
        SizedBox(width: 60,
            child: Text('#', style: TextStyle(fontWeight: FontWeight.bold))),
        Expanded(
            child: Text('الاسم',
                style: TextStyle(fontWeight: FontWeight.bold))),
        Expanded(
            child: Text('الهاتف',
                style: TextStyle(fontWeight: FontWeight.bold))),
        SizedBox(width: 80,
            child: Text('التوصيلات',
                style: TextStyle(fontWeight: FontWeight.bold),
                textAlign: TextAlign.center)),
        SizedBox(width: 100,
            child: Text('المحصل',
                style: TextStyle(fontWeight: FontWeight.bold),
                textAlign: TextAlign.center)),
        SizedBox(width: 80,
            child: Text('الحالة',
                style: TextStyle(fontWeight: FontWeight.bold),
                textAlign: TextAlign.center)),
        SizedBox(width: 120,
            child: Text('الإجراءات',
                style: TextStyle(fontWeight: FontWeight.bold),
                textAlign: TextAlign.center)),
      ]),
    );
  }

  Widget _buildRow(Driver driver) {
    final drivers = context.read<DriversProvider>().drivers;
    final index = drivers.indexOf(driver);
    return InkWell(
      onTap: () => _showDriverDetails(driver),
      child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: Colors.grey.withAlpha(25)))),
      child: Row(children: [
        SizedBox(width: 60,
            child: Text('${index + 1}',
                style: const TextStyle(fontWeight: FontWeight.w500))),
        Expanded(
            child: Text(driver.name,
                style: const TextStyle(fontSize: 13))),
        Expanded(
            child: Text(driver.phone,
                style: const TextStyle(fontSize: 13))),
        SizedBox(width: 80,
            child: Text('${driver.totalDeliveries}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13))),
        SizedBox(width: 100,
            child: Text('${driver.totalCollected.toStringAsFixed(0)} ج.م',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 13, fontWeight: FontWeight.bold))),
        SizedBox(width: 80,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                    color: driver.isActive
                        ? Colors.green.withAlpha(26)
                        : Colors.red.withAlpha(26),
                    borderRadius: BorderRadius.circular(10)),
                child: Text(
                  driver.isActive ? 'نشط' : 'موقف',
                  style: TextStyle(
                      fontSize: 11,
                      color: driver.isActive ? Colors.green : Colors.red),
                ),
              ),
            )),
        SizedBox(width: 120,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  icon: Icon(Icons.edit,
                      size: 16,
                      color: driver.isActive
                          ? AppTheme.accentColor
                          : Colors.grey),
                    onPressed: driver.isActive
                      ? () => _editDriver(driver)
                      : null,
                  tooltip: 'تعديل',
                ),
                IconButton(
                  icon: Icon(
                    driver.isActive
                        ? Icons.toggle_on
                        : Icons.toggle_off_outlined,
                    size: 18,
                    color: driver.isActive ? Colors.green : Colors.red,
                  ),
                  onPressed: () => _toggleDriverStatus(driver),
                  tooltip: driver.isActive ? 'إيقاف' : 'تفعيل',
                ),
                IconButton(
                  icon: const Icon(Icons.delete,
                      size: 16, color: AppTheme.errorColor),
                  onPressed: () => _deleteDriver(driver),
                  tooltip: 'حذف',
                ),
              ],
            )),
      ]),
    ),
    );
  }
}

// ── Stat card used in the driver details dialog ─────────────────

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
          color: color.withAlpha(20),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(children: [
          Icon(icon, size: 24, color: color),
          const SizedBox(height: 6),
          Text(value,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 16,
                color: color,
              )),
          Text(label,
              style: TextStyle(fontSize: 11, color: Colors.grey[600])),
        ]),
      ),
    );
  }
}

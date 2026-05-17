import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/driver_model.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';

class DriversScreen extends StatefulWidget {
  const DriversScreen({super.key});
  @override
  State<DriversScreen> createState() => _DriversScreenState();
}

class _DriversScreenState extends State<DriversScreen> {
  List<Driver> _drivers = [];
  bool _isLoading = true;
  bool _showInactive = false;
  BranchProvider? _branchProvider;
  String? _lastBranchId;

  @override
  void initState() {
    super.initState();
    _loadDrivers();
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
    if (mounted) _loadDrivers();
  }

  @override
  void dispose() {
    _branchProvider?.removeListener(_onBranchChanged);
    super.dispose();
  }

  Future<void> _loadDrivers() async {
    final branchId = context.read<BranchProvider>().currentBranchId;
    if (branchId == null) return;
    setState(() => _isLoading = true);
    try {
      final api = context.read<RestaurantApiService>();
      final drivers = await api.getBranchDrivers(branchId);
      if (mounted)
        setState(() {
          _drivers = drivers;
          _isLoading = false;
        });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _addDriver(String branchId) async {
    final result = await _showDriverDialog();
    if (result == null) return;
    try {
      final api = context.read<RestaurantApiService>();
      await api.createBranchDriver(branchId, result['name']!, result['phone']!);
      _loadDrivers();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('✅ تم إضافة السواق'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _editDriver(Driver driver, String branchId) async {
    final result = await _showDriverDialog(driver: driver);
    if (result == null) return;
    try {
      final api = context.read<RestaurantApiService>();
      await api.updateBranchDriver(
        branchId, driver.id,
        name: result['name'],
        phone: result['phone'],
      );
      _loadDrivers();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('✅ تم تحديث بيانات السواق'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _toggleDriverStatus(Driver driver) async {
    final branchId = context.read<BranchProvider>().currentBranchId ?? '';
    try {
      final api = context.read<RestaurantApiService>();
      await api.updateBranchDriver(branchId, driver.id, isActive: !driver.isActive);
      _loadDrivers();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
        );
      }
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
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              child: const Text('حذف'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    final branchId = context.read<BranchProvider>().currentBranchId ?? '';
    try {
      final api = context.read<RestaurantApiService>();
      final result = await api.deleteBranchDriver(branchId, driver.id);
      _loadDrivers();
      if (mounted) {
        final isSoft = result['softDelete'] == true;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isSoft ? 'تم تعطيل السواق (لديه توصيلات)' : 'تم حذف السواق'),
            backgroundColor: isSoft ? Colors.orange : Colors.green,
            action: isSoft
                ? SnackBarAction(
                    label: 'تراجع',
                    textColor: Colors.white,
                    onPressed: () => _reactivateDriver(driver, branchId),
                  )
                : null,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _reactivateDriver(Driver driver, String branchId) async {
    try {
      final api = context.read<RestaurantApiService>();
      await api.reactivateBranchDriver(branchId, driver.id);
      _loadDrivers();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم إعادة تفعيل السواق'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('فشل الإعادة: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<Map<String, String>?> _showDriverDialog({Driver? driver}) async {
    final nameController = TextEditingController(text: driver?.name ?? '');
    final phoneController = TextEditingController(text: driver?.phone ?? '');
    final formKey = GlobalKey<FormState>();

    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(driver != null ? 'تعديل السواق' : 'إضافة سواق'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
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
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.pop(ctx, {
                    'name': nameController.text.trim(),
                    'phone': phoneController.text.trim(),
                  });
                }
              },
              child: Text(driver != null ? 'حفظ' : 'إضافة'),
            ),
          ],
        ),
      ),
    );
    return result;
  }

  @override
  Widget build(BuildContext context) {
    return BranchAwareScaffold(bodyBuilder: (branchId) => _buildContent(branchId));
  }

  Widget _buildContent(String branchId) {
    final filteredDrivers = _showInactive
        ? _drivers
        : _drivers.where((d) => d.isActive).toList();

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.black12)),
          ),
          child: Row(
            children: [
              Text(
                'السواقين (${filteredDrivers.length})',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              Row(
                children: [
                  Text(
                    'عرض غير النشطين',
                    style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                  ),
                  Switch(
                    value: _showInactive,
                    onChanged: (v) => setState(() => _showInactive = v),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text(
                      'إضافة سواق',
                      style: TextStyle(fontSize: 12),
                    ),
                    onPressed: () => _addDriver(branchId),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_isLoading)
          const Expanded(child: Center(child: CircularProgressIndicator()))
        else if (filteredDrivers.isEmpty)
          const Expanded(
            child: Center(
              child: Text(
                'لا يوجد سواقين',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildHeader(),
                  ...filteredDrivers.map((d) => _buildRow(d, branchId)),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: Colors.grey.withAlpha(20)),
      child: Row(
        children: [
          const SizedBox(
            width: 60,
            child: Text('#', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          const Expanded(
            child: Text('الاسم', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          const Expanded(
            child: Text(
              'الهاتف',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(
            width: 80,
            child: Text(
              'التوصيلات',
              style: TextStyle(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(
            width: 100,
            child: Text(
              'المحصل',
              style: TextStyle(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(
            width: 80,
            child: Text(
              'الحالة',
              style: TextStyle(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(
            width: 120,
            child: Text(
              'الإجراءات',
              style: TextStyle(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(Driver driver, String branchId) {
    final index = _drivers.indexOf(driver);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.grey.withAlpha(25))),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 60,
            child: Text(
              '${index + 1}',
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
          Expanded(
            child: Text(driver.name, style: const TextStyle(fontSize: 13)),
          ),
          Expanded(
            child: Text(driver.phone, style: const TextStyle(fontSize: 13)),
          ),
          SizedBox(
            width: 80,
            child: Text(
              '${driver.totalDeliveries}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13),
            ),
          ),
          SizedBox(
            width: 100,
            child: Text(
              '${driver.totalCollected.toStringAsFixed(0)} ج.م',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
            ),
          ),
          SizedBox(
            width: 80,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: driver.isActive
                      ? Colors.green.withAlpha(26)
                      : Colors.red.withAlpha(26),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  driver.isActive ? 'نشط' : 'موقف',
                  style: TextStyle(
                    fontSize: 11,
                    color: driver.isActive ? Colors.green : Colors.red,
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 120,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  icon: Icon(
                    Icons.edit,
                    size: 16,
                    color: driver.isActive ? AppTheme.accentColor : Colors.grey,
                  ),
                  onPressed: driver.isActive ? () => _editDriver(driver, branchId) : null,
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
                  icon: const Icon(
                    Icons.delete,
                    size: 16,
                    color: AppTheme.errorColor,
                  ),
                  onPressed: () => _deleteDriver(driver),
                  tooltip: 'حذف',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

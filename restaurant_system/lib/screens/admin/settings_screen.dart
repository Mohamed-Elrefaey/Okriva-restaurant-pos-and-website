import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/settings_provider.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';
import '../../services/restaurant_api_service.dart';
import '../../services/socket_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _nameController = TextEditingController();
  final _taxController = TextEditingController();
  final _currencyController = TextEditingController();
  bool _isLoadingSettings = true;
  bool _isLoadingBranches = true;
  String _restaurantName = '';
  List<Map<String, dynamic>> _branches = [];
  Map<String, bool> _togglingStatus = {};

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _loadBranches();
    SocketService.on('branch_updated', _handleBranchUpdated);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _taxController.dispose();
    _currencyController.dispose();
    SocketService.off('branch_updated');
    super.dispose();
  }

  void _handleBranchUpdated(dynamic data) {
    if (data is! Map) return;
    final map = Map<String, dynamic>.from(data);
    final branchId = map['branchId'] as String?;
    final acceptingWebOrders = map['acceptingWebOrders'] as bool?;
    if (branchId != null && acceptingWebOrders != null) {
      setState(() {
        final index = _branches.indexWhere((b) => b['id'] == branchId);
        if (index != -1) {
          _branches[index]['acceptingWebOrders'] = acceptingWebOrders;
        }
      });
      context.read<BranchProvider>().updateBranchWebOrders(branchId, acceptingWebOrders);
    }
  }

  Future<void> _loadSettings() async {
    setState(() => _isLoadingSettings = true);
    try {
      final api = context.read<RestaurantApiService>();
      final settings = await api.getRestaurantSettings();
      setState(() {
        _restaurantName = settings.name;
        _isLoadingSettings = false;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('فشل تحميل الإعدادات'), backgroundColor: Colors.red),
        );
        setState(() => _isLoadingSettings = false);
      }
    }
  }

  Future<void> _loadBranches() async {
    setState(() => _isLoadingBranches = true);
    try {
      final api = context.read<RestaurantApiService>();
      final branches = await api.getBranches();
      if (mounted) {
        setState(() {
          _branches = branches;
          _isLoadingBranches = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingBranches = false);
      }
    }
  }

  Future<void> _saveSettings() async {
    final provider = context.read<SettingsProvider>();
    await provider.updateSettings(
      restaurantName: _nameController.text.trim(),
      taxPercentage: double.tryParse(_taxController.text.trim()) ?? 0,
      currencySymbol: _currencyController.text.trim(),
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('تم حفظ الإعدادات'),
          backgroundColor: AppTheme.successColor));
    }
  }

  Future<void> _toggleWebOrders(String branchId, bool newValue) async {
    setState(() => _togglingStatus[branchId] = true);
    try {
      final api = context.read<RestaurantApiService>();
      final result = await api.toggleBranchWebOrders(branchId, newValue);

      if (result.success && mounted) {
        setState(() {
          final index = _branches.indexWhere((b) => b['id'] == branchId);
          if (index != -1) {
            _branches[index]['acceptingWebOrders'] = result.acceptingWebOrders;
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(result.message ?? (newValue ? 'تم التفعيل' : 'تم الإيقاف')),
          backgroundColor: newValue ? Colors.green : Colors.orange,
        ));
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('فشل تحديث الحالة'), backgroundColor: Colors.red),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _togglingStatus[branchId] = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('الإعدادات',
            style: Theme.of(context)
                .textTheme
                .headlineSmall
                ?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 24),

        // Restaurant Settings Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('إعدادات المطعم',
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                if (_isLoadingSettings)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else ...[
                  Text('اسم المطعم: $_restaurantName',
                      style: const TextStyle(fontSize: 16)),
                ],
                const SizedBox(height: 16),
                TextFormField(
                    controller: _nameController,
                    decoration: const InputDecoration(
                        labelText: 'اسم المطعم',
                        prefixIcon: Icon(Icons.restaurant))),
                const SizedBox(height: 16),
                TextFormField(
                    controller: _taxController,
                    decoration: const InputDecoration(
                        labelText: 'نسبة الضريبة (%)',
                        prefixIcon: Icon(Icons.percent)),
                    keyboardType: TextInputType.number),
                const SizedBox(height: 16),
                TextFormField(
                    controller: _currencyController,
                    decoration: const InputDecoration(
                        labelText: 'رمز العملة',
                        prefixIcon: Icon(Icons.monetization_on))),
                const SizedBox(height: 24),
                SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                        icon: const Icon(Icons.save),
                        label: const Text('حفظ الإعدادات'),
                        onPressed: _saveSettings)),
              ],
            ),
          ),
        ),

        const SizedBox(height: 24),

        // Per-Branch Web Orders Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('الطلبات الإلكترونية',
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                const Text(
                  'التحكم في استقبال الطلبات من الموقع الإلكتروني لكل فرع',
                  style: TextStyle(color: Colors.grey, fontSize: 12),
                ),
                const Divider(),
                if (_isLoadingBranches)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_branches.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(child: Text('لا توجد فروع متاحة')),
                  )
                else
                  ..._branches.map((branch) => _buildBranchTile(branch)),
              ],
            ),
          ),
        ),

        const SizedBox(height: 24),

        // System Info Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('معلومات النظام',
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.bold)),
                const SizedBox(height: 16),
                _buildInfoTile(context, 'الإصدار', '1.0.0'),
                const Divider(),
                _buildInfoTile(context, 'نوع التطبيق', 'نظام المطاعم المتكامل'),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBranchTile(Map<String, dynamic> branch) {
    final branchId = branch['id'] as String;
    final nameAr = branch['nameAr'] as String? ?? branch['name'] as String;
    final address = branch['address'] as String?;
    final phone = branch['phone'] as String?;
    final isEnabled = branch['acceptingWebOrders'] as bool? ?? true;
    final isToggling = _togglingStatus[branchId] == true;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      nameAr,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    if (address != null && address.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(address,
                            style: const TextStyle(color: Colors.grey, fontSize: 12)),
                      ),
                    if (phone != null && phone.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(phone,
                            style: const TextStyle(color: Colors.grey, fontSize: 12)),
                      ),
                  ],
                ),
              ),
              if (isToggling)
                const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Switch(
                  value: isEnabled,
                  onChanged: (value) => _toggleWebOrders(branchId, value),
                  activeColor: Colors.green,
                ),
            ],
          ),
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: isEnabled ? Colors.green.shade50 : Colors.red.shade50,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(
                  isEnabled ? Icons.language : Icons.block,
                  color: isEnabled ? Colors.green : Colors.red,
                  size: 16,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isEnabled
                        ? '🟢 الطلبات مفعلة - يمكن للعملاء تقديم طلبات لهذا الفرع'
                        : '🔴 الطلبات متوقفة - العملاء لن يتمكنوا من الطلب من هذا الفرع',
                    style: TextStyle(
                      color: isEnabled ? Colors.green.shade800 : Colors.red.shade800,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(),
        ],
      ),
    );
  }

  Widget _buildInfoTile(BuildContext context, String label, String value) {
    return ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label,
            style: const TextStyle(color: AppTheme.textSecondary)),
        trailing: Text(value,
            style: const TextStyle(fontWeight: FontWeight.w500)));
  }
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../services/restaurant_api_service.dart';
import '../../services/user_service.dart';

class DeveloperUsersScreen extends StatefulWidget {
  const DeveloperUsersScreen({super.key});

  @override
  State<DeveloperUsersScreen> createState() => _DeveloperUsersScreenState();
}

class _DeveloperUsersScreenState extends State<DeveloperUsersScreen> {
  List<Map<String, dynamic>> _users = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  Future<void> _loadUsers() async {
    setState(() => _isLoading = true);
    try {
      final api = context.read<RestaurantApiService>();
      _users = await api.getDeveloperUsers();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
        );
      }
    }
    if (mounted) setState(() => _isLoading = false);
  }

  String _roleLabel(String role) {
    switch (role) {
      case 'DEVELOPER':
        return 'مطور';
      case 'ADMIN':
        return 'أدمن';
      case 'CASHIER':
        return 'كاشير';
      default:
        return role;
    }
  }

  Color _roleColor(String role) {
    switch (role) {
      case 'DEVELOPER':
        return Colors.purple;
      case 'ADMIN':
        return Colors.orange;
      case 'CASHIER':
        return Colors.blue;
      default:
        return Colors.grey;
    }
  }

  IconData _roleIcon(String role) {
    switch (role) {
      case 'DEVELOPER':
        return Icons.build;
      case 'ADMIN':
        return Icons.admin_panel_settings;
      case 'CASHIER':
        return Icons.person;
      default:
        return Icons.person;
    }
  }

  Future<void> _toggleActive(String id, String name, bool current) async {
    final newStatus = !current;
    final action = newStatus ? 'تفعيل' : 'تعطيل';

    final api = context.read<RestaurantApiService>();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$action المستخدم'),
        content: Text('هل أنت متأكد من $action المستخدم "$name"؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: newStatus ? Colors.green : Colors.orange,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      final result = await api.updateDeveloperUser(id, {'isActive': newStatus});
      if (result != null && result.containsKey('user')) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('✅ تم $action المستخدم بنجاح'),
              backgroundColor: Colors.green,
            ),
          );
        }
        _loadUsers();
      } else {
        final error = result?['error'] as String? ?? 'فشل $action المستخدم';
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(error), backgroundColor: Colors.red),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _deleteUser(Map<String, dynamic> user) async {
    final id = user['id'] as String;
    final name = user['name'] as String? ?? '';
    final role = user['role'] as String? ?? '';
    final phone = user['phone'] as String?;
    final isActive = user['isActive'] as bool? ?? true;

    final api = context.read<RestaurantApiService>();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.red, size: 24),
            SizedBox(width: 8),
            Text('تأكيد الحذف'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('هل أنت متأكد من حذف هذا المستخدم؟'),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.grey.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.grey.shade200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('الاسم: $name', style: const TextStyle(fontSize: 13)),
                  const SizedBox(height: 6),
                  Text(
                    'الدور: ${_roleLabel(role)}',
                    style: const TextStyle(fontSize: 13),
                  ),
                  if (phone != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      'الهاتف: $phone',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(
                    'الحالة: ${isActive ? 'نشط' : 'معطل'}',
                    style: TextStyle(
                      fontSize: 13,
                      color: isActive ? Colors.green : Colors.red,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.red.shade200),
              ),
              child: const Row(
                children: [
                  Icon(Icons.error_outline, color: Colors.red, size: 18),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'تحذير: هذا الإجراء لا يمكن التراجع عنه!',
                      style: TextStyle(color: Colors.red, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      final result = await api.deleteDeveloperUser(id);
      if (result['success'] == true) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('✅ تم حذف "$name" بنجاح'),
              backgroundColor: Colors.green,
            ),
          );
        }
        _loadUsers();
      } else {
        final error = result['error'] as String? ?? 'فشل الحذف';
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(error), backgroundColor: Colors.red),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _addUserDialog() async {
    final nameCtrl = TextEditingController();
    final pinCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    String role = 'ADMIN';
    bool isActive = true;
    final formKey = GlobalKey<FormState>();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('إضافة مستخدم'),
          content: Form(
            key: formKey,
            child: SizedBox(
              width: 350,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'الاسم *',
                        border: OutlineInputBorder(),
                      ),
                      validator: (v) =>
                          v == null || v.trim().isEmpty ? 'مطلوب' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: pinCtrl,
                      decoration: const InputDecoration(
                        labelText: 'PIN *',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: TextInputType.number,
                      obscureText: true,
                      maxLength: 6,
                      validator: (v) =>
                          v == null || v.trim().isEmpty ? 'مطلوب' : null,
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: role,
                      decoration: const InputDecoration(
                        labelText: 'الدور',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'DEVELOPER',
                          child: Text('مطور'),
                        ),
                        DropdownMenuItem(value: 'ADMIN', child: Text('أدمن')),
                        DropdownMenuItem(
                          value: 'CASHIER',
                          child: Text('كاشير'),
                        ),
                      ],
                      onChanged: (v) => setDialogState(() => role = v!),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: phoneCtrl,
                      decoration: const InputDecoration(
                        labelText: 'الهاتف (اختياري)',
                        border: OutlineInputBorder(),
                      ),
                      keyboardType: TextInputType.phone,
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      title: const Text('نشط'),
                      value: isActive,
                      onChanged: (v) => setDialogState(() => isActive = v),
                      contentPadding: EdgeInsets.zero,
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
                try {
                  final api = context.read<RestaurantApiService>();
                  await api.createDeveloperUser({
                    'name': nameCtrl.text.trim(),
                    'pin': pinCtrl.text.trim(),
                    'role': role,
                    'phone': phoneCtrl.text.trim().isEmpty
                        ? null
                        : phoneCtrl.text.trim(),
                    'isActive': isActive,
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  _loadUsers();
                } catch (e) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(
                        content: Text('خطأ: $e'),
                        backgroundColor: Colors.red,
                      ),
                    );
                  }
                }
              },
              child: const Text('إضافة'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _forceSync() async {
    setState(() => _isLoading = true);
    try {
      final api = context.read<RestaurantApiService>();
      await UserService.forceSyncFromServer(api);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('✅ تمت المزامنة — استبدال جميع المستخدمين من السيرفر'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('❌ فشلت المزامنة: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
    _loadUsers();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('المستخدمين (${_users.length})'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _loadUsers),
          IconButton(
            icon: const Icon(Icons.person_add),
            onPressed: _addUserDialog,
          ),
          IconButton(
            icon: const Icon(Icons.sync),
            tooltip: 'مزامنة قسرية من السيرفر',
            onPressed: _forceSync,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _users.isEmpty
          ? const Center(child: Text('لا يوجد مستخدمين'))
          : RefreshIndicator(
              onRefresh: _loadUsers,
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: _users.length,
                itemBuilder: (_, i) {
                  final u = _users[i];
                  final role = u['role'] as String? ?? '';
                  final isActive = u['isActive'] as bool? ?? true;
                  final isSystem = u['isSystem'] as bool? ?? false;
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: _roleColor(role).withAlpha(30),
                        child: Icon(
                          _roleIcon(role),
                          color: _roleColor(role),
                          size: 20,
                        ),
                      ),
                      title: Text(u['name'] as String? ?? ''),
                      subtitle: Text(
                        '${_roleLabel(role)}${isSystem ? ' (النظام)' : ''}',
                        style: TextStyle(color: _roleColor(role), fontSize: 12),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!isActive)
                            const Icon(
                              Icons.block,
                              color: Colors.red,
                              size: 18,
                            ),
                          IconButton(
                            icon: Icon(
                              isActive
                                  ? Icons.toggle_on
                                  : Icons.toggle_off_outlined,
                              color: isActive ? Colors.green : Colors.grey,
                            ),
                            onPressed: () => _toggleActive(
                              u['id'] as String,
                              u['name'] as String? ?? '',
                              isActive,
                            ),
                            tooltip: isActive ? 'تعطيل' : 'تفعيل',
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.delete_outline,
                              color: Colors.red,
                            ),
                            onPressed: () => _deleteUser(u),
                            tooltip: 'حذف',
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}

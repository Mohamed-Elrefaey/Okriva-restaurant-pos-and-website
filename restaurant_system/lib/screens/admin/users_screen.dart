import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/user_model.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';
import 'package:quickserve_shared/utils/app_theme.dart';
import '../../services/local_database.dart';
import '../../services/restaurant_api_service.dart';
import '../../providers/users_provider.dart';
import 'package:quickserve_shared/utils/log.dart';

class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});
  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  List<BranchInfo> _branches = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadData();
    });
  }

  Future<void> _loadData() async {
    final usersProvider = context.read<UsersProvider>();
    final api = context.read<RestaurantApiService>();
    await usersProvider.loadUsers();
    try {
      // Fetch branches from server API first, then fall back to local DB
      List<Map<String, dynamic>> branchData;
      try {
        branchData = await api.getAdminBranches();
        // Cache branches locally for offline use
        for (final b in branchData) {
          await LocalDatabase.saveBranchLocal(b);
        }
      } catch (_) {
        branchData = [];
      }
      if (branchData.isEmpty) {
        branchData = await LocalDatabase.getLocalBranches();
      }
      if (mounted) {
        setState(() {
          _branches = branchData.map((e) => BranchInfo.fromJson(e)).toList();
        });
      }
    } catch (e) {
      Log.w('Users', '_loadData failed', e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<UsersProvider>(
      builder: (context, provider, _) {
        if (provider.isLoading) {
          return const Center(child: CircularProgressIndicator());
        }
        final error = provider.error;
        if (error != null) {
          return Center(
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
                  onPressed: () => provider.loadUsers(),
                ),
              ],
            ),
          );
        }
        final users = provider.users.where((u) => u.role != 'DEVELOPER').toList();
        final branches = _branches;
        return Column(children: [
          Padding(
              padding: const EdgeInsets.all(16),
              child: Row(children: [
                Expanded(
                    child: Text('المستخدمين (${users.length})',
                        style: Theme.of(context)
                            .textTheme
                            .titleLarge
                            ?.copyWith(fontWeight: FontWeight.bold))),
                FloatingActionButton.small(
                    heroTag: 'add_user',
                    onPressed: () => _showUserDialog(context, branches: branches),
                    child: const Icon(Icons.person_add)),
              ])),
          if (users.isEmpty)
            const Expanded(
                child: Center(
                    child: Text('لا توجد مستخدمين',
                        style: TextStyle(color: AppTheme.textSecondary))))
          else
            Expanded(
                child: RefreshIndicator(
                    onRefresh: () => _loadData(),
                    child: ListView.builder(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: users.length,
                        itemBuilder: (context, index) {
                          final user = users[index];
                          final branchName = user.role == 'CASHIER'
                              ? branches
                                  .where((b) => b.id == user.branchId)
                                  .map((b) => b.displayName)
                                  .firstOrNull
                              : null;
                          return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                  leading: CircleAvatar(
                                      backgroundColor: AppTheme.primaryColor,
                                      child: Text(
                                          user.name.substring(0, 1).toUpperCase(),
                                          style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.bold))),
                                  title: Text(user.name),
                                  subtitle: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('@${user.username}'),
                                        if (branchName != null)
                                          Text('الفرع: $branchName',
                                              style: const TextStyle(
                                                  fontSize: 12,
                                                  color: AppTheme.textSecondary)),
                                      ]),
                                  trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 2),
                                            decoration: BoxDecoration(
                                                color: _getRoleColor(user.role)
                                                    .withAlpha(26),
                                                borderRadius:
                                                    BorderRadius.circular(12)),
                                            child: Text(
                                                _getRoleLabel(user.role),
                                                style: TextStyle(
                                                    fontSize: 12,
                                                    color: _getRoleColor(
                                                        user.role)))),
                                        if (!user.isActive)
                                          const Padding(
                                              padding:
                                                  EdgeInsets.only(left: 4),
                                              child: Icon(Icons.block,
                                                  color: AppTheme.errorColor,
                                                  size: 18)),
                                        PopupMenuButton<String>(
                                            onSelected: (value) {
                                              switch (value) {
                                                case 'edit':
                                                  _showUserDialog(context,
                                                      user: user,
                                                      branches: branches);
                                                case 'reset-pin':
                                                  _showResetPinDialog(
                                                      context, user);
                                                case 'toggle-active':
                                                  context
                                                      .read<UsersProvider>()
                                                      .updateUser(user.id, {
                                                    'isActive': !user.isActive,
                                                  });
                                                case 'delete':
                                                  _confirmDelete(
                                                      context, user);
                                              }
                                            },
                                            itemBuilder: (_) => [
                                                  const PopupMenuItem(
                                                      value: 'edit',
                                                      child: Text('تعديل')),
                                                  const PopupMenuItem(
                                                      value: 'reset-pin',
                                                      child: Text('إعادة PIN')),
                                                  PopupMenuItem(
                                                      value: 'toggle-active',
                                                      child: Text(user.isActive
                                                          ? 'تعطيل'
                                                          : 'تفعيل')),
                                                  const PopupMenuItem(
                                                      value: 'delete',
                                                      child: Text('حذف')),
                                                ]),
                                      ])));
                        }))),
        ]);
      },
    );
  }

  void _showUserDialog(BuildContext context, {User? user, required List<BranchInfo> branches}) {
    final usernameController =
        TextEditingController(text: user?.username ?? '');
    final pinController = TextEditingController(text: user?.pin ?? '');
    String selectedRole = user?.role ?? 'CASHIER';
    String? selectedBranchId = user?.branchId;
    bool isActive = user?.isActive ?? true;
    final formKey = GlobalKey<FormState>();
    final isEditing = user != null;
    showDialog(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, setDialogState) => AlertDialog(
                title: Text(
                    isEditing ? 'تعديل المستخدم' : 'إضافة مستخدم'),
                content: Form(
                    key: formKey,
                    child: SizedBox(
                        width: 400,
                        child: SingleChildScrollView(
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                              TextFormField(
                                  controller: usernameController,
                                  decoration: const InputDecoration(
                                      labelText: 'اسم المستخدم'),
                                  validator: (v) => v == null ||
                                          v.trim().isEmpty
                                      ? 'مطلوب'
                                      : null),
                              const SizedBox(height: 16),
                              TextFormField(
                                  controller: pinController,
                                  decoration: const InputDecoration(
                                      labelText: 'الرقم السري'),
                                  keyboardType: TextInputType.number,
                                  obscureText: true,
                                  maxLength: 6,
                                  validator: (v) => v == null ||
                                          v.trim().isEmpty
                                      ? 'مطلوب'
                                      : null),
                              const SizedBox(height: 16),
                              DropdownButtonFormField<String>(
                                  initialValue: selectedRole,
                                  decoration: const InputDecoration(
                                      labelText: 'الدور'),
                                  items: const [
                                    DropdownMenuItem(
                                        value: 'ADMIN',
                                        child: Text('مدير')),
                                    DropdownMenuItem(
                                        value: 'CASHIER',
                                        child: Text('كاشير')),
                                  ],
                                  onChanged: (v) => setDialogState(
                                      () => selectedRole = v!)),
                              if (selectedRole == 'CASHIER') ...[
                                const SizedBox(height: 16),
                                DropdownButtonFormField<String>(
                                    initialValue: selectedBranchId,
                                    decoration: const InputDecoration(
                                        labelText: 'الفرع *'),
                                    hint: const Text('اختر الفرع'),
                                    items: branches.map((b) =>
                                        DropdownMenuItem(
                                            value: b.id,
                                            child: Text(b.displayName)))
                                        .toList(),
                                    onChanged: (v) => setDialogState(
                                        () => selectedBranchId = v)),
                              ],
                              const SizedBox(height: 16),
                              SwitchListTile(
                                  title: const Text('نشط'),
                                  value: isActive,
                                  onChanged: (v) => setDialogState(
                                      () => isActive = v),
                                  contentPadding: EdgeInsets.zero),
                            ])))),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('إلغاء')),
                  ElevatedButton(
                      onPressed: () async {
                        if (!formKey.currentState!.validate()) return;

                        if (selectedRole == 'CASHIER' && selectedBranchId == null) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(
                                  content: Text('الرجاء اختيار الفرع'),
                                  backgroundColor: Colors.red));
                          return;
                        }

                        final provider = context.read<UsersProvider>();
                        final data = {
                          'name': usernameController.text.trim(),
                          'username': usernameController.text.trim(),
                          'pin': pinController.text.trim(),
                          'role': selectedRole,
                          'isActive': isActive,
                          if (selectedRole == 'CASHIER')
                            'branchId': selectedBranchId,
                        };
                        if (isEditing) {
                          await provider.updateUser(user.id, data);
                        } else {
                          await provider.createUser(data);
                          // User already saved to local SQLite by UsersProvider.createUser()
                        }
                        if (ctx.mounted) {
                          Navigator.pop(ctx);
                        }
                      },
                      child: const Text('حفظ')),
                ])));
  }

  void _showResetPinDialog(BuildContext context, User user) {
    final newPinController = TextEditingController();
    showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
            title: Text('إعادة تعيين الرقم السري - ${user.name}'),
            content: TextField(
              controller: newPinController,
              decoration: const InputDecoration(
                  labelText: 'الرقم السري الجديد (4-6 أرقام)',
                  border: OutlineInputBorder()),
              keyboardType: TextInputType.number,
              maxLength: 6,
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('إلغاء')),
              ElevatedButton(
                  onPressed: () async {
                    if (newPinController.text.length < 4) {
                      ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(
                              content:
                                  Text('الرقم السري يجب أن يكون 4-6 أرقام'),
                              backgroundColor: Colors.red));
                      return;
                    }
                    Navigator.pop(ctx);
                    final success = await context
                        .read<UsersProvider>()
                        .resetUserPin(user.id, newPinController.text);
                    if (!success && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                              content: Text('حدث خطأ أثناء إعادة التعيين'),
                              backgroundColor: Colors.red));
                    }
                  },
                  child: const Text('حفظ')),
            ]));
  }

  void _confirmDelete(BuildContext context, User user) {
    showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
            title: const Text('تأكيد الحذف'),
            content: Text('هل أنت متأكد من حذف "${user.name}"؟'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('إلغاء')),
              ElevatedButton(
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.errorColor),
                  onPressed: () async {
                    final provider = context.read<UsersProvider>();
                    final messenger = ScaffoldMessenger.of(context);
                    final ok = await provider.deleteUser(user.id);
                    if (ctx.mounted) Navigator.pop(ctx);
                    messenger.showSnackBar(SnackBar(
                      content: Text(ok
                          ? 'تم حذف "${user.name}" نهائيًا'
                          : (provider.error?.replaceFirst('Exception: ', '') ??
                              'تعذّر حذف المستخدم')),
                      backgroundColor:
                          ok ? Colors.green : AppTheme.errorColor,
                    ));
                  },
                  child: const Text('حذف')),
            ]));
  }

  String _getRoleLabel(String role) {
    switch (role) {
      case 'ADMIN':
        return 'مدير';
      case 'MANAGER':
        return 'مشرف';
      case 'CASHIER':
        return 'كاشير';
      default:
        return role;
    }
  }

  Color _getRoleColor(String role) {
    switch (role) {
      case 'ADMIN':
        return AppTheme.errorColor;
      case 'MANAGER':
        return AppTheme.warningColor;
      case 'CASHIER':
        return AppTheme.accentColor;
      default:
        return AppTheme.textSecondary;
    }
  }
}

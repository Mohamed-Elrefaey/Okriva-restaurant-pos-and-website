import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/app_config.dart';
import '../../services/local_database.dart';
import 'pin_login_screen.dart';

// ─── Phase 2: Developer Password Screen ─────────────────────────────────────

class DeveloperPasswordScreen extends StatefulWidget {
  final RestaurantOption restaurant;
  final BranchOption     branch;
  final String           mainBranchId;

  const DeveloperPasswordScreen({
    super.key,
    required this.restaurant,
    required this.branch,
    required this.mainBranchId,
  });

  @override
  State<DeveloperPasswordScreen> createState() =>
      _DeveloperPasswordScreenState();
}

class _DeveloperPasswordScreenState extends State<DeveloperPasswordScreen> {
  static const _indigo = Color(0xFF4F46E5);
  static const _violet = Color(0xFF7C3AED);

  final _ctrl = TextEditingController();
  bool _obscure   = true;
  bool _loading   = false;
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _onConfirm() async {
    if (_ctrl.text != AppConfig.devPassword) {
      setState(() => _error = 'كلمة المرور غير صحيحة.');
      _ctrl.clear();
      return;
    }

    setState(() { _loading = true; _error = null; });

    try {
      final prefs = await SharedPreferences.getInstance();

      await prefs.setString(StorageKeys.restaurantId,   widget.restaurant.id);
      await prefs.setString(StorageKeys.restaurantName, widget.restaurant.name);
      await prefs.setString(StorageKeys.restaurantSlug, widget.restaurant.slug);
      await prefs.setString(StorageKeys.branchId,       widget.branch.id);
      await prefs.setString(StorageKeys.branchName,     widget.branch.name);
      await prefs.setString(StorageKeys.branchSlug,     widget.branch.slug);
      await prefs.setString(StorageKeys.mainBranchId,   widget.mainBranchId);
      await prefs.setBool(StorageKeys.setupComplete,    true);

      // Persist to local DB so offline login can find the restaurant/branch
      await LocalDatabase.upsertRestaurant({
        'id':   widget.branch.id,   // branch acts as the "restaurant" in local DB
        'slug': widget.branch.slug, // effective login slug
        'name': widget.branch.name,
        'nameAr': '',
        'isActive': true,
        'acceptingWebOrders': true,
        'currentSerialNumber': 0,
      });
      await LocalDatabase.upsertBranch({
        'id':            widget.branch.id,
        'restaurant_id': widget.restaurant.id,
        'name':          widget.branch.name,
        'name_ar':       '',
        'slug':          widget.branch.slug,
        'is_main':       widget.branch.isMain ? 1 : 0,
        'is_active':     1,
      });

      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (_) => PinLoginScreen(
            restaurantName: widget.restaurant.name,
            branchName:     widget.branch.name,
          ),
        ),
        (_) => false,
      );
    } catch (e) {
      setState(() {
        _loading = false;
        _error   = 'حدث خطأ أثناء الحفظ: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? [const Color(0xFF1E1B4B), const Color(0xFF312E81)]
                : [_indigo, _violet],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: _buildCard(isDark),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCard(bool isDark) {
    return Container(
      width: 400,
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withOpacity(0.07)
            : Colors.white.withOpacity(0.95),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
            color: Colors.white.withOpacity(isDark ? 0.12 : 0.6)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(isDark ? 0.4 : 0.15),
            blurRadius: 40,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(isDark),
          const SizedBox(height: 24),
          // Context chip
          _buildContextChip(isDark),
          const SizedBox(height: 20),
          if (_error != null) ...[
            _buildError(),
            const SizedBox(height: 14),
          ],
          _buildPasswordField(isDark),
          const SizedBox(height: 24),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _indigo,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: _loading ? null : _onConfirm,
            child: _loading
                ? const SizedBox(
                    width: 20, height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Text('تأكيد', style: TextStyle(fontSize: 16)),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(bool isDark) {
    final textColor = isDark ? Colors.white : const Color(0xFF111827);
    final subColor  = isDark ? Colors.grey[400]! : Colors.grey[600]!;
    return Column(
      children: [
        Container(
          width: 64, height: 64,
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [_indigo, _violet]),
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Icon(Icons.lock_outlined, size: 34, color: Colors.white),
        ),
        const SizedBox(height: 14),
        Text('كلمة مرور المطوّر',
            style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: textColor)),
        const SizedBox(height: 6),
        Text('مطلوبة لتأكيد إعداد الجهاز',
            style: TextStyle(fontSize: 13, color: subColor)),
      ],
    );
  }

  Widget _buildContextChip(bool isDark) {
    final bg    = isDark ? Colors.white.withOpacity(0.08) : _indigo.withOpacity(0.06);
    final color = isDark ? Colors.grey[300]! : _indigo;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(Icons.store_outlined, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${widget.restaurant.name} — ${widget.branch.name}',
              style: TextStyle(fontSize: 13, color: color,
                  fontWeight: FontWeight.w500),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildError() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.red.withOpacity(0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.red.withOpacity(0.2)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: Colors.red, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(_error!,
                style: const TextStyle(color: Colors.red, fontSize: 13)),
          ),
        ],
      ),
    );
  }

  Widget _buildPasswordField(bool isDark) {
    final fill   = isDark ? Colors.grey[800]! : Colors.grey[50]!;
    final border = isDark ? Colors.grey[700]! : Colors.grey[300]!;
    return TextField(
      controller:      _ctrl,
      obscureText:     _obscure,
      textInputAction: TextInputAction.done,
      onSubmitted:     (_) => _onConfirm(),
      enabled:         !_loading,
      style: TextStyle(
          fontSize: 16,
          color: isDark ? Colors.white : const Color(0xFF111827)),
      decoration: InputDecoration(
        filled: true, fillColor: fill,
        hintText: 'كلمة المرور',
        prefixIcon:
            const Icon(Icons.vpn_key_outlined, color: _indigo, size: 20),
        suffixIcon: IconButton(
          icon: Icon(
            _obscure
                ? Icons.visibility_outlined
                : Icons.visibility_off_outlined,
            color: isDark ? Colors.grey[400] : Colors.grey[500],
            size: 20,
          ),
          onPressed: () => setState(() => _obscure = !_obscure),
        ),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(color: border)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(color: border)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: _indigo, width: 2)),
      ),
    );
  }
}

// ─── Developer Password Dialog (used by "تغيير المطعم") ─────────────────────

class DeveloperPasswordDialog extends StatefulWidget {
  final VoidCallback onSuccess;

  const DeveloperPasswordDialog({super.key, required this.onSuccess});

  @override
  State<DeveloperPasswordDialog> createState() =>
      _DeveloperPasswordDialogState();
}

class _DeveloperPasswordDialogState extends State<DeveloperPasswordDialog> {
  static const _indigo = Color(0xFF4F46E5);

  final _ctrl = TextEditingController();
  bool _obscure  = true;
  bool _loading  = false;
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _onConfirm() {
    if (_ctrl.text != AppConfig.devPassword) {
      setState(() => _error = 'كلمة المرور غير صحيحة.');
      _ctrl.clear();
      return;
    }
    Navigator.of(context).pop();
    widget.onSuccess();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Row(
        children: [
          Icon(Icons.lock_outlined, color: _indigo, size: 22),
          SizedBox(width: 8),
          Text('تغيير المطعم', style: TextStyle(fontSize: 18)),
        ],
      ),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'أدخل كلمة مرور المطوّر للمتابعة.',
              style: TextStyle(fontSize: 13, color: Colors.grey),
            ),
            const SizedBox(height: 16),
            if (_error != null) ...[
              Text(_error!,
                  style: const TextStyle(color: Colors.red, fontSize: 13)),
              const SizedBox(height: 10),
            ],
            TextField(
              controller:      _ctrl,
              obscureText:     _obscure,
              textInputAction: TextInputAction.done,
              onSubmitted:     (_) => _onConfirm(),
              decoration: InputDecoration(
                hintText:   'كلمة المرور',
                prefixIcon: const Icon(Icons.vpn_key_outlined,
                    color: _indigo, size: 20),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 20,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide:
                        const BorderSide(color: _indigo, width: 2)),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: _indigo),
          onPressed: _loading ? null : _onConfirm,
          child: _loading
              ? const SizedBox(
                  width: 16, height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : const Text('تأكيد'),
        ),
      ],
    );
  }
}

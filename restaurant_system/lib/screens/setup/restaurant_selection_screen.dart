import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';

import '../../config/app_config.dart';
import 'developer_password_screen.dart';

class RestaurantSelectionScreen extends StatefulWidget {
  /// True when the user is changing the restaurant from inside the PIN screen.
  final bool isChanging;

  const RestaurantSelectionScreen({super.key, this.isChanging = false});

  @override
  State<RestaurantSelectionScreen> createState() =>
      _RestaurantSelectionScreenState();
}

class _RestaurantSelectionScreenState
    extends State<RestaurantSelectionScreen> {
  static const _indigo = Color(0xFF4F46E5);
  static const _violet = Color(0xFF7C3AED);

  List<Map<String, dynamic>> _restaurants = [];
  List<Map<String, dynamic>> _branches    = [];

  RestaurantOption? _selectedRestaurant;
  BranchOption?    _selectedBranch;
  String?          _mainBranchId;

  bool _loadingRestaurants = true;
  bool _loadingBranches    = false;
  bool _proceeding         = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadRestaurants());
  }

  // ─── Data ────────────────────────────────────────────────────────────────

  Future<bool> _isOnline() async {
    final result = await Connectivity().checkConnectivity();
    return result.contains(ConnectivityResult.wifi) ||
        result.contains(ConnectivityResult.mobile) ||
        result.contains(ConnectivityResult.ethernet);
  }

  Future<void> _loadRestaurants() async {
    if (!await _isOnline()) {
      setState(() {
        _loadingRestaurants = false;
        _error = 'يرجى الاتصال بالإنترنت لإعداد التطبيق.';
      });
      return;
    }

    try {
      final api  = context.read<AuthProvider>().apiService;
      final data = await api.getActiveRestaurants();
      if (!mounted) return;
      setState(() {
        _restaurants        = data;
        _loadingRestaurants = false;
        _error              = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingRestaurants = false;
          _error = 'فشل تحميل المطاعم. تحقق من الاتصال.';
        });
      }
    }
  }

  Future<void> _loadBranches(RestaurantOption restaurant) async {
    setState(() {
      _loadingBranches  = true;
      _branches         = [];
      _selectedBranch   = null;
      _mainBranchId     = null;
    });
    try {
      final api  = context.read<AuthProvider>().apiService;
      final data = await api.getBranchesForRestaurant(restaurant.slug);
      if (!mounted) return;

      // Identify main branch from server flag
      final mainRow = data.firstWhere(
        (b) => b['isMain'] == true,
        orElse: () => data.isNotEmpty ? data.first : <String, dynamic>{},
      );
      final mainId = mainRow.isNotEmpty ? mainRow['id'] as String? ?? '' : '';

      setState(() {
        _branches        = data;
        _mainBranchId    = mainId;
        _loadingBranches = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingBranches = false);
    }
  }

  // ─── Navigation ───────────────────────────────────────────────────────────

  void _onNext() {
    if (_selectedRestaurant == null) {
      setState(() => _error = 'يرجى اختيار المطعم.');
      return;
    }
    if (_branches.isNotEmpty && _selectedBranch == null) {
      setState(() => _error = 'يرجى اختيار الفرع.');
      return;
    }

    // When restaurant has no branches, treat the restaurant itself as the branch
    final branch = _selectedBranch ??
        BranchOption(
          id:     _selectedRestaurant!.id,
          name:   _selectedRestaurant!.name,
          slug:   _selectedRestaurant!.slug,
          isMain: true,
        );

    final mainBranchId = _mainBranchId ?? branch.id;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DeveloperPasswordScreen(
          restaurant:  _selectedRestaurant!,
          branch:      branch,
          mainBranchId: mainBranchId,
        ),
      ),
    );
  }

  // ─── Build ────────────────────────────────────────────────────────────────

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
      width: 440,
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withOpacity(0.07)
            : Colors.white.withOpacity(0.95),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: Colors.white.withOpacity(isDark ? 0.12 : 0.6),
        ),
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
          const SizedBox(height: 28),
          if (_error != null) ...[
            _buildErrorBanner(),
            const SizedBox(height: 16),
          ],
          if (_loadingRestaurants)
            const Center(child: CircularProgressIndicator())
          else ...[
            _buildDropdown(
              isDark:    isDark,
              label:     'المطعم',
              icon:      Icons.store_outlined,
              hint:      'اختر المطعم',
              isLoading: false,
              value:     _selectedRestaurant?.slug,
              items:     _restaurants.map((r) {
                final name = _displayName(r);
                return DropdownMenuItem<String>(
                  value: r['slug'] as String? ?? '',
                  child: Text(name, overflow: TextOverflow.ellipsis),
                );
              }).toList(),
              onChanged: _proceeding ? null : (slug) {
                final r = _restaurants.firstWhere((x) => x['slug'] == slug);
                final opt = RestaurantOption(
                  id:   r['id']   as String? ?? '',
                  name: _displayName(r),
                  slug: r['slug'] as String? ?? '',
                );
                setState(() {
                  _selectedRestaurant = opt;
                  _error = null;
                });
                _loadBranches(opt);
              },
            ),
            if (_branches.isNotEmpty || _loadingBranches) ...[
              const SizedBox(height: 16),
              _buildDropdown(
                isDark:    isDark,
                label:     'الفرع',
                icon:      Icons.account_tree_outlined,
                hint:      _loadingBranches ? 'جاري التحميل...' : 'اختر الفرع',
                isLoading: _loadingBranches,
                value:     _selectedBranch?.slug,
                items:     _branches.map((b) {
                  final name = _displayName(b);
                  return DropdownMenuItem<String>(
                    value: b['slug'] as String? ?? '',
                    child: Text(name, overflow: TextOverflow.ellipsis),
                  );
                }).toList(),
                onChanged: (_loadingBranches || _proceeding) ? null : (slug) {
                  final b = _branches.firstWhere((x) => x['slug'] == slug);
                  setState(() {
                    _selectedBranch = BranchOption(
                      id:     b['id']     as String? ?? '',
                      name:   _displayName(b),
                      slug:   b['slug']   as String? ?? '',
                      isMain: b['isMain'] == true,
                    );
                    _error = null;
                  });
                },
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _indigo,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: _proceeding ? null : _onNext,
              child: _proceeding
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('التالي', style: TextStyle(fontSize: 16)),
            ),
          ],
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
          child: const Icon(Icons.store, size: 34, color: Colors.white),
        ),
        const SizedBox(height: 14),
        Text(
          widget.isChanging ? 'تغيير المطعم' : 'إعداد التطبيق',
          style: TextStyle(
              fontSize: 22, fontWeight: FontWeight.bold, color: textColor),
        ),
        const SizedBox(height: 6),
        Text(
          'اختر المطعم والفرع الخاص بهذا الجهاز',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: subColor),
        ),
      ],
    );
  }

  Widget _buildErrorBanner() {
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

  Widget _buildDropdown({
    required bool isDark,
    required String label,
    required IconData icon,
    required String hint,
    required bool isLoading,
    required String? value,
    required List<DropdownMenuItem<String>> items,
    required void Function(String?)? onChanged,
  }) {
    final fill   = isDark ? Colors.grey[800]! : Colors.grey[50]!;
    final border = isDark ? Colors.grey[700]! : Colors.grey[300]!;
    final labelC = isDark ? Colors.grey[300]! : Colors.grey[600]!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(
                fontSize: 13, fontWeight: FontWeight.w600, color: labelC)),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          value: value,
          isExpanded: true,
          decoration: InputDecoration(
            filled: true, fillColor: fill,
            prefixIcon: Icon(icon, color: _indigo, size: 20),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            hintText: hint,
            hintStyle: TextStyle(
                color: isDark ? Colors.grey[500] : Colors.grey[400],
                fontSize: 14),
            suffixIcon: isLoading
                ? Padding(
                    padding: const EdgeInsets.all(14),
                    child: SizedBox(
                      width: 18, height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: _indigo.withOpacity(0.6)),
                    ),
                  )
                : null,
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
          dropdownColor: isDark ? const Color(0xFF2C2C2C) : Colors.white,
          style: TextStyle(
              fontSize: 14,
              color: isDark ? Colors.white : const Color(0xFF111827)),
          items: items,
          onChanged: onChanged,
        ),
      ],
    );
  }

  String _displayName(Map<String, dynamic> item) {
    final ar = item['nameAr'] as String?;
    if (ar != null && ar.isNotEmpty) return ar;
    return item['name'] as String? ?? '';
  }
}

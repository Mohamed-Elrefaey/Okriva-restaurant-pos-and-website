import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../providers/branch_provider.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';

/// Admin-only widget that shows a branch switcher dropdown.
/// When the admin selects a different branch, the BranchProvider updates
/// currentBranchId, and RestaurantApiService will send X-Branch-ID header.
class BranchSelector extends StatefulWidget {
  const BranchSelector({super.key});

  @override
  State<BranchSelector> createState() => _BranchSelectorState();
}

class _BranchSelectorState extends State<BranchSelector> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadBranches());
  }

  Future<void> _loadBranches() async {
    final branchProvider = context.read<BranchProvider>();
    final auth = context.read<AuthProvider>();
    if (branchProvider.branches.isEmpty) {
      // Use the restaurant slug stored in auth (which the login screen saved)
      final api = auth.apiService;
      // If BranchProvider doesn't know the restaurant slug yet, seed from saved prefs
      if (branchProvider.currentBranchSlug == null) {
        final prefs = await SharedPreferences.getInstance();
        final savedSlug = prefs.getString('last_restaurant_slug') ?? '';
        if (savedSlug.isNotEmpty) {
          branchProvider.setFromLogin(
            branchId: auth.currentUser?.restaurantId ?? '',
            branchSlug: savedSlug,
            restaurantId: auth.currentUser?.restaurantId ?? '',
          );
        }
      }
      await branchProvider.loadBranches(api);
    }
  }

  @override
  Widget build(BuildContext context) {
    final branchProvider = context.watch<BranchProvider>();

    if (branchProvider.loading) {
      return const SizedBox(
        width: 24, height: 24,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }

    if (!branchProvider.hasMultipleBranches) return const SizedBox.shrink();

    final current = branchProvider.currentBranch;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceVariant.withOpacity(0.5),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Theme.of(context).colorScheme.outline.withOpacity(0.3)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: branchProvider.currentBranchId,
          isDense: true,
          icon: const Icon(Icons.store_outlined, size: 18),
          hint: const Text('اختر الفرع'),
          style: Theme.of(context).textTheme.bodyMedium,
          onChanged: (branchId) {
            if (branchId == null) return;
            final branch = branchProvider.branches.firstWhere((b) => b.id == branchId);
            branchProvider.selectBranch(branch);
            // Reload data providers for the new branch
            _reloadProviders();
          },
          items: branchProvider.branches.map((b) {
            return DropdownMenuItem<String>(
              value: b.id,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (b.isMain) const Icon(Icons.star_outline, size: 14, color: Colors.amber),
                  const SizedBox(width: 4),
                  Text(b.displayName),
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  void _reloadProviders() {
    // Providers will refetch using the new X-Branch-ID header (set from BranchProvider).
    // Trigger a reload by calling refresh on key providers.
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) return;
    // Individual screens reload on visibility/navigation — no forced reload needed here.
    // A simple approach is to show a snackbar confirming the switch.
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('تم التبديل إلى: ${context.read<BranchProvider>().currentBranch?.displayName ?? ""}'),
        duration: const Duration(seconds: 2),
      ),
    );
  }
}

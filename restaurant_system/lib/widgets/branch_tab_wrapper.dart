import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/branch_provider.dart';
import '../services/restaurant_api_service.dart';

/// Wraps any admin screen with a branch-switching TabBar when the restaurant
/// has more than one branch. With a single branch it's a transparent passthrough.
class BranchTabWrapper extends StatefulWidget {
  final Widget Function(String branchId) builder;

  const BranchTabWrapper({super.key, required this.builder});

  @override
  State<BranchTabWrapper> createState() => _BranchTabWrapperState();
}

class _BranchTabWrapperState extends State<BranchTabWrapper> {
  int _selectedIndex = 0;
  bool _initialSyncDone = false;

  void _onTabSelected(int index, List<BranchInfo> branches) {
    if (_selectedIndex == index) return;
    final branch = branches[index];
    // Set branch synchronously in ApiService so the upcoming rebuild's API
    // calls already carry the correct X-Branch-ID header.
    context.read<RestaurantApiService>().setActiveBranchId(branch.id);
    // Notify BranchProvider — triggers Consumer4 in main.dart and all listeners.
    context.read<BranchProvider>().selectBranch(branch);
    setState(() => _selectedIndex = index);
  }

  /// On first render with multiple branches, sync the API service to whichever
  /// branch is shown at index 0, so ADD operations before any tab switch use
  /// the correct branch.
  void _syncInitialBranch(List<BranchInfo> branches) {
    if (_initialSyncDone || branches.isEmpty) return;
    _initialSyncDone = true;
    final branch = branches[_selectedIndex.clamp(0, branches.length - 1)];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<RestaurantApiService>().setActiveBranchId(branch.id);
      final bp = context.read<BranchProvider>();
      if (bp.currentBranchId != branch.id) bp.selectBranch(branch);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<BranchProvider>(
      builder: (context, branchProvider, _) {
        if (!branchProvider.hasMultipleBranches) {
          return widget.builder(branchProvider.currentBranchId ?? '');
        }

        final branches = branchProvider.branches;
        _syncInitialBranch(branches);
        final idx = _selectedIndex.clamp(0, branches.length - 1);

        return Column(
          children: [
            _BranchTabBar(
              branches: branches,
              selectedIndex: idx,
              onTabSelected: (i) => _onTabSelected(i, branches),
            ),
            Expanded(child: widget.builder(branches[idx].id)),
          ],
        );
      },
    );
  }
}

class _BranchTabBar extends StatelessWidget {
  final List<BranchInfo> branches;
  final int selectedIndex;
  final void Function(int) onTabSelected;

  const _BranchTabBar({
    required this.branches,
    required this.selectedIndex,
    required this.onTabSelected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;
    final bg = isDark ? const Color(0xFF1F2937) : const Color(0xFFF9FAFB);
    final divider = isDark ? const Color(0xFF374151) : const Color(0xFFE5E7EB);
    final inactive = isDark ? const Color(0xFF9CA3AF) : const Color(0xFF6B7280);

    return Container(
      decoration: BoxDecoration(
        color: bg,
        border: Border(bottom: BorderSide(color: divider)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: branches.asMap().entries.map((entry) {
            final i = entry.key;
            final branch = entry.value;
            final isSelected = i == selectedIndex;
            return GestureDetector(
              onTap: () => onTabSelected(i),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: isSelected ? primary : Colors.transparent,
                      width: 2.5,
                    ),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (branch.isMain) ...[
                      Icon(Icons.star_rounded, size: 13,
                          color: isSelected ? primary : inactive),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      branch.displayName,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight:
                            isSelected ? FontWeight.w600 : FontWeight.normal,
                        color: isSelected ? primary : inactive,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/branch_provider.dart';
import '../services/restaurant_api_service.dart';

/// Wraps any admin screen with a branch-switching TabBar when the restaurant
/// has more than one branch. With a single branch it's a transparent passthrough.
///
/// Selection is driven by [BranchProvider] (currentBranchId / isAllSelected),
/// so it stays in sync with other screens. When [showAllTab] is true an
/// aggregate "الكل" tab is prepended; screens read
/// `context.watch<BranchProvider>().isAllSelected` to aggregate.
class BranchTabWrapper extends StatefulWidget {
  final Widget Function(String branchId) builder;
  final bool showAllTab;

  const BranchTabWrapper({
    super.key,
    required this.builder,
    this.showAllTab = false,
  });

  @override
  State<BranchTabWrapper> createState() => _BranchTabWrapperState();
}

class _BranchTabWrapperState extends State<BranchTabWrapper> {
  bool _initialSyncDone = false;

  void _onBranchTap(BranchInfo branch) {
    // Set branch synchronously in ApiService so the upcoming rebuild's API
    // calls already carry the correct X-Branch-ID header.
    context.read<RestaurantApiService>().setActiveBranchId(branch.id);
    context.read<BranchProvider>().selectBranch(branch);
  }

  void _onAllTap() {
    context.read<BranchProvider>().selectAll();
  }

  /// On first render, sync the API service to the current branch so ADD
  /// operations before any tab switch use the correct branch.
  void _syncInitialBranch(BranchProvider bp) {
    if (_initialSyncDone) return;
    _initialSyncDone = true;
    final id = bp.currentBranchId;
    if (id == null || id.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<RestaurantApiService>().setActiveBranchId(id);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<BranchProvider>(
      builder: (context, bp, _) {
        if (!bp.hasMultipleBranches) {
          return widget.builder(bp.currentBranchId ?? '');
        }

        _syncInitialBranch(bp);

        return Column(
          children: [
            _BranchTabBar(
              branches: bp.branches,
              currentBranchId: bp.currentBranchId,
              isAllSelected: bp.isAllSelected,
              showAllTab: widget.showAllTab,
              isOnline: bp.isBranchOnline,
              onBranchTap: _onBranchTap,
              onAllTap: _onAllTap,
            ),
            Expanded(child: widget.builder(bp.currentBranchId ?? '')),
          ],
        );
      },
    );
  }
}

class _BranchTabBar extends StatelessWidget {
  final List<BranchInfo> branches;
  final String? currentBranchId;
  final bool isAllSelected;
  final bool showAllTab;
  final bool Function(String branchId) isOnline;
  final void Function(BranchInfo) onBranchTap;
  final VoidCallback onAllTap;

  const _BranchTabBar({
    required this.branches,
    required this.currentBranchId,
    required this.isAllSelected,
    required this.showAllTab,
    required this.isOnline,
    required this.onBranchTap,
    required this.onAllTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;
    final bg = isDark ? const Color(0xFF1F2937) : const Color(0xFFF9FAFB);
    final divider = isDark ? const Color(0xFF374151) : const Color(0xFFE5E7EB);
    final inactive = isDark ? const Color(0xFF9CA3AF) : const Color(0xFF6B7280);

    Widget tab({
      required bool selected,
      required Widget child,
      required VoidCallback onTap,
    }) {
      return GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? primary : Colors.transparent,
                width: 2.5,
              ),
            ),
          ),
          child: child,
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: bg,
        border: Border(bottom: BorderSide(color: divider)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            if (showAllTab)
              tab(
                selected: isAllSelected,
                onTap: onAllTap,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.apps, size: 14,
                        color: isAllSelected ? primary : inactive),
                    const SizedBox(width: 6),
                    Text(
                      'الكل',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: isAllSelected ? FontWeight.w600 : FontWeight.normal,
                        color: isAllSelected ? primary : inactive,
                      ),
                    ),
                  ],
                ),
              ),
            ...branches.map((branch) {
              final selected = !isAllSelected && branch.id == currentBranchId;
              return tab(
                selected: selected,
                onTap: () => onBranchTap(branch),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      margin: const EdgeInsets.only(right: 6),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isOnline(branch.id)
                            ? const Color(0xFF22C55E)
                            : const Color(0xFFEF4444),
                      ),
                    ),
                    if (branch.isMain) ...[
                      Icon(Icons.star_rounded, size: 13,
                          color: selected ? primary : inactive),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      branch.displayName,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                        color: selected ? primary : inactive,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}

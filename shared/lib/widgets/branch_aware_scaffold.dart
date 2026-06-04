import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';
import 'package:quickserve_shared/utils/app_theme.dart';

/// Wraps screen body with branch tab selection when multiple branches exist.
/// Single-branch: renders [bodyBuilder] directly.
/// Multi-branch: shows a tab row at the top (with online status dots and an
/// optional "الكل" aggregate tab) and calls [bodyBuilder] with the currently
/// selected branchId.
///
/// When the "الكل" tab is active, [bodyBuilder] still receives the current
/// (main) branch id; screens that support aggregation should read
/// `context.watch<BranchProvider>().isAllSelected` to switch behaviour.
class BranchAwareScaffold extends StatelessWidget {
  final Widget Function(String branchId) bodyBuilder;

  /// Whether to show the aggregate "الكل" tab (only relevant for read views
  /// like dashboard/orders/reports). Catalog screens leave this false.
  final bool showAllTab;

  const BranchAwareScaffold({
    super.key,
    required this.bodyBuilder,
    this.showAllTab = false,
  });

  @override
  Widget build(BuildContext context) {
    return Consumer<BranchProvider>(
      builder: (context, bp, _) {
        final currentId = bp.currentBranchId;

        if (currentId == null) {
          return const Center(child: CircularProgressIndicator());
        }

        if (!bp.hasMultipleBranches) {
          return bodyBuilder(currentId);
        }

        return Column(
          children: [
            BranchTabBar(bp: bp, showAllTab: showAllTab),
            Expanded(child: bodyBuilder(currentId)),
          ],
        );
      },
    );
  }
}

/// Shared branch tab bar with online-status dots + optional "الكل" tab.
class BranchTabBar extends StatelessWidget {
  final BranchProvider bp;
  final bool showAllTab;

  const BranchTabBar({super.key, required this.bp, this.showAllTab = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surface,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            if (showAllTab)
              _AllTab(
                isSelected: bp.isAllSelected,
                onTap: () => bp.selectAll(),
              ),
            ...bp.branches.map((branch) {
              final isSelected = !bp.isAllSelected && branch.id == bp.currentBranchId;
              return _BranchTab(
                branch: branch,
                isSelected: isSelected,
                isOnline: bp.isBranchOnline(branch.id),
                onTap: () => bp.selectBranch(branch),
              );
            }),
          ],
        ),
      ),
    );
  }
}

class _AllTab extends StatelessWidget {
  final bool isSelected;
  final VoidCallback onTap;

  const _AllTab({required this.isSelected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: isSelected ? AppTheme.primaryColor : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.apps,
              size: 14,
              color: isSelected ? AppTheme.primaryColor : AppTheme.textSecondary,
            ),
            const SizedBox(width: 6),
            Text(
              'الكل',
              style: TextStyle(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                color: isSelected ? AppTheme.primaryColor : AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BranchTab extends StatelessWidget {
  final BranchInfo branch;
  final bool isSelected;
  final bool isOnline;
  final VoidCallback onTap;

  const _BranchTab({
    required this.branch,
    required this.isSelected,
    required this.isOnline,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: isSelected ? AppTheme.primaryColor : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Online status dot
            Container(
              width: 8,
              height: 8,
              margin: const EdgeInsetsDirectional.only(end: 6),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isOnline ? const Color(0xFF22C55E) : const Color(0xFFEF4444),
              ),
            ),
            if (branch.isMain)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 4),
                child: Icon(
                  Icons.star,
                  size: 14,
                  color: isSelected ? AppTheme.primaryColor : AppTheme.textSecondary,
                ),
              ),
            Text(
              branch.displayName,
              style: TextStyle(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                color: isSelected ? AppTheme.primaryColor : AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

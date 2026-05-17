import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';
import 'package:quickserve_shared/utils/app_theme.dart';

/// Wraps screen body with branch tab selection when multiple branches exist.
/// Single-branch: renders [bodyBuilder] directly.
/// Multi-branch: shows a tab row at the top and calls [bodyBuilder] with
/// the currently selected branchId.
class BranchAwareScaffold extends StatefulWidget {
  final Widget Function(String branchId) bodyBuilder;

  const BranchAwareScaffold({super.key, required this.bodyBuilder});

  @override
  State<BranchAwareScaffold> createState() => _BranchAwareScaffoldState();
}

class _BranchAwareScaffoldState extends State<BranchAwareScaffold> {
  @override
  Widget build(BuildContext context) {
    return Consumer<BranchProvider>(
      builder: (context, bp, _) {
        final currentId = bp.currentBranchId;

        if (currentId == null) {
          return const Center(child: CircularProgressIndicator());
        }

        if (!bp.hasMultipleBranches) {
          return widget.bodyBuilder(currentId);
        }

        return Column(
          children: [
            _BranchTabBar(bp: bp),
            Expanded(child: widget.bodyBuilder(currentId)),
          ],
        );
      },
    );
  }
}

class _BranchTabBar extends StatelessWidget {
  final BranchProvider bp;

  const _BranchTabBar({required this.bp});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surface,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: bp.branches.map((branch) {
            final isSelected = branch.id == bp.currentBranchId;
            return InkWell(
              onTap: () => bp.selectBranch(branch),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: isSelected
                          ? AppTheme.primaryColor
                          : Colors.transparent,
                      width: 2,
                    ),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (branch.isMain)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 6),
                        child: Icon(
                          Icons.star,
                          size: 14,
                          color: isSelected
                              ? AppTheme.primaryColor
                              : AppTheme.textSecondary,
                        ),
                      ),
                    Text(
                      branch.displayName,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight:
                            isSelected ? FontWeight.bold : FontWeight.normal,
                        color: isSelected
                            ? AppTheme.primaryColor
                            : AppTheme.textSecondary,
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

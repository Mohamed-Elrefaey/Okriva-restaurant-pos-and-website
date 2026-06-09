import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/branch_provider.dart';

/// Wraps screen body with the current branch id from [BranchProvider].
/// Rebuilds whenever the branch changes so child screens can reload data.
class BranchAwareScaffold extends StatelessWidget {
  final Widget Function(String branchId) bodyBuilder;
  final bool showAllTab;

  const BranchAwareScaffold({
    super.key,
    required this.bodyBuilder,
    this.showAllTab = false,
  });

  @override
  Widget build(BuildContext context) {
    final branchId = Provider.of<BranchProvider>(context).currentBranchId ?? '';
    return bodyBuilder(branchId);
  }
}



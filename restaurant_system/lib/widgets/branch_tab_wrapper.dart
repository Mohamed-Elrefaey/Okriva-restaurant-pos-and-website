import 'package:flutter/material.dart';

/// Wraps any admin screen with a passthrough.
/// Since the system now operates as a single restaurant with one branch,
/// this simply renders [builder] directly.
class BranchTabWrapper extends StatelessWidget {
  final Widget Function(String branchId) builder;
  final bool showAllTab;

  const BranchTabWrapper({
    super.key,
    required this.builder,
    this.showAllTab = false,
  });

  @override
  Widget build(BuildContext context) {
    return builder('');
  }
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/branch_provider.dart';

/// Keeps a screen in sync with the active branch.
///
/// Nine admin screens each hand-rolled the same ~30 lines: hold a
/// [BranchProvider] reference, subscribe in `didChangeDependencies`, remember
/// what was selected, reload when it changes, unsubscribe in `dispose`. The
/// copies had drifted — some reloaded on first attach, some didn't, and a
/// missed `removeListener` leaks a callback into a disposed State.
///
/// ```dart
/// class _FooScreenState extends State<FooScreen> with BranchAwareState<FooScreen> {
///   @override
///   bool get reloadOnFirstAttach => true;
///
///   @override
///   void onBranchChanged(String branchId) => _load(branchId);
/// }
/// ```
///
/// A screen that defines its own `dispose` still works — just call
/// `super.dispose()` last, as usual, and the listener is removed for you.
mixin BranchAwareState<T extends StatefulWidget> on State<T> {
  BranchProvider? _branchProvider;
  String? _lastKey;

  /// The branch this screen is showing, read live from the provider.
  String? get currentBranchId => _branchProvider?.currentBranchId;

  /// The provider, for screens that need more than the id (e.g. isAllSelected).
  BranchProvider? get branchProvider => _branchProvider;

  /// The value whose change triggers [onBranchChanged].
  ///
  /// Defaults to the branch id. [BranchProvider] also notifies for things that
  /// are not a selection change (status dots, connectivity), so comparing a key
  /// rather than reacting to every notification is what stops needless reloads.
  ///
  /// Screens with an "All branches" mode override this to fold that state in —
  /// otherwise switching between All and a branch whose id is already current
  /// would look like no change at all.
  String branchKeyOf(BranchProvider bp) => bp.currentBranchId ?? '';

  /// Called whenever [branchKeyOf] changes — and once right after the first
  /// attach when [reloadOnFirstAttach] is true.
  ///
  /// The argument is the current branch id ('' in All-branches mode); read
  /// [branchProvider] directly if you need the fuller picture.
  void onBranchChanged(String branchId);

  /// Whether to fire [onBranchChanged] once on first attach. Screens that load
  /// in `initState` generally don't need it; screens that load per-branch data
  /// themselves do.
  bool get reloadOnFirstAttach => false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bp = Provider.of<BranchProvider>(context, listen: false);
    if (_branchProvider == bp) return;

    _branchProvider?.removeListener(_handleBranchChanged);
    _branchProvider = bp;
    _branchProvider!.addListener(_handleBranchChanged);
    _lastKey = branchKeyOf(bp);

    if (reloadOnFirstAttach && _lastKey!.isNotEmpty) {
      // Defer past the current build — callers typically call setState or read
      // a provider, neither of which is safe during didChangeDependencies.
      final id = bp.currentBranchId ?? '';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) onBranchChanged(id);
      });
    }
  }

  void _handleBranchChanged() {
    final bp = _branchProvider;
    if (bp == null) return;
    final key = branchKeyOf(bp);
    if (key.isEmpty || key == _lastKey) return;
    _lastKey = key;
    if (mounted) onBranchChanged(bp.currentBranchId ?? '');
  }

  @override
  void dispose() {
    _branchProvider?.removeListener(_handleBranchChanged);
    super.dispose();
  }
}

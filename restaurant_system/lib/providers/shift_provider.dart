import 'package:flutter/foundation.dart';
import '../services/shift_service.dart';

/// Centralized shift state provider.
///
/// Initialises [isShiftActive] from [ShiftService.isShiftActiveSync] so that
/// the value is correct before any widget builds — no async gap on hot restart.
class ShiftProvider extends ChangeNotifier {
  bool _isShiftActive = ShiftService.isShiftActiveSync();

  bool get isShiftActive => _isShiftActive;

  /// Queries the database for an active shift in [branchId].
  /// Call this after the branch ID is resolved (e.g. in PosLayout._initPos).
  Future<void> loadShiftStatus(String branchId) async {
    if (branchId.isEmpty) {
      _isShiftActive = false;
      ShiftService.updateSyncStatus(false);
      notifyListeners();
      return;
    }
    final shift = await ShiftService.getActiveShift(branchId);
    _isShiftActive = shift != null;
    ShiftService.updateSyncStatus(_isShiftActive);
    ShiftService.broadcastState();
    notifyListeners();
  }

  void setShiftActive(bool value) {
    _isShiftActive = value;
    ShiftService.updateSyncStatus(value);
    notifyListeners();
  }
}

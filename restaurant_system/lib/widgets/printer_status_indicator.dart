import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/print_service.dart';

/// 12-pixel coloured dot that reflects a printer's live physical status.
///
/// Subscribes to [PrintService.watchStatus] for [printerId]. The colour
/// updates within ~2 s for USB (SetupAPI poll) and ~5 s for TCP (socket probe).
///
///   • red    — offline / unplugged / connection refused
///   • yellow — detected but not confirmed responsive
///   • green  — responding to ESC/POS commands
///
/// The dot exposes a tooltip with the Arabic state name so users see the
/// reason without needing to open diagnostics.
class PrinterStatusIndicator extends StatelessWidget {
  const PrinterStatusIndicator({
    super.key,
    required this.printerId,
    this.size = 12,
  });

  final String printerId;
  final double size;

  static const _colors = {
    PrinterLiveStatus.offline: Color(0xFFD32F2F), // red
    PrinterLiveStatus.present: Color(0xFFF9A825), // amber
    PrinterLiveStatus.ready: Color(0xFF2E7D32), // green
  };

  static const _labels = {
    PrinterLiveStatus.offline: 'غير متصل',
    PrinterLiveStatus.present: 'متصل لكن لا يستجيب',
    PrinterLiveStatus.ready: 'جاهز',
  };

  @override
  Widget build(BuildContext context) {
    final printService = context.read<PrintService>();
    return StreamBuilder<PrinterLiveStatus>(
      stream: printService.watchStatus(printerId),
      // Default to "offline" until the first probe completes — the cached
      // value (if any) is emitted synchronously on subscribe by watchStatus.
      initialData: PrinterLiveStatus.offline,
      builder: (context, snap) {
        final status = snap.data ?? PrinterLiveStatus.offline;
        return Tooltip(
          message: _labels[status] ?? '',
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _colors[status],
              boxShadow: status == PrinterLiveStatus.ready
                  ? [
                      BoxShadow(
                        color: _colors[status]!.withValues(alpha: 0.4),
                        blurRadius: 4,
                      ),
                    ]
                  : null,
            ),
          ),
        );
      },
    );
  }
}

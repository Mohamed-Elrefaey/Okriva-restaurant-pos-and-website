import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:restaurant_system/providers/branch_provider.dart';
import 'package:restaurant_system/providers/shift_provider.dart';
import 'package:restaurant_system/services/local_auth_service.dart';
import 'package:restaurant_system/services/print_service.dart';
import 'package:restaurant_system/services/shift_receipt_builder.dart';
import 'package:restaurant_system/services/shift_service.dart';
import 'package:restaurant_system/services/socket_service.dart';
import 'package:quickserve_shared/utils/log.dart';

class ShiftButton extends StatefulWidget {
  const ShiftButton({super.key});

  @override
  State<ShiftButton> createState() => _ShiftButtonState();
}

class _ShiftButtonState extends State<ShiftButton> {
  Map<String, dynamic>? _activeShift;
  bool _loading = true;
  bool _loadInProgress = false;
  Timer? _ticker;
  Duration _elapsed = Duration.zero;

  String _lastLoadedBranchId = '';
  BranchProvider? _branchListener;

  @override
  void initState() {
    super.initState();
    ShiftService().addListener(_onShiftServiceChanged);
    final id = _branchId;
    if (id.isNotEmpty) {
      _loadActiveShift();
    } else {
      _loading = false;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bp = Provider.of<BranchProvider>(context, listen: false);
    if (_branchListener != bp) {
      _branchListener?.removeListener(_onBranchChanged);
      _branchListener = bp;
      _branchListener!.addListener(_onBranchChanged);
    }
    _reloadIfBranchChanged();
  }

  void _onShiftServiceChanged() => _loadActiveShift();
  void _onBranchChanged() => _reloadIfBranchChanged();

  void _reloadIfBranchChanged() {
    final id = _branchId;
    if (id.isNotEmpty && id != _lastLoadedBranchId) {
      _loadActiveShift();
    }
  }

  @override
  void dispose() {
    ShiftService().removeListener(_onShiftServiceChanged);
    _branchListener?.removeListener(_onBranchChanged);
    _ticker?.cancel();
    super.dispose();
  }

  String get _branchId {
    try {
      return Provider.of<BranchProvider>(
            context,
            listen: false,
          ).currentBranchId ??
          '';
    } catch (e) {
      Log.e('ShiftButton', 'ShiftButton._branchId: ERROR → $e');
      return '';
    }
  }

  Future<void> _loadActiveShift() async {
    if (!mounted || _loadInProgress) return;
    final branchId = _branchId;
    if (branchId.isEmpty) {
      if (mounted) {
        setState(() {
          _activeShift = null;
          _loading = false;
        });
      }
      return;
    }
    _loadInProgress = true;
    try {
      // Keep the current local value visible during a background re-read.
      // The spinner is only appropriate before the first branch lookup.
      if (_lastLoadedBranchId != branchId) {
        setState(() => _loading = true);
      }
      final shift = await ShiftService.getActiveShift(branchId);
      if (!mounted) return;
      final elapsed = shift != null
          ? DateTime.now().difference(
              DateTime.fromMillisecondsSinceEpoch(shift['started_at'] as int),
            )
          : Duration.zero;
      _lastLoadedBranchId = branchId;
      setState(() {
        _activeShift = shift;
        _elapsed = elapsed;
        _loading = false;
      });
      if (shift != null) _startTicker(shift);
    } catch (e) {
      Log.e('ShiftButton', 'ShiftButton._loadActiveShift error: $e');
      if (mounted) {
        setState(() {
          _activeShift = null;
          _loading = false;
        });
      }
    } finally {
      _loadInProgress = false;
    }
  }

  void _startTicker(Map<String, dynamic> shift) {
    _ticker?.cancel();
    final startedAt = DateTime.fromMillisecondsSinceEpoch(
      shift['started_at'] as int,
    );
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _elapsed = DateTime.now().difference(startedAt));
    });
  }

  String _formatElapsed(Duration d) {
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  Future<void> _onTap() async {
    if (_activeShift == null) {
      await _confirmStart();
    } else {
      await _confirmEnd();
    }
  }

  Future<void> _confirmStart() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('بداية شيفت'),
          content: const Text('هل تريد بدء شيفت جديد؟'),
          actionsAlignment: MainAxisAlignment.spaceBetween,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('بداية'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    final cu = LocalAuthService.currentUser;
    final shift = await ShiftService.startShift(
      cashierId: cu?.id ?? '',
      cashierName: cu?.name ?? '',
      branchId: _branchId,
    );
    if (!mounted) return;
    setState(() => _activeShift = shift);
    _startTicker(shift);
    Provider.of<ShiftProvider>(context, listen: false).setShiftActive(true);
    SocketService.emit('shift:start', {});
  }

  Future<void> _confirmEnd() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إنهاء الشيفت'),
          content: Text(
            'مدة الشيفت: ${_formatElapsed(_elapsed)}\nهل تريد إنهاء الشيفت الآن؟',
          ),
          actionsAlignment: MainAxisAlignment.spaceBetween,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('إنهاء', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    final endedShift = await ShiftService.endShift(
      id: _activeShift!['id'] as String,
      reason: 'manual_end',
    );
    _ticker?.cancel();
    if (!mounted) return;
    Provider.of<ShiftProvider>(context, listen: false).setShiftActive(false);
    SocketService.emit('shift:end', {});
    setState(() {
      _activeShift = null;
      _elapsed = Duration.zero;
    });

    final report = await ShiftService.getShiftReport(endedShift);
    if (!mounted) return;

    final shouldPrint = await showDialog<bool>(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('طباعة التقرير'),
          content: const Text('هل تريد طباعة تقرير الشيفت؟'),
          actionsAlignment: MainAxisAlignment.spaceBetween,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('تخطي'),
            ),
            ElevatedButton.icon(
              icon: const Icon(Icons.print),
              label: const Text('طباعة'),
              onPressed: () => Navigator.pop(context, true),
            ),
          ],
        ),
      ),
    );

    if (shouldPrint == true && mounted) {
      try {
        final printService = Provider.of<PrintService>(context, listen: false);
        await _printShiftReport(printService, report, endedShift);
      } catch (e) {
        Log.e('ShiftButton', '⚠️ shift print error: $e');
      }
    }

    // Ask whether to print the product sales receipt (kitchen/stock copy).
    if (mounted && report.topProducts.isNotEmpty) {
      final printProducts = await showDialog<bool>(
        context: context,
        builder: (_) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('طباعة المنتجات المباعة'),
            content: const Text('هل تريد طباعة تقرير المنتجات المباعة للمطبخ؟'),
            actionsAlignment: MainAxisAlignment.spaceBetween,
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('تخطي'),
              ),
              ElevatedButton.icon(
                icon: const Icon(Icons.print),
                label: const Text('طباعة'),
                onPressed: () => Navigator.pop(context, true),
              ),
            ],
          ),
        ),
      );

      if (printProducts == true && mounted) {
        try {
          final printService = Provider.of<PrintService>(
            context,
            listen: false,
          );
          final products = report.topProducts
              .map(
                (p) => (
                  name: (p['product_name'] as String?) ?? '',
                  qty: (p['qty'] as num?)?.toInt() ?? 0,
                  category: (p['category_name'] as String?) ?? '',
                  extras: const <String>[],
                ),
              )
              .where((p) => p.name.isNotEmpty)
              .toList();
          if (products.isNotEmpty) {
            await ShiftReceiptBuilder.printProductSalesReport(
              printService: printService,
              shiftName: endedShift['shift_name'] as String? ?? 'تقرير الشيفت',
              products: products,
            );
          }
        } catch (e) {
          Log.e('ShiftButton', '⚠️ product sales print error: $e');
        }
      }
    }
  }

  Future<void> _printShiftReport(
    PrintService printService,
    ShiftReportData report,
    Map<String, dynamic> shiftMap,
  ) async {
    final orders = report.orders;

    int cashierTotal = 0, cashierPickup = 0, cashierPickupUnpaid = 0;
    int cashierHall = 0, cashierDelivery = 0;
    int webTotal = 0, webPickup = 0, webDelivery = 0;
    double totalRevenue = 0, paidRevenue = 0, deliveryFeeTotal = 0;
    double totalDiscount = 0;
    int deliveryFeeOrderCount = 0;

    for (final o in orders) {
      final t = (o['type'] as String? ?? '').toUpperCase();
      final src = (o['source'] as String? ?? 'POS').toUpperCase();
      final s = (o['status'] as String? ?? '').toUpperCase();
      final isCancelled = s == 'CANCELLED' || s == 'REJECTED';
      final isPaid = (o['is_paid'] as int?) == 1 || s == 'COMPLETED';

      if (src == 'WEB') {
        webTotal++;
        if (t == 'DELIVERY') {
          webDelivery++;
        } else if (t.contains('PICKUP')) {
          webPickup++;
        }
      } else {
        cashierTotal++;
        if (t == 'DELIVERY') {
          cashierDelivery++;
        } else if (t == 'PICKUP_UNPAID') {
          if (isPaid) {
            cashierPickup++;
          } else {
            cashierPickupUnpaid++;
          }
        } else if (t == 'PICKUP' || t == 'PICKUP_PAID') {
          cashierPickup++;
        } else if (t == 'DINE_IN') {
          cashierHall++;
        }
      }

      if (!isCancelled) {
        final tot = (o['total'] as num?)?.toDouble() ?? 0;
        totalRevenue += tot;
        final subtotal = (o['subtotal'] as num?)?.toDouble() ?? 0;
        final deliveryFee = (o['delivery_fee'] as num?)?.toDouble() ?? 0;
        totalDiscount +=
            (subtotal + deliveryFee - tot).clamp(0.0, double.infinity).toDouble();
        if (isPaid) {
          paidRevenue += tot;
          if (deliveryFee > 0) {
            deliveryFeeTotal += deliveryFee;
            deliveryFeeOrderCount++;
          }
        }
      }
    }

    final startedAt = DateTime.fromMillisecondsSinceEpoch(
      shiftMap['started_at'] as int,
    );
    final endedAtMs = shiftMap['ended_at'] as int?;
    final endedAt = endedAtMs != null
        ? DateTime.fromMillisecondsSinceEpoch(endedAtMs)
        : null;

    await ShiftReceiptBuilder.printShiftReport(
      printService: printService,
      shiftName: shiftMap['shift_name'] as String? ?? 'تقرير الشيفت',
      startedAt: startedAt,
      endedAt: endedAt,
      totalOrders: report.orderCount,
      cashierTotal: cashierTotal,
      cashierPickup: cashierPickup,
      cashierPickupUnpaid: cashierPickupUnpaid,
      cashierHall: cashierHall,
      cashierDelivery: cashierDelivery,
      webTotal: webTotal,
      webPickup: webPickup,
      webDelivery: webDelivery,
      orderLines: const [],
      totalRevenue: totalRevenue,
      totalDiscount: totalDiscount,
      paidRevenue: paidRevenue,
      unpaidRevenue: totalRevenue - paidRevenue,
      hasDelivery: deliveryFeeOrderCount > 0,
      deliveryOrderCount: deliveryFeeOrderCount,
      deliveryFeeTotal: deliveryFeeTotal,
      totalExpenses: report.totalExpenses,
      netProfit: paidRevenue - deliveryFeeTotal - report.totalExpenses,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const SizedBox(
        width: 32,
        height: 32,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }

    final isActive = _activeShift != null;
    final shiftName = _activeShift?['shift_name'] as String?;
    return Tooltip(
      message: isActive
          ? (shiftName != null ? 'إنهاء $shiftName' : 'إنهاء الشيفت')
          : 'بداية شيفت',
      child: TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: isActive ? Colors.red : Colors.green,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        ),
        onPressed: _onTap,
        icon: Icon(
          isActive ? Icons.stop_circle_outlined : Icons.play_circle_outlined,
          size: 20,
        ),
        label: Text(
          isActive
              ? (_activeShift?['shift_name'] != null
                    ? '${_activeShift!['shift_name']} — ${_formatElapsed(_elapsed)}'
                    : _formatElapsed(_elapsed))
              : 'شيفت',
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }
}

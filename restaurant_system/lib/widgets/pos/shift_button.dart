import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:restaurant_system/providers/branch_provider.dart';
import 'package:restaurant_system/providers/pos_provider.dart';
import 'package:restaurant_system/services/local_auth_service.dart';
import 'package:restaurant_system/services/print_service.dart';
import 'package:restaurant_system/services/shift_receipt_builder.dart';
import 'package:restaurant_system/services/shift_service.dart';

class ShiftButton extends StatefulWidget {
  const ShiftButton({super.key});

  @override
  State<ShiftButton> createState() => _ShiftButtonState();
}

class _ShiftButtonState extends State<ShiftButton> {
  Map<String, dynamic>? _activeShift;
  bool _loading = true;
  Timer? _ticker;
  Duration _elapsed = Duration.zero;

  // Track last loaded branchId so we reload once the branchId becomes
  // available (initState runs before AuthProvider is fully seeded).
  String _lastLoadedBranchId = '';
  AuthProvider? _authListener;

  @override
  void initState() {
    super.initState();
    _loadActiveShift();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Subscribe to AuthProvider so we reload when the user's branchId arrives.
    final auth = Provider.of<AuthProvider>(context, listen: false);
    if (_authListener != auth) {
      _authListener?.removeListener(_onAuthChanged);
      _authListener = auth;
      _authListener!.addListener(_onAuthChanged);
    }
    _reloadIfBranchChanged();
  }

  void _onAuthChanged() => _reloadIfBranchChanged();

  void _reloadIfBranchChanged() {
    final id = _branchId;
    if (id.isNotEmpty && id != _lastLoadedBranchId && !_loading) {
      _loadActiveShift();
    }
  }

  @override
  void dispose() {
    _authListener?.removeListener(_onAuthChanged);
    _ticker?.cancel();
    super.dispose();
  }

  String get _branchId {
    try {
      final fromBranch = Provider.of<BranchProvider>(context, listen: false).currentBranchId;
      if (fromBranch != null && fromBranch.isNotEmpty) return fromBranch;
      // BranchProvider is not seeded for cashier sessions — fall back to AuthProvider.
      final auth = Provider.of<AuthProvider>(context, listen: false);
      return auth.currentUser?.branchId
          ?? auth.currentUser?.restaurantId
          ?? LocalAuthService.currentUser?.restaurantId
          ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> _loadActiveShift() async {
    if (!mounted) return;
    final branchId = _branchId;
    setState(() => _loading = true);
    final shift = await ShiftService.getActiveShift(branchId);
    if (!mounted) return;
    // Pre-compute elapsed so the counter shows the correct time immediately
    // (no 1-second flash of 00:00:00 after login/resume).
    final elapsed = shift != null
        ? DateTime.now().difference(
            DateTime.fromMillisecondsSinceEpoch(shift['started_at'] as int))
        : Duration.zero;
    _lastLoadedBranchId = branchId;
    setState(() {
      _activeShift = shift;
      _elapsed     = elapsed;
      _loading     = false;
    });
    if (shift != null) _startTicker(shift);
  }

  void _startTicker(Map<String, dynamic> shift) {
    _ticker?.cancel();
    final startedAt = DateTime.fromMillisecondsSinceEpoch(shift['started_at'] as int);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _elapsed = DateTime.now().difference(startedAt));
    });
  }

  String _formatElapsed(Duration d) {
    final h  = d.inHours.toString().padLeft(2, '0');
    final m  = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s  = (d.inSeconds % 60).toString().padLeft(2, '0');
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

    final auth     = Provider.of<AuthProvider>(context, listen: false);
    final shift    = await ShiftService.startShift(
      cashierId:   auth.currentUser?.id ?? '',
      cashierName: auth.currentUser?.name ?? '',
      branchId:    _branchId,
    );
    if (!mounted) return;
    setState(() => _activeShift = shift);
    _startTicker(shift);
    Provider.of<PosProvider>(context, listen: false).setShiftActive(true);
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
      id:     _activeShift!['id'] as String,
      reason: 'manual_end',
    );
    _ticker?.cancel();
    if (!mounted) return;
    Provider.of<PosProvider>(context, listen: false).setShiftActive(false);
    setState(() {
      _activeShift = null;
      _elapsed     = Duration.zero;
    });

    final report = await ShiftService.getShiftReport(endedShift);
    if (!mounted) return;

    final shouldPrint = await showDialog<bool>(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title:   const Text('طباعة التقرير'),
          content: const Text('هل تريد طباعة تقرير الشيفت؟'),
          actionsAlignment: MainAxisAlignment.spaceBetween,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('تخطي'),
            ),
            ElevatedButton.icon(
              icon:      const Icon(Icons.print),
              label:     const Text('طباعة'),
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
        debugPrint('⚠️ shift print error: $e');
      }
    }

    // Ask whether to print the product sales receipt (kitchen/stock copy).
    if (mounted && report.topProducts.isNotEmpty) {
      final printProducts = await showDialog<bool>(
        context: context,
        builder: (_) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title:   const Text('طباعة المنتجات المباعة'),
            content: const Text('هل تريد طباعة تقرير المنتجات المباعة للمطبخ؟'),
            actionsAlignment: MainAxisAlignment.spaceBetween,
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('تخطي'),
              ),
              ElevatedButton.icon(
                icon:      const Icon(Icons.print),
                label:     const Text('طباعة'),
                onPressed: () => Navigator.pop(context, true),
              ),
            ],
          ),
        ),
      );

      if (printProducts == true && mounted) {
        try {
          final printService = Provider.of<PrintService>(context, listen: false);
          final products = report.topProducts
              .map((p) => (
                    name: (p['product_name'] as String?) ?? '',
                    qty:  (p['qty'] as num?)?.toInt() ?? 0,
                  ))
              .where((p) => p.name.isNotEmpty)
              .toList();
          if (products.isNotEmpty) {
            await ShiftReceiptBuilder.printProductSalesReport(
              printService: printService,
              shiftName:    endedShift['shift_name'] as String? ?? 'تقرير الشيفت',
              products:     products,
            );
          }
        } catch (e) {
          debugPrint('⚠️ product sales print error: $e');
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

    for (final o in orders) {
      final t   = (o['type']   as String? ?? '').toUpperCase();
      final src = (o['source'] as String? ?? 'POS').toUpperCase();

      if (src == 'WEB') {
        webTotal++;
        if (t == 'DELIVERY') {
          webDelivery++;
          deliveryFeeTotal += (o['delivery_fee'] as num?)?.toDouble() ?? 0;
        } else if (t.contains('PICKUP')) { webPickup++; }
      } else {
        cashierTotal++;
        if (t == 'DELIVERY') {
          cashierDelivery++;
          deliveryFeeTotal += (o['delivery_fee'] as num?)?.toDouble() ?? 0;
        } else if (t == 'PICKUP_UNPAID') {
          cashierPickupUnpaid++;
        } else if (t == 'PICKUP' || t == 'PICKUP_PAID') {
          cashierPickup++;
        } else if (t == 'DINE_IN') {
          cashierHall++;
        }
      }

      final s = (o['status'] as String? ?? '').toUpperCase();
      final isCancelled = s == 'CANCELLED' || s == 'REJECTED';
      if (!isCancelled) {
        final tot = (o['total'] as num?)?.toDouble() ?? 0;
        totalRevenue += tot;
        final isPaid = (o['is_paid'] as int?) == 1 || s == 'COMPLETED';
        if (isPaid) paidRevenue += tot;
      }
    }

    final totalDelivery = cashierDelivery + webDelivery;

    final startedAt = DateTime.fromMillisecondsSinceEpoch(shiftMap['started_at'] as int);
    final endedAtMs = shiftMap['ended_at'] as int?;
    final endedAt   = endedAtMs != null
        ? DateTime.fromMillisecondsSinceEpoch(endedAtMs)
        : null;

    await ShiftReceiptBuilder.printShiftReport(
      printService:        printService,
      shiftName:           shiftMap['shift_name'] as String? ?? 'تقرير الشيفت',
      startedAt:           startedAt,
      endedAt:             endedAt,
      totalOrders:         report.orderCount,
      cashierTotal:        cashierTotal,
      cashierPickup:       cashierPickup,
      cashierPickupUnpaid: cashierPickupUnpaid,
      cashierHall:         cashierHall,
      cashierDelivery:     cashierDelivery,
      webTotal:            webTotal,
      webPickup:           webPickup,
      webDelivery:         webDelivery,
        orderLines:          const [],
      totalRevenue:        totalRevenue,
      paidRevenue:         paidRevenue,
      unpaidRevenue:       totalRevenue - paidRevenue,
      hasDelivery:         totalDelivery > 0,
      deliveryOrderCount:  totalDelivery,
      deliveryFeeTotal:    deliveryFeeTotal,
      totalExpenses:       report.totalExpenses,
      netProfit:           paidRevenue - deliveryFeeTotal - report.totalExpenses,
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
          isActive ? _formatElapsed(_elapsed) : 'شيفت',
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }
}

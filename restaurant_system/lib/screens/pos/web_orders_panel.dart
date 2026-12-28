import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/web_order_model.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:restaurant_system/providers/branch_provider.dart';
import 'package:restaurant_system/providers/pos_provider.dart';
import 'package:restaurant_system/services/local_database.dart';
import 'package:restaurant_system/services/shift_service.dart';
import 'package:restaurant_system/services/print_service.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'package:restaurant_system/services/socket_service.dart';
import 'package:quickserve_shared/utils/log.dart';

class WebOrdersPanel extends StatefulWidget {
  const WebOrdersPanel({super.key});

  @override
  State<WebOrdersPanel> createState() => _WebOrdersPanelState();
}

class _WebOrdersPanelState extends State<WebOrdersPanel> {
  List<WebOrder> _webOrders = [];
  final Set<String> _newCustomerOrderIds = {};
  bool _isLoading =
      false; // no initial spinner — list shows empty then populates
  bool _isMounted = false;
  void Function(Map<String, dynamic>)? _onNewOrderHandler;
  void Function(Map<String, dynamic>)? _onAcceptedHandler;
  void Function(Map<String, dynamic>)? _onRejectedHandler;
  void Function(Map<String, dynamic>)? _onCancelledHandler;
  void Function(Map<String, dynamic>)? _onExpiredHandler;

  @override
  void initState() {
    super.initState();
    _isMounted = true;
    _loadWebOrders();
    _setupSocketListeners();
  }

  void _setupSocketListeners() {
    _onNewOrderHandler = (data) {
      if (!_isMounted) return;
      _handleNewWebOrder(data);
    };
    SocketService.onNewOrder(_onNewOrderHandler!);

    _onAcceptedHandler = (data) {
      if (!_isMounted) return;
      final orderId = data['orderId'] as String?;
      if (orderId == null) return;
      Log.d(
        'WebOrdersPanel',
        '✅ Order $orderId accepted - removing from panel',
      );
      setState(() {
        _webOrders.removeWhere((o) => o.id == orderId);
        _newCustomerOrderIds.remove(orderId);
      });
    };
    SocketService.onOrderAccepted(_onAcceptedHandler!);

    _onRejectedHandler = (data) {
      if (!_isMounted) return;
      final orderId = data['orderId'] as String?;
      if (orderId == null) return;
      Log.e(
        'WebOrdersPanel',
        '❌ Order $orderId rejected - removing from panel',
      );
      setState(() {
        _webOrders.removeWhere((o) => o.id == orderId);
        _newCustomerOrderIds.remove(orderId);
      });
    };
    SocketService.onOrderRejected(_onRejectedHandler!);

    _onCancelledHandler = (data) {
      if (!_isMounted) return;
      final orderId = data['orderId'] as String?;
      if (orderId == null) return;
      Log.d(
        'WebOrdersPanel',
        '🚫 Order $orderId cancelled - removing from panel',
      );
      setState(() {
        _webOrders.removeWhere((o) => o.id == orderId);
      });
    };
    SocketService.onOrderCancelledByCustomer(_onCancelledHandler!);
    SocketService.onOrderCancelled(_onCancelledHandler!);

    _onExpiredHandler = (data) {
      if (!_isMounted) return;
      final orderId = data['orderId'] as String?;
      if (orderId == null) return;
      Log.d('WebOrdersPanel', '⏰ Order $orderId expired - removing from panel');
      setState(() {
        _webOrders.removeWhere((o) => o.id == orderId);
      });
    };
    SocketService.onOrderExpired(_onExpiredHandler!);
  }

  Future<void> _handleNewWebOrder(Map<String, dynamic> data) async {
    try {
      final order = WebOrder.fromJson(data);
      if (!order.isPending) return;
      if (!_isMounted) return;

      // Detect whether this is a first-time customer. Match by phone only —
      // phone is the unique business key, so this works regardless of how the
      // record's restaurantId was stored/synced (avoids false "new customer").
      bool isNewCustomer = false;
      if (order.customerPhone.isNotEmpty) {
        try {
          final existing = await OfflineDatabaseService.getCustomerByPhone(
            order.customerPhone,
          );
          isNewCustomer = existing == null;
        } catch (e) {
          Log.w('WebOrdersPanel', '_handleNewWebOrder failed', e);
        }
      }

      if (!_isMounted) return;
      setState(() {
        _webOrders.removeWhere((o) => o.id == order.id);
        _webOrders.add(order);
        if (isNewCustomer) _newCustomerOrderIds.add(order.id);
      });
    } catch (e) {
      Log.d('WebOrdersPanel', '_handleNewWebOrder: $e');
    }
  }

  Future<void> _loadWebOrders() async {
    if (!_isMounted) return;
    try {
      final api = context.read<RestaurantApiService>();
      final authProvider = context.read<AuthProvider>();
      Log.d(
        'WebOrdersPanel',
        '📡 _loadWebOrders: token=${api.token != null ? 'non-null' : 'NULL'}',
      );
      final orders = await api.getPendingWebOrders();
      if (_isMounted) {
        Log.d(
          'WebOrdersPanel',
          '📡 _loadWebOrders: got ${orders.length} orders from API',
        );
        final pending = orders.where((o) => o.isPending).toList();
        Log.d(
          'WebOrdersPanel',
          '📡 _loadWebOrders: ${pending.length} pending after filter',
        );
        final newIds = <String>{};
        final restaurantId = authProvider.currentUser?.restaurantId;
        if (restaurantId != null) {
          for (final o in pending) {
            if (o.customerPhone.isNotEmpty) {
              final existing = await OfflineDatabaseService.getCustomer(
                restaurantId,
                o.customerPhone,
              );
              if (existing == null) {
                newIds.add(o.id);
              }
            }
          }
        }
        setState(() {
          _webOrders = pending;
          _newCustomerOrderIds
            ..clear()
            ..addAll(newIds);
          _isLoading = false;
        });
        Log.d(
          'WebOrdersPanel',
          '📡 _loadWebOrders: setState complete, _webOrders=${_webOrders.length}',
        );
      }
    } catch (e) {
      Log.e('WebOrdersPanel', '❌ _loadWebOrders error: $e');
      if (_isMounted) setState(() => _isLoading = false);
    }
  }

  /// Save the customer and delivery address carried by a web order.
  ///
  /// Mirrors what the till does when the cashier types a number: the customer
  /// table is the only source of identity now, so anything that takes an order
  /// has to write to it or the customer simply does not exist here.
  Future<void> _registerWebCustomer(WebOrder order, String restaurantId) async {
    final phone = (order.customerPhone).trim();
    if (phone.isEmpty || restaurantId.isEmpty) return;
    try {
      final existing = await OfflineDatabaseService.getCustomer(
        restaurantId,
        phone,
      );
      var customerId = existing?['id'] as String? ?? '';
      if (customerId.isEmpty) {
        customerId = 'web_${phone}_${DateTime.now().millisecondsSinceEpoch}';
        await OfflineDatabaseService.saveCustomer({
          'id': customerId,
          'phone': phone,
          'name': order.customerName,
        }, restaurantId);
      }

      final address = (order.deliveryAddress ?? '').trim();
      if (address.isEmpty) return;

      // Same de-duplication as the till: one row per distinct address, and the
      // first one on file stays the default.
      final saved = await OfflineDatabaseService.getCustomerAddresses(
        customerId,
      );
      final match = saved.where(
        (a) => (a['address'] as String? ?? '').trim() == address,
      );
      final existingAddr = match.isNotEmpty ? match.first : null;
      final isDefault = existingAddr != null
          ? (existingAddr['is_default'] as int? ?? 0) == 1
          : saved.isEmpty;
      await OfflineDatabaseService.saveCustomerAddress({
        'id':
            existingAddr?['id'] ??
            'web_${customerId}_${DateTime.now().millisecondsSinceEpoch}',
        'customerId': customerId,
        'customer_id': customerId,
        'address': address,
        'areaId': order.areaId,
        'area_id': order.areaId,
        'isDefault': isDefault,
        'is_default': isDefault ? 1 : 0,
      });
    } catch (e) {
      Log.w('WebOrdersPanel', '_registerWebCustomer failed', e);
    }
  }

  Future<void> _acceptOrder(WebOrder order) async {
    if (!_isMounted) return;
    if (!context.read<PosProvider>().hasActiveShift) {
      showDialog<void>(
        context: context,
        builder: (_) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('لا يوجد شيفت نشط', textAlign: TextAlign.right),
            content: const Text(
              'يجب بدء الشيفت أولاً قبل قبول أي طلب.',
              textAlign: TextAlign.right,
            ),
            actions: [
              ElevatedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('حسناً'),
              ),
            ],
          ),
        ),
      );
      return;
    }
    // Optimistic remove from panel — re-added on failure
    setState(() {
      _webOrders.removeWhere((o) => o.id == order.id);
    });
    try {
      final api = context.read<RestaurantApiService>();
      final branchProvider = context.read<BranchProvider>();
      final authProvider = context.read<AuthProvider>();
      final printService = context.read<PrintService>();
      final result = await api.acceptWebOrder(order.id);

      if (result == null) {
        if (_isMounted) {
          _loadWebOrders();
          _showMessage('فشل قبول الطلب — حاول مجدداً', Colors.red);
        }
        return;
      }

      // Assign a local web order number (WEB-1000 … WEB-2000) for this branch.
      // branchId must come from the logged-in session, NOT from the web order
      // payload (order.restaurantId) — they can differ for multi-branch setups
      // and would cause the order to be saved under the wrong restaurant_id,
      // making it invisible to every screen that queries by the current branchId.
      final branchId =
          branchProvider.currentBranchId ??
          authProvider.currentUser?.branchId ??
          authProvider.currentUser?.restaurantId ??
          'default';

      String? webNumber;
      try {
        // Persist to local DB so the orders list shows the web number.
        // Use the server's Order ID if available (result.orderId), otherwise the
        // web order's own ID.  _mergeOrders will only update status/payment on
        // an existing local row, so simpleOrderNumber is preserved after sync.
        final localId = result.orderId ?? order.id;

        // Assign to the active cashier shift so web orders appear in shift
        // reports and All Orders screen (same as POS order flow in cart_panel).
        final activeShift = await ShiftService.getActiveShift(
          branchId.isNotEmpty ? branchId : 'default',
        );
        final activeShiftId = activeShift?['id'] as String?;

        // restaurant_id is a foreign key onto the local restaurant table, and
        // the branch id is not a row in it. Writing the branch id there made
        // every accepted web order fail the constraint — "تم القبول ولكن فشل
        // حفظ الطلب محلياً" — so the order never reached the orders screen.
        // ensureOrderRestaurantId resolves (and creates) the real row, which
        // is what the till's own save path has always used.
        final localRestaurantId = await LocalDatabase.ensureOrderRestaurantId(
          branchId,
        );
        final orderToSave = <String, dynamic>{
          'id': localId,
          'branchId': branchId,
          'restaurantId': localRestaurantId,
          'orderNumber': order.orderNumber,
          'type': order.orderType,
          // Accepting a web order settles it, delivery included. Filing
          // delivery as ACCEPTED and unpaid parked every one of them in the
          // unpaid list with nothing left to collect.
          'status': 'COMPLETED',
          'source': 'WEB',
          'customerName': order.customerName,
          'customerPhone': order.customerPhone,
          'areaId': order.areaId,
          'deliveryAddress': order.deliveryAddress,
          'deliveryFee': order.deliveryFee,
          'subtotal': order.subtotal,
          'total': order.total,
          'notes': order.notes,
          'isPaid': true,
          'isSynced': true,
          'createdAt': order.createdAt.toIso8601String(),
          'shiftId': ?activeShiftId,
          'items': order.items.map((i) => i.toJson()).toList(),
        };
        if (activeShiftId != null) {
          final saved = await LocalDatabase.saveOrderWithNextShiftNumber(
            shiftId: activeShiftId,
            orderData: orderToSave,
            isWeb: true,
            enqueueForSync: false,
          );
          webNumber = saved.number;
        } else {
          webNumber = await ShiftService.getNextOrderNumber(
            branchId,
            isWeb: true,
          );
          orderToSave['simpleOrderNumber'] = webNumber;
          await OfflineDatabaseService.saveOrder(orderToSave);
        }

        // Register the customer who placed it. Accepting a web order recorded
        // the order but never the caller, so someone who ordered through the
        // site came back unknown the moment their number was typed at the
        // till — the same gap the pickup path had.
        await _registerWebCustomer(order, localRestaurantId);
      } catch (e, stack) {
        Log.e(
          'WebOrdersPanel',
          '❌ Web order save failed (order will not appear in lists): $e\n$stack',
        );
        // Red, not orange: the order is accepted on the server but exists
        // nowhere on this machine — it will not print, will not appear in any
        // list, and will not be counted. That is a failure, not a warning.
        if (_isMounted) {
          _showMessage(
            'فشل حفظ الطلب محلياً — لن يظهر في شاشة الطلبات. راجع السجل.',
            Colors.red,
          );
        }
      }

      // Print kitchen receipt with the assigned web number
      try {
        await printService.printKitchenReceiptFromWebOrder(
          order,
          simpleOrderNumber: webNumber,
        );
      } catch (e) {
        Log.e('WebOrdersPanel', '⚠️ Kitchen print error: $e');
        if (_isMounted) {
          _showMessage(
            'تم القبول ولكن فشلت طباعة المطبخ:\n${e.toString().replaceFirst("Exception: ", "")}',
            Colors.orange,
          );
        }
      }
    } catch (e) {
      if (e.toString().contains('already_processed')) {
        return;
      }
      Log.e('WebOrdersPanel', 'Error accepting order: $e');
      if (_isMounted) {
        _loadWebOrders();
        _showMessage('فشل قبول الطلب', Colors.red);
      }
    }
  }

  Future<void> _rejectOrder(WebOrder order) async {
    if (!_isMounted) return;
    final api = context.read<RestaurantApiService>();
    final branchProvider = context.read<BranchProvider>();
    final authProvider = context.read<AuthProvider>();

    final reason = await _showRejectReasonDialog();
    if (reason == null) return;

    setState(() {
      _webOrders.removeWhere((o) => o.id == order.id);
    });
    try {
      final result = await api.rejectWebOrder(order.id, reason: reason);
      if (result == null) {
        if (_isMounted) {
          _loadWebOrders();
          _showMessage('فشل رفض الطلب — حاول مجدداً', Colors.red);
        }
        return;
      }

      // Write to local DB so the order appears in All Orders with status=REJECTED.
      // Must not appear in Unpaid Orders (that query already excludes REJECTED).
      // branchId from session — same logic as _acceptOrder.
      final branchId =
          branchProvider.currentBranchId ??
          authProvider.currentUser?.branchId ??
          authProvider.currentUser?.restaurantId ??
          'default';
      final localId = result.orderId ?? order.id;

      // Assign to the active cashier shift so rejected web orders appear in shift
      // reports and All Orders screen (same flow as _acceptOrder).
      final currentUser = authProvider.currentUser;
      final activeShift = await ShiftService.getActiveShift(
        branchId.isNotEmpty ? branchId : 'default',
      );
      final activeShiftId = activeShift?['id'] as String?;
      final nowMs = DateTime.now().millisecondsSinceEpoch;

      try {
        // Same foreign key as the accept path: the branch id is not a row in
        // the local restaurant table, so a rejected order silently failed to
        // record too.
        final localRestaurantId = await LocalDatabase.ensureOrderRestaurantId(
          branchId,
        );
        await OfflineDatabaseService.saveOrder({
          'id': localId,
          'branchId': branchId,
          'restaurantId': localRestaurantId,
          'orderNumber': order.orderNumber,
          'type': order.orderType,
          'status': 'REJECTED',
          'source': 'WEB',
          'customerName': order.customerName,
          'customerPhone': order.customerPhone,
          'areaId': order.areaId,
          'deliveryAddress': order.deliveryAddress,
          'deliveryFee': order.deliveryFee,
          'subtotal': order.subtotal,
          'total': order.total,
          'notes': order.notes,
          'isPaid': false,
          'isSynced': true,
          'createdAt': order.createdAt.toIso8601String(),
          'shiftId': ?activeShiftId,
          'rejectedById': currentUser?.id,
          'rejectedByName': currentUser?.name,
          'rejectionReason': reason,
          'rejectedAt': DateTime.fromMillisecondsSinceEpoch(
            nowMs,
          ).toIso8601String(),
          'items': order.items.map((i) => i.toJson()).toList(),
        });
      } catch (e, stack) {
        Log.e('WebOrdersPanel', '❌ Rejected order save failed: $e\n$stack');
      }
    } catch (e) {
      if (e.toString().contains('already_processed')) {
        return;
      }
      Log.e('WebOrdersPanel', 'Error rejecting order: $e');
      if (_isMounted) {
        _loadWebOrders();
        _showMessage('فشل رفض الطلب', Colors.red);
      }
    }
  }

  Future<String?> _showRejectReasonDialog() async {
    return showDialog<String>(
      context: context,
      builder: (ctx) => _RejectReasonDialog(),
    );
  }

  void _showMessage(String message, Color color) {
    if (!_isMounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: color,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  void dispose() {
    _isMounted = false;
    if (_onNewOrderHandler != null) {
      SocketService.removeCallback(_onNewOrderHandler!);
    }
    if (_onAcceptedHandler != null) {
      SocketService.removeCallback(_onAcceptedHandler!);
    }
    if (_onRejectedHandler != null) {
      SocketService.removeCallback(_onRejectedHandler!);
    }
    if (_onCancelledHandler != null) {
      SocketService.removeCallback(_onCancelledHandler!);
    }
    if (_onExpiredHandler != null) {
      SocketService.removeCallback(_onExpiredHandler!);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border(right: BorderSide(color: Colors.grey.shade200)),
      ),
      child: Column(
        children: [
          _buildHeader(),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _webOrders.isEmpty
                ? _buildEmptyState()
                : ListView.builder(
                    padding: const EdgeInsets.all(8),
                    itemCount: _webOrders.length,
                    itemBuilder: (context, index) =>
                        _buildOrderCard(_webOrders[index]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
      ),
      child: Row(
        children: [
          const Icon(Icons.language, color: Colors.blue, size: 18),
          const SizedBox(width: 8),
          const Text(
            'طلبات الموقع الإلكتروني',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          const Spacer(),
          if (_webOrders.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.red,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '${_webOrders.length}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(Icons.refresh, size: 20),
            onPressed: _loadWebOrders,
            tooltip: 'تحديث',
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.inbox_outlined, size: 48, color: Colors.grey[400]),
          const SizedBox(height: 12),
          Text(
            'لا توجد طلبات جديدة',
            style: TextStyle(fontSize: 16, color: Colors.grey[500]),
          ),
          const SizedBox(height: 8),
          Text(
            'في انتظار الطلبات الجديدة...',
            style: TextStyle(fontSize: 12, color: Colors.grey[400]),
          ),
          const SizedBox(height: 16),
          TextButton.icon(
            onPressed: _loadWebOrders,
            icon: const Icon(Icons.refresh, size: 16),
            label: const Text('تحديث الآن'),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderCard(WebOrder order) {
    final isPending = order.isPending;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isPending
                ? Colors.orange.withAlpha(76)
                : Colors.green.withAlpha(76),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Header: order number + type + total ──
              Row(
                children: [
                  const Icon(
                    Icons.shopping_cart,
                    size: 16,
                    color: Colors.orange,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'طلب جديد #${order.orderNumber.split('-').last}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: order.orderType == 'DELIVERY'
                          ? Colors.blue.withAlpha(26)
                          : Colors.green.withAlpha(26),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      order.orderType == 'DELIVERY' ? 'توصيل' : 'استلام',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: order.orderType == 'DELIVERY'
                            ? Colors.blue
                            : Colors.green,
                      ),
                    ),
                  ),
                ],
              ),
              const Divider(height: 16),

              // ── Customer info ──
              Row(
                children: [
                  const Icon(Icons.person, size: 14, color: Colors.blue),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            order.customerName,
                            style: const TextStyle(fontSize: 13),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (_newCustomerOrderIds.contains(order.id)) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.red.withAlpha(26),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: Colors.red.withAlpha(77),
                              ),
                            ),
                            child: const Text(
                              'عميل جديد',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: Colors.red,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (order.customerPhone.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Icon(Icons.phone, size: 14, color: Colors.grey[400]),
                    const SizedBox(width: 4),
                    Text(
                      order.customerPhone,
                      style: TextStyle(fontSize: 12, color: Colors.grey[700]),
                    ),
                  ],
                ],
              ),
              if (order.deliveryAddress != null &&
                  order.deliveryAddress!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Icon(Icons.location_on, size: 14, color: Colors.red),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        order.deliveryAddress!,
                        style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                      ),
                    ),
                  ],
                ),
              ],
              if (order.notes != null && order.notes!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Icon(Icons.notes, size: 14, color: Colors.orange),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        'ملاحظات: ${order.notes!}',
                        style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                      ),
                    ),
                  ],
                ),
              ],

              // ── Products list ──
              if (order.items.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.grey.withAlpha(15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'المنتجات:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Colors.grey[700],
                        ),
                      ),
                      const SizedBox(height: 4),
                      ...order.items.map(
                        (item) => Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('• ', style: TextStyle(fontSize: 13)),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            item.productName,
                                            style: const TextStyle(
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          '${item.totalPrice.toStringAsFixed(0)} ج.م',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ],
                                    ),
                                    Row(
                                      children: [
                                        Text(
                                          'الكمية: ${item.quantity}',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: Colors.grey[500],
                                          ),
                                        ),
                                        if (item.sizeName != null &&
                                            item.sizeName!.isNotEmpty) ...[
                                          const SizedBox(width: 8),
                                          Text(
                                            'الحجم: ${item.sizeName}',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.grey[500],
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    if (item.extras.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 2),
                                        child: Wrap(
                                          spacing: 4,
                                          runSpacing: 2,
                                          children: item.extras
                                              .map(
                                                (e) => Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 4,
                                                        vertical: 1,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: Colors.amber
                                                        .withAlpha(20),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          4,
                                                        ),
                                                  ),
                                                  child: Text(
                                                    '+ ${e.extraName}'
                                                    '${e.quantity > 1 ? ' ×${e.quantity}' : ''}'
                                                    ' ${e.totalPrice.toStringAsFixed(0)} ج.م',
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      color: Colors.brown[600],
                                                    ),
                                                  ),
                                                ),
                                              )
                                              .toList(),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              // ── Price summary ──
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.green.withAlpha(10),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'المجموع الفرعي:',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey[600],
                          ),
                        ),
                        Text(
                          '${order.subtotal.toStringAsFixed(0)} ج.م',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey[600],
                          ),
                        ),
                      ],
                    ),
                    if (order.deliveryFee > 0) ...[
                      const SizedBox(height: 2),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'رسوم التوصيل:',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey[600],
                            ),
                          ),
                          Text(
                            '${order.deliveryFee.toStringAsFixed(0)} ج.م',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey[600],
                            ),
                          ),
                        ],
                      ),
                    ],
                    const Divider(height: 10, thickness: 1),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'الإجمالي:',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        Text(
                          '${order.total.toStringAsFixed(0)} ج.م',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                            color: Colors.green,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // ── Accept / Reject buttons ──
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (isPending) ...[
                    OutlinedButton.icon(
                      onPressed: () => _rejectOrder(order),
                      icon: const Icon(Icons.close, size: 16),
                      label: const Text('رفض', style: TextStyle(fontSize: 12)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.red,
                        side: const BorderSide(color: Colors.red),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: () => _acceptOrder(order),
                      icon: const Icon(Icons.check, size: 16),
                      label: const Text('قبول', style: TextStyle(fontSize: 12)),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.green,
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RejectReasonDialog extends StatefulWidget {
  @override
  State<_RejectReasonDialog> createState() => _RejectReasonDialogState();
}

class _RejectReasonDialogState extends State<_RejectReasonDialog> {
  static const _predefined = [
    'المنتج غير متوفر',
    'الفرع مغلق',
    'منطقة التوصيل خارج الخدمة',
    'سبب آخر',
  ];

  String? _selected;
  final _otherController = TextEditingController();

  @override
  void dispose() {
    _otherController.dispose();
    super.dispose();
  }

  String? get _resolvedReason {
    if (_selected == null) return null;
    if (_selected == 'سبب آخر') {
      final text = _otherController.text.trim();
      return text.isEmpty ? null : text;
    }
    return _selected;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('سبب الرفض', textAlign: TextAlign.right),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RadioGroup<String>(
            groupValue: _selected,
            onChanged: (v) => setState(() => _selected = v),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: _predefined
                  .map(
                    (reason) => RadioListTile<String>(
                      value: reason,
                      title: Text(reason, textAlign: TextAlign.right),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                    ),
                  )
                  .toList(),
            ),
          ),
          if (_selected == 'سبب آخر') ...[
            const SizedBox(height: 8),
            TextField(
              controller: _otherController,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'اكتب السبب...',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              maxLines: 2,
              onChanged: (_) => setState(() {}),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, null),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed: _resolvedReason != null
              ? () => Navigator.pop(context, _resolvedReason)
              : null,
          style: FilledButton.styleFrom(backgroundColor: Colors.red),
          child: const Text('تأكيد الرفض'),
        ),
      ],
    );
  }
}

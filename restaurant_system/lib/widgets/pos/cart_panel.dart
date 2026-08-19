import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import 'package:quickserve_shared/models/models.dart';
import 'package:quickserve_shared/providers/auth_provider.dart';
import 'package:quickserve_shared/providers/cart_provider.dart';
import 'package:quickserve_shared/providers/global_extras_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/widgets/cart/unified_cart.dart';
import 'package:restaurant_system/providers/pos_provider.dart';
import 'package:restaurant_system/providers/shift_provider.dart';
import 'package:restaurant_system/providers/branch_provider.dart';
import 'package:restaurant_system/services/local_database.dart';
import 'package:restaurant_system/services/print_service.dart';
import 'package:restaurant_system/services/shift_service.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'package:restaurant_system/services/local_auth_service.dart';
import 'package:quickserve_shared/utils/log.dart';

class CartPanel extends StatefulWidget {
  const CartPanel({super.key});

  @override
  State<CartPanel> createState() => _CartPanelState();
}

class _CartPanelState extends State<CartPanel> {
  bool _isSubmitting = false;

  Future<Customer?> _searchCustomer(String phone) async {
    // Capture services before any async gap
    final auth = context.read<AuthProvider>();
    final api = context.read<RestaurantApiService>();
    final branchProvider = context.read<BranchProvider>();
    // Resolve the same way the write path does. Customer rows are saved under
    // LocalDatabase.ensureOrderRestaurantId(), which reads the restaurant
    // table, while this lookup used BranchProvider.restaurantId — and
    // LocalAuthService can set that to the branch id instead. When the two
    // disagreed the customer was written under one key and searched under
    // another, so the lookup found nothing, fell through to reconstructing the
    // customer from order history, and offered a single address with no area.
    final fallbackId =
        branchProvider.restaurantId ?? auth.currentUser?.restaurantId ?? '';
    final restaurantId = await LocalDatabase.ensureOrderRestaurantId(
      branchProvider.branchId ?? fallbackId,
    );

    // Helper: load address rows from local DB and map to camelCase JSON list
    Future<List<Map<String, dynamic>>> loadLocalAddresses(
      String customerId,
    ) async {
      if (customerId.isEmpty) return [];
      try {
        final rows = await OfflineDatabaseService.getCustomerAddresses(
          customerId,
        );
        return rows
            .map(
              (a) => <String, dynamic>{
                'id': a['id'],
                'customerId': a['customer_id'],
                'areaId': a['area_id'],
                'address': a['address'] ?? '',
                'building': a['building'],
                'floor': a['floor'],
                'apartment': a['apartment'],
                'label': a['label'],
                'landmark': a['landmark'],
                'isDefault': (a['is_default'] as int?) == 1,
              },
            )
            .toList();
      } catch (_) {
        return [];
      }
    }

    // 1. Local SQLite first — works offline immediately.
    //    If the customer is found but has no cached addresses, save them as a
    //    fallback and fall through to the API call so addresses are fetched and
    //    cached on the spot (the initial bulk sync typically omits address data).
    Customer? localCustomer;
    if (restaurantId.isNotEmpty) {
      try {
        final row = await OfflineDatabaseService.getCustomer(
          restaurantId,
          phone,
        );
        if (row != null) {
          final customerId = row['id'] as String? ?? '';
          final addresses = await loadLocalAddresses(customerId);
          // Count the orders this device holds rather than trusting the
          // stored column: total_orders is only written from a server
          // response, so it stays at whatever the last sync said — commonly
          // zero — no matter how many times the customer orders at the till.
          final stats =
              await OfflineDatabaseService.getCustomerOrderStats(phone);
          final storedOrders = (row['total_orders'] as num?)?.toInt() ?? 0;
          final storedSpent = (row['total_spent'] as num?)?.toDouble() ?? 0.0;
          final countedOrders = (stats['orders'] ?? 0).toInt();
          final countedSpent = (stats['spent'] ?? 0).toDouble();
          final base = Customer.fromJson({
            'id': customerId,
            'phone': row['phone'] ?? phone,
            'name': row['name'],
            // Whichever is larger: the device may hold orders the server has
            // not seen yet, and the server may hold history this device never
            // synced. Neither source alone is complete.
            'totalOrders':
                countedOrders > storedOrders ? countedOrders : storedOrders,
            'totalSpent':
                countedSpent > storedSpent ? countedSpent : storedSpent,
            'firstOrderAt': row['first_order_at'],
            'lastOrderAt': row['last_order_at'],
            'addresses': addresses,
          });
          // Addresses already cached — return immediately, no network needed
          if (addresses.isNotEmpty) return base;
          // No addresses yet — keep as offline fallback and fall through to API
          localCustomer = base;
        }
      } catch (e) {
        Log.e('CartPanel', '⚠️ CartPanel: local customer search error: $e');
      }
    }

    // 2. Fallback: extract customer info from locally-cached order history
    //    Runs when customer isn't in the customer table, OR when found but
    //    has no addresses (creates a synthetic address from delivery_address).
    try {
      final orderRow = await OfflineDatabaseService.getCustomerFromOrders(
        restaurantId,
        phone,
      );
      if (orderRow != null) {
        if (localCustomer == null &&
            (orderRow['customer_name'] as String?)?.isNotEmpty == true) {
          final customerId = orderRow['customer_id'] as String? ?? '';
          final addresses = await loadLocalAddresses(customerId);
          // Counted here too. This branch runs for a customer who exists only
          // in the order history and has no row in the customer table — the
          // ordinary case for someone served at the till — and it used to omit
          // the totals entirely, so the model fell back to its zero defaults
          // and a returning customer always read "0 orders".
          final orderStats =
              await OfflineDatabaseService.getCustomerOrderStats(phone);
          final base = Customer.fromJson({
            'id': customerId,
            'phone': phone,
            'name': orderRow['customer_name'],
            'totalOrders': (orderStats['orders'] ?? 0).toInt(),
            'totalSpent': (orderStats['spent'] ?? 0).toDouble(),
            'addresses': addresses,
          });
          if (addresses.isNotEmpty) return base;
          localCustomer = base;
        }
        // If we have a local customer but no addresses, try to synthesize one
        // from the most recent delivery order's delivery_address field.
        if (localCustomer != null && localCustomer.addresses.isEmpty) {
          // Every address this customer has ordered to, not just the newest,
          // and each carrying the area it was delivered to. Taking only the
          // last order meant a regular with several addresses was offered one,
          // and dropping the area left the cart with no delivery zone — the
          // sale was then refused with "يرجى اختيار منطقة التوصيل".
          final history =
              await OfflineDatabaseService.getCustomerAddressesFromOrders(
            phone,
          );
          if (history.isNotEmpty) {
            localCustomer = Customer(
              id: localCustomer.id,
              phone: localCustomer.phone,
              name: localCustomer.name,
              totalOrders: localCustomer.totalOrders,
              totalSpent: localCustomer.totalSpent,
              addresses: [
                for (var i = 0; i < history.length; i++)
                  CustomerAddress(
                    id: 'synth_${localCustomer.id}_$i',
                    customerId: localCustomer.id,
                    address: history[i]['address'] as String? ?? '',
                    areaId: history[i]['area_id'] as String?,
                    // Most recently used is offered first.
                    isDefault: i == 0,
                  ),
              ],
            );
          }
        }
      }
    } catch (e) {
      Log.w('CartPanel', '_searchCustomer failed', e);
    }

    // 3. API (online) — fetches full customer with addresses and caches them.
    //    Runs both when no local record exists AND when a local record was found
    //    but had no addresses (e.g. first delivery order after initial sync).
    try {
      final withAddr = await api.getCustomerWithAddress(phone);
      if (withAddr != null) {
        // Same reconciliation as the local branch: orders taken at this till
        // and not yet synced would otherwise vanish from the count the moment
        // the server answers.
        final apiStats =
            await OfflineDatabaseService.getCustomerOrderStats(phone);
        final apiCounted = (apiStats['orders'] ?? 0).toInt();
        final apiCountedSpent = (apiStats['spent'] ?? 0).toDouble();
        final customer = Customer(
          id: withAddr.id,
          phone: withAddr.phone,
          name: withAddr.name,
          totalOrders: apiCounted > withAddr.totalOrders
              ? apiCounted
              : withAddr.totalOrders,
          totalSpent: apiCountedSpent > withAddr.totalSpent
              ? apiCountedSpent
              : withAddr.totalSpent,
          addresses: withAddr.allAddresses,
        );
        if (restaurantId.isNotEmpty) {
          OfflineDatabaseService.saveCustomer(
            customer.toJson(),
            restaurantId,
          ).catchError((_) {});
        }
        return customer;
      }
    } catch (e) {
      Log.w('CartPanel', '_searchCustomer failed', e);
    }

    // API unreachable (offline) — return local record so name at least pre-fills
    return localCustomer;
  }

  String? _getAreaName(String areaId) {
    try {
      final areas = context.read<PosProvider>().areas;
      return areas.firstWhere((a) => a.id == areaId).nameAr;
    } catch (_) {
      return null;
    }
  }

  void _showNoShiftWarning() {
    showDialog<void>(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('لا يوجد شيفت نشط', textAlign: TextAlign.right),
          content: const Text(
            'يجب بدء الشيفت أولاً قبل إنشاء أي طلب.\nاضغط على "شيفت" في الأعلى.',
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
  }

  Future<void> _confirmOrder(Map<String, dynamic> payload) async {
    if (!context.read<ShiftProvider>().isShiftActive) {
      _showNoShiftWarning();
      return;
    }
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);

    try {
      final api = context.read<RestaurantApiService>();
      final auth = context.read<AuthProvider>();
      final cart = context.read<CartProvider>();
      final printService = context.read<PrintService>();
      final posProvider = context.read<PosProvider>();
      // Fall back to LocalAuthService when offline (AuthProvider.currentUser is null)
      final offlineUser = LocalAuthService.currentUser;
      final userId = auth.currentUser?.id ?? offlineUser?.id ?? '';
      final cashierName = auth.currentUser?.name ?? offlineUser?.name;
      // Use BranchProvider as the canonical branchId source — matches what the
      // all_orders_screen and admin orders screen query by. Falls back to auth
      // user fields only if BranchProvider isn't seeded yet.
      final branchId =
          context.read<BranchProvider>().currentBranchId ??
          auth.currentUser?.branchId ??
          auth.currentUser?.restaurantId ??
          offlineUser?.restaurantId ??
          '';

      // Actual restaurant UUID for customer table operations.
      // Use resolveRestaurantId() (reads the restaurant table) — this always matches
      // what LocalDataService.getCustomers queries. BranchProvider.restaurantId can be
      // set to branchId by LocalAuthService, causing a mismatch; resolving directly
      // from the restaurant table avoids that.
      final customerRestaurantId = await LocalDatabase.ensureOrderRestaurantId(
        branchId,
      );

      // التقاط بيانات العميل قبل مسح السلة
      final customerPhone = cart.customerPhone;
      final customerName = cart.customerName;
      final hasCustomer = cart.customer != null;

      // Phone = unique key: resolve the SAVED name from local DB.
      // If the phone is already registered locally, use the saved name
      // and ignore whatever the cashier typed.
      final String resolvedCustomerName;
      if (customerPhone.isNotEmpty && customerRestaurantId.isNotEmpty) {
        final saved = await _getSavedCustomerName(
          customerPhone,
          customerRestaurantId,
        );
        resolvedCustomerName = saved ?? customerName;
        if (saved != null && saved != customerName) {
          Log.d(
            'CartPanel',
            'CartPanel: ignored typed name "$customerName", '
                'using saved name "$saved" for phone $customerPhone',
          );
        }
      } else {
        resolvedCustomerName = customerName;
      }

      final orderType = (payload['type'] as String? ?? '').toUpperCase();
      // Every pickup order is completed and paid at confirmation time,
      // regardless of whether it originated as PICKUP_UNPAID.
      final bool localIsPaid = orderType.startsWith('PICKUP');
      // ACCEPTED = active unpaid order visible in UnpaidOrdersScreen.
      // COMPLETED = paid immediately (customer present pickup).
      final String localStatus = localIsPaid ? 'COMPLETED' : 'ACCEPTED';

      // ── رقم الطلب المحلي: يُنشأ فوراً حتى بدون اتصال ────────
      final activeShift = await ShiftService.getActiveShift(
        branchId.isNotEmpty ? branchId : 'default',
      );
      final activeShiftId = activeShift?['id'] as String?;
      var localOrderNumber = '';

      // Stable UUID used as both the local DB primary key and as offlineId sent
      // to the server. SyncService._mergeOrders matches by offlineId first, so
      // when the server echoes the order back during a pull, it finds this row
      // and skips the insert — preventing the duplicate-order bug.
      final localOrderId = const Uuid().v4();

      final orderData = <String, dynamic>{
        ...payload,
        'id': localOrderId,
        'offlineId': localOrderId,
        'createdById': userId,
        if (customerRestaurantId.isNotEmpty)
          'restaurantId': customerRestaurantId,
        if (branchId.isNotEmpty) 'branchId': branchId,
      };
      if (activeShiftId != null) {
        orderData['shiftId'] = activeShiftId;
      }

      // Override customerName with the resolved saved name so the order
      // always stores the original name, not what the cashier typed.
      orderData['customerName'] = resolvedCustomerName;

      // ── الخطوة 1: حفظ محلي فوري (أقل من 100ms) ───────────────
      final orderToSave = <String, dynamic>{
        ...orderData,
        'status': localStatus,
        'isPaid': localIsPaid,
        'source': 'POS',
        'isSynced': false,
        'lastModified': DateTime.now().millisecondsSinceEpoch,
      };
      late final String localId;
      if (activeShiftId != null) {
        final saved = await LocalDatabase.saveOrderWithNextShiftNumber(
          shiftId: activeShiftId,
          orderData: orderToSave,
          isWeb: false,
          enqueueForSync: true,
        );
        localId = saved.id;
        localOrderNumber = saved.number;
      } else {
        localOrderNumber = await ShiftService.getNextOrderNumber(
          branchId.isNotEmpty ? branchId : 'default',
        );
        orderToSave['orderNumber'] = localOrderNumber;
        orderToSave['simpleOrderNumber'] = localOrderNumber;
        localId = await LocalDatabase.saveOrderAndEnqueue(orderToSave);
      }
      orderData['orderNumber'] = localOrderNumber;
      orderData['simpleOrderNumber'] = localOrderNumber;

      if (!mounted) return;

      // ── حفظ عنوان التوصيل كعنوان عميل للاستخدام دون اتصال ─────
      if (customerPhone.isNotEmpty && customerRestaurantId.isNotEmpty) {
        final deliveryAddress = orderData['deliveryAddress'] as String? ?? '';
        final areaId = orderData['areaId'] as String? ?? '';
        if (deliveryAddress.isNotEmpty) {
          _saveDeliveryAddressAsCustomerAddress(
            customerPhone: customerPhone,
            customerName: resolvedCustomerName,
            deliveryAddress: deliveryAddress,
            areaId: areaId,
            restaurantId: customerRestaurantId,
            api: api,
            hasCustomer: hasCustomer,
          );
        }
      }

      // ── إشعار فوري لصفحة الطلبات غير المدفوعة ────────────────
      // يجعل الطلب يظهر فوراً بدون انتظار 5 ثواني للـ poll timer
      if (!localIsPaid) posProvider.notifyLocalOrderCreated();

      // ── الخطوة 2: طباعة المطبخ فوراً من البيانات المحلية ──────
      // تطبع حتى في وضع عدم الاتصال — لا حاجة لانتظار السيرفر
      _printKitchenFromLocal(
        printService: printService,
        orderData: orderData,
        localId: localId,
        cashierName: cashierName,
      ).catchError((e) {
        Log.w('CartPanel', '⚠️ خطأ طباعة المطبخ المحلي: $e');
      });

      // Print the customer receipt together with the kitchen receipt exactly
      // once, at order confirmation. Later payment/driver actions do not print.
      _printCustomerFromLocal(
        printService: printService,
        orderData: orderData,
        localId: localId,
        localOrderNumber: localOrderNumber,
        cashierName: cashierName,
        openCashDrawer: localIsPaid,
      ).catchError((e) {
        Log.w('CartPanel', '⚠️ خطأ طباعة إيصال العميل: $e');
      });

      // مسح السلة فوراً
      cart.clearCart();

      // ── الخطوة 3: إرسال للسيرفر ──────────────────────────────
      if (localIsPaid) {
        _syncOrderToServer(
          api: api,
          orderData: orderData,
          localId: localId,
          localSimpleOrderNumber: localOrderNumber,
          customerPhone: customerPhone,
          customerName: resolvedCustomerName,
          hasCustomer: hasCustomer,
          restaurantId: customerRestaurantId,
        );
      } else {
        // Save new customer record for offline lookup (best-effort).
        // Phone = unique key: only pass name for genuinely new customers.
        if (customerPhone.isNotEmpty &&
            !hasCustomer &&
            customerRestaurantId.isNotEmpty) {
          final savedName = await _getSavedCustomerName(
            customerPhone,
            customerRestaurantId,
          );
          final nameToSend =
              savedName ?? (customerName.isNotEmpty ? customerName : null);
          final deliveryAddress = orderData['deliveryAddress'] as String? ?? '';
          final areaId = orderData['areaId'] as String? ?? '';
          final addressPayload = deliveryAddress.isNotEmpty
              ? <String, dynamic>{
                  'address': deliveryAddress,
                  if (areaId.isNotEmpty) 'areaId': areaId,
                }
              : null;
          if (nameToSend != null) {
            api
                .findOrCreateCustomer(
                  customerPhone,
                  name: nameToSend,
                  address: addressPayload,
                )
                .then((customer) {
                  OfflineDatabaseService.saveCustomer(
                    customer.toJson(),
                    customerRestaurantId,
                  ).catchError((_) {});
                })
                .catchError((_) {});
          } else {
            api
                .findOrCreateCustomer(customerPhone, address: addressPayload)
                .then((customer) {
                  OfflineDatabaseService.saveCustomer(
                    customer.toJson(),
                    customerRestaurantId,
                  ).catchError((_) {});
                })
                .catchError((_) {});
          }
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('خطأ: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  /// طباعة إيصال المطبخ فوراً من البيانات المحلية (قبل تأكيد السيرفر).
  Future<void> _printKitchenFromLocal({
    required PrintService printService,
    required Map<String, dynamic> orderData,
    required String localId,
    String? cashierName,
  }) async {
    final rawItems = orderData['items'] as List? ?? [];
    final items = rawItems.map<OrderItem>((item) {
      final rawExtras = (item['extras'] as List?) ?? [];
      final extras = rawExtras
          .map<OrderItemExtra>(
            (e) => OrderItemExtra(
              id: '',
              extraId: e['extraId'] as String? ?? '',
              extraName: e['extraName'] as String? ?? '',
              quantity: (e['quantity'] as num?)?.toInt() ?? 1,
              unitPrice: (e['unitPrice'] as num?)?.toDouble() ?? 0,
              totalPrice: (e['totalPrice'] as num?)?.toDouble() ?? 0,
            ),
          )
          .toList();
      return OrderItem(
        id: item['productId'] as String? ?? '',
        productId: item['productId'] as String? ?? '',
        productName: item['productName'] as String? ?? '',
        sizeId: item['sizeId'] as String?,
        sizeName: item['sizeName'] as String?,
        sizePrice: (item['sizePrice'] as num?)?.toDouble() ?? 0,
        quantity: (item['quantity'] as num?)?.toInt() ?? 1,
        unitPrice: (item['unitPrice'] as num?)?.toDouble() ?? 0,
        totalPrice: (item['totalPrice'] as num?)?.toDouble() ?? 0,
        notes: item['notes'] as String?,
        weightGrams: (item['weightGrams'] as num?)?.toDouble(),
        extras: extras,
      );
    }).toList();

    final now = DateTime.now();
    final syntheticOrder = Order(
      id: localId,
      orderNumber: orderData['orderNumber'] as String? ?? localId,
      simpleOrderNumber:
          orderData['simpleOrderNumber'] as String? ??
          orderData['orderNumber'] as String? ??
          localId,
      cashierName: cashierName,
      type: orderData['type'] as String? ?? 'PICKUP',
      status: 'PENDING',
      customerId: '',
      customerPhone: orderData['customerPhone'] as String? ?? '',
      customerName: orderData['customerName'] as String?,
      tableNumber: orderData['tableNumber'] as String?,
      subtotal: (orderData['subtotal'] as num?)?.toDouble() ?? 0,
      total: (orderData['total'] as num?)?.toDouble() ?? 0,
      items: items,
      createdAt: now,
      updatedAt: now,
    );

    await printService.printKitchenReceiptFromOrder(syntheticOrder);
  }

  /// طباعة إيصال العميل (Pickup Invoice) فوراً من البيانات المحلية.
  /// تُستدعى فقط عندما يكون العميل متواجداً (PICKUP / PICKUP_PAID).
  Future<void> _printCustomerFromLocal({
    required PrintService printService,
    required Map<String, dynamic> orderData,
    required String localId,
    required String localOrderNumber,
    String? cashierName,
    bool openCashDrawer = false,
  }) async {
    final rawItems = orderData['items'] as List? ?? [];
    final items = rawItems.map<OrderItem>((item) {
      final rawExtras = (item['extras'] as List?) ?? [];
      final extras = rawExtras
          .map<OrderItemExtra>(
            (e) => OrderItemExtra(
              id: '',
              extraId: e['extraId'] as String? ?? '',
              extraName: e['extraName'] as String? ?? '',
              quantity: (e['quantity'] as num?)?.toInt() ?? 1,
              unitPrice: (e['unitPrice'] as num?)?.toDouble() ?? 0,
              totalPrice: (e['totalPrice'] as num?)?.toDouble() ?? 0,
            ),
          )
          .toList();
      return OrderItem(
        id: item['productId'] as String? ?? '',
        productId: item['productId'] as String? ?? '',
        productName: item['productName'] as String? ?? '',
        sizeId: item['sizeId'] as String?,
        sizeName: item['sizeName'] as String?,
        sizePrice: (item['sizePrice'] as num?)?.toDouble() ?? 0,
        quantity: (item['quantity'] as num?)?.toInt() ?? 1,
        unitPrice: (item['unitPrice'] as num?)?.toDouble() ?? 0,
        totalPrice: (item['totalPrice'] as num?)?.toDouble() ?? 0,
        notes: item['notes'] as String?,
        weightGrams: (item['weightGrams'] as num?)?.toDouble(),
        extras: extras,
      );
    }).toList();

    final now = DateTime.now();
    final syntheticOrder = Order(
      id: localId,
      orderNumber: localOrderNumber,
      simpleOrderNumber: localOrderNumber,
      cashierName: cashierName,
      type: orderData['type'] as String? ?? 'PICKUP',
      status: 'COMPLETED',
      customerId: '',
      customerPhone: orderData['customerPhone'] as String? ?? '',
      customerName: orderData['customerName'] as String?,
      tableNumber: orderData['tableNumber'] as String?,
      subtotal: (orderData['subtotal'] as num?)?.toDouble() ?? 0,
      total: (orderData['total'] as num?)?.toDouble() ?? 0,
      items: items,
      createdAt: now,
      updatedAt: now,
    );

    await printService.printPickupInvoice(syntheticOrder);
    if (openCashDrawer) {
      await printService.openCashDrawer();
    }
  }

  /// Saves the delivery address from an order as a customer address record
  /// so it can be loaded from local DB on subsequent offline lookups,
  /// AND syncs it to the server via find-or-create (dedup by address text).
  Future<void> _saveDeliveryAddressAsCustomerAddress({
    required String customerPhone,
    required String customerName,
    required String deliveryAddress,
    required String areaId,
    required String restaurantId,
    RestaurantApiService? api,
    bool hasCustomer = false,
  }) async {
    try {
      var customerId = '';
      final existing = await OfflineDatabaseService.getCustomer(
        restaurantId,
        customerPhone,
      );
      if (existing != null) {
        customerId = existing['id'] as String? ?? '';
      } else {
        customerId = const Uuid().v4();
        await OfflineDatabaseService.saveCustomer({
          'id': customerId,
          'phone': customerPhone,
          'name': customerName,
        }, restaurantId);
      }
      if (customerId.isEmpty) return;
      // Reuse the row when this customer has ordered to this address before.
      // A fresh timestamped id every time meant the same street produced a new
      // row per order, so the address list grew a duplicate on every visit.
      final saved =
          await OfflineDatabaseService.getCustomerAddresses(customerId);
      final match = saved.where(
        (a) => (a['address'] as String? ?? '').trim() == deliveryAddress.trim(),
      );
      final existingAddr = match.isNotEmpty ? match.first : null;
      final addrId = existingAddr != null
          ? existingAddr['id'] as String
          : 'del_${customerId}_${DateTime.now().millisecondsSinceEpoch}';
      // Re-saving a known address must not disturb which one is the default;
      // computing the flag fresh cleared it from the row that already held it.
      final isDefault = existingAddr != null
          ? (existingAddr['is_default'] as int? ?? 0) == 1
          : saved.isEmpty;
      await OfflineDatabaseService.saveCustomerAddress({
        'id': addrId,
        'customerId': customerId,
        'customer_id': customerId,
        'address': deliveryAddress,
        'areaId': areaId,
        'area_id': areaId,
        // Only the first address on file is the default. Marking every one
        // default left the flag meaningless and the star on all of them.
        'isDefault': isDefault,
        'is_default': isDefault ? 1 : 0,
      });

      // Sync address to server (best-effort) — dedup is handled on the server
      if (api != null && !hasCustomer && customerPhone.isNotEmpty) {
        final savedName = await _getSavedCustomerName(
          customerPhone,
          restaurantId,
        );
        final nameToSend =
            savedName ?? (customerName.isNotEmpty ? customerName : null);
        final addressPayload = <String, dynamic>{
          'address': deliveryAddress,
          if (areaId.isNotEmpty) 'areaId': areaId,
        };
        api
            .findOrCreateCustomer(
              customerPhone,
              name: nameToSend,
              address: addressPayload,
            )
            .then((customer) {
              OfflineDatabaseService.saveCustomer(
                customer.toJson(),
                restaurantId,
              ).catchError((_) {});
            })
            .catchError((_) {});
      }
    } catch (e) {
      Log.e('CartPanel', '⚠️ CartPanel: failed to save delivery address: $e');
    }
  }

  /// Looks up an existing customer by phone in the local DB and returns the
  /// saved name. Returns null if the phone is not registered yet.
  Future<String?> _getSavedCustomerName(
    String phone,
    String restaurantId,
  ) async {
    if (phone.isEmpty || restaurantId.isEmpty) return null;
    try {
      final row = await OfflineDatabaseService.getCustomer(restaurantId, phone);
      if (row != null) {
        return row['name'] as String?;
      }
    } catch (e) {
      Log.w('CartPanel', '_getSavedCustomerName failed', e);
    }
    return null;
  }

  /// إرسال الطلب للسيرفر في الخلفية بدون إيقاف الواجهة.
  Future<void> _syncOrderToServer({
    required RestaurantApiService api,
    required Map<String, dynamic> orderData,
    required String localId,
    required String localSimpleOrderNumber,
    required String customerPhone,
    required String customerName,
    required bool hasCustomer,
    required String restaurantId,
  }) async {
    try {
      final order = await api
          .createOrder(orderData)
          .timeout(const Duration(seconds: 10));

      if (order != null) {
        // المزامنة نجحت — تحديث السجل المحلي
        await OfflineDatabaseService.markOrderAsSynced(localId);
        await LocalDatabase.markSyncedByEntityId(
          'orders',
          localId,
          serverId: order.id,
        );

        // حفظ بيانات العميل إن لم يكن موجوداً + تخزين محلي للبحث offline
        // Phone = unique key: use saved name from DB, ignore typed name.
        if (customerPhone.isNotEmpty &&
            !hasCustomer &&
            restaurantId.isNotEmpty) {
          final savedName = await _getSavedCustomerName(
            customerPhone,
            restaurantId,
          );
          final nameToSend =
              savedName ?? (customerName.isNotEmpty ? customerName : null);
          final deliveryAddress = orderData['deliveryAddress'] as String? ?? '';
          final areaId = orderData['areaId'] as String? ?? '';
          final addressPayload = deliveryAddress.isNotEmpty
              ? <String, dynamic>{
                  'address': deliveryAddress,
                  if (areaId.isNotEmpty) 'areaId': areaId,
                }
              : null;
          if (nameToSend != null) {
            api
                .findOrCreateCustomer(
                  customerPhone,
                  name: nameToSend,
                  address: addressPayload,
                )
                .then((customer) {
                  OfflineDatabaseService.saveCustomer(
                    customer.toJson(),
                    restaurantId,
                  ).catchError((_) {});
                })
                .catchError((_) {});
          } else {
            api
                .findOrCreateCustomer(customerPhone, address: addressPayload)
                .then((customer) {
                  OfflineDatabaseService.saveCustomer(
                    customer.toJson(),
                    restaurantId,
                  ).catchError((_) {});
                })
                .catchError((_) {});
          }
        }

        // لا طباعة هنا — إيصال العميل طُبع مسبقاً محلياً في _printCustomerFromLocal
      } else {
        // السيرفر رفض الطلب — الطلب محفوظ محلياً بالفعل
        Log.w('CartPanel', '⚠️ السيرفر رفض الطلب — محفوظ محلياً');
      }
    } catch (_) {
      Log.w('CartPanel', '⚠️ لا اتصال — الطلب محفوظ محلياً');
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final restaurantId = auth.currentUser?.restaurantId ?? '';
    final pos = context.watch<PosProvider>();
    final shift = context.watch<ShiftProvider>();
    final areas = pos.areas;
    // Global extras — load on first access (no-op if already loaded).
    final extrasProvider = context.watch<GlobalExtrasProvider>();
    if (!extrasProvider.hasLoadedOnce && !extrasProvider.isLoading) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => extrasProvider.loadExtras(),
      );
    }
    final globalExtras = extrasProvider.extras
        .where((e) => e.isActive)
        .toList();

    return Container(
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: Theme.of(context).dividerColor, width: 1),
        ),
      ),
      child: UnifiedCart(
        restaurantId: restaurantId,
        areas: areas.isEmpty ? null : areas,
        isLoading: _isSubmitting,
        isShiftActive: shift.isShiftActive,
        onConfirmOrder: _confirmOrder,
        onSearchCustomer: _searchCustomer,
        onGetAreaName: _getAreaName,
        onLoadDeliveryAreas: () async {
          await pos.refreshAreas();
          return pos.areas;
        },
        showDineIn: true,
        globalExtras: globalExtras,
      ),
    );
  }
}

// ignore: unused_element
void unawaited(Future<void> future) {}

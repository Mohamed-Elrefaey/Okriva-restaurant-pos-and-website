import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/order_model.dart';
import 'package:quickserve_shared/models/product_model.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/providers/time_settings_provider.dart';
import 'package:quickserve_shared/services/offline_database_service.dart';
import 'package:quickserve_shared/widgets/common/stats_card.dart';
import 'package:quickserve_shared/widgets/branch_aware_scaffold.dart';
import 'package:restaurant_system/main.dart';
import 'package:restaurant_system/providers/branch_provider.dart';
import 'package:restaurant_system/services/local_database.dart';
import 'package:restaurant_system/services/restaurant_api_service.dart';
import 'package:restaurant_system/widgets/charts/sales_chart.dart';
import 'package:restaurant_system/widgets/charts/orders_pie_chart.dart';
import 'package:quickserve_shared/widgets/branch_aware_state.dart';
import 'package:quickserve_shared/utils/log.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with BranchAwareState<DashboardScreen> {
  Timer? _autoRefreshTimer;
  List<Order> _orders = [];
  List<Product> _products = [];
  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _refreshQueued = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadDashboard());
    _autoRefreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) _loadDashboard();
    });
  }

  // "All branches" is a distinct selection even though it carries no branch id,
  // so fold it into the key — otherwise switching to All from the branch that
  // is already current would read as no change.
  @override
  String branchKeyOf(BranchProvider bp) =>
      bp.isAllSelected ? '__all__' : (bp.currentBranchId ?? '');

  @override
  void onBranchChanged(String branchId) => _loadDashboard();

  @override
  void dispose() {
    _autoRefreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadDashboard() async {
    if (_isRefreshing) {
      _refreshQueued = true;
      return;
    }
    _isRefreshing = true;
    try {
      // Products: read from ProductsProvider (in-memory, loaded from server API)
      final productsProvider = context.read<ProductsProvider>();
      final activeProducts = productsProvider.products
          .where((p) => p.isActive)
          .toList();

      // Orders: local primary, server supplementary
      final api = context.read<RestaurantApiService>();
      final db = await OfflineDatabaseService.database;
      final orderRows = await db.query(
        '"order"',
        where: '(deleted IS NULL OR deleted = 0)',
        orderBy: 'created_at ASC',
      );
      final orderIds = orderRows.map((o) => o['id'] as String).toList();
      final itemsByOrderId = await LocalDatabase.getItemsByOrderIds(orderIds);

      final orders = <Order>[];
      for (var orderIndex = 0; orderIndex < orderRows.length; orderIndex++) {
        final raw = orderRows[orderIndex];
        final map = Map<String, dynamic>.from(raw);
        final id = map['id'] as String;
        final items = itemsByOrderId[id];
        if (items != null && items.isNotEmpty) {
          map['items'] = items;
        }
        orders.add(Order.fromJson(map));
        if (orderIndex > 0 && orderIndex % 150 == 0) {
          await Future<void>.delayed(Duration.zero);
        }
      }
      Log.d('DASHBOARD', 'loaded ${orders.length} orders from local DB');

      // Supplement with server orders (dedup by id)
      try {
        final serverOrders = await api.getOrders();
        Log.d('DASHBOARD', 'loaded ${serverOrders.length} orders from server');
        final localIds = orders.map((o) => o.id).toSet();
        for (final so in serverOrders) {
          if (!localIds.contains(so.id)) {
            orders.add(so);
          }
        }
      } catch (e) {
        Log.e('DASHBOARD', 'server fetch failed (non-fatal): $e');
      }

      Log.d('DASHBOARD', 'total orders: ${orders.length}');

      if (mounted) {
        setState(() {
          _orders = orders;
          _products = activeProducts;
          _isLoading = false;
        });
      }
    } catch (e) {
      Log.e('Dashboard', 'Dashboard _loadDashboard error: $e');
      if (mounted) setState(() => _isLoading = false);
    } finally {
      _isRefreshing = false;
      if (_refreshQueued && mounted) {
        _refreshQueued = false;
        Future<void>.delayed(const Duration(milliseconds: 250), _loadDashboard);
      }
    }
  }

  List<Order> get _todayOrders => _orders.where((o) {
    final now = TimeHelper.now();
    return o.createdAt.year == now.year &&
        o.createdAt.month == now.month &&
        o.createdAt.day == now.day;
  }).toList();

  double get _todayRevenue => _todayOrders
      .where((o) => o.contributesToRevenue)
      .fold(0.0, (sum, o) => sum + o.total);

  Map<DateTime, double> _computeDailySales(List<Order> orders) {
    final result = <DateTime, double>{};
    final now = TimeHelper.now();
    for (int i = 6; i >= 0; i--) {
      result[DateTime(now.year, now.month, now.day - i)] = 0;
    }
    for (final order in orders) {
      if (!order.contributesToRevenue) continue;
      final day = DateTime(
        order.createdAt.year,
        order.createdAt.month,
        order.createdAt.day,
      );
      if (result.containsKey(day)) {
        result[day] = (result[day] ?? 0) + order.total;
      }
    }
    return result;
  }

  Map<String, int> _computeStatusCounts(List<Order> orders) {
    final result = <String, int>{};
    for (final order in orders) {
      final s = order.status == 'NEW' ? 'PENDING' : order.status;
      result[s] = (result[s] ?? 0) + 1;
    }
    return result;
  }

  List<_TopProduct> _computeTopProducts(List<Order> orders) {
    final map = <String, _TopProduct>{};
    for (final order in orders) {
      if (!order.contributesToRevenue) continue;
      for (final item in order.items) {
        map[item.productId] = _TopProduct(
          name: item.productName,
          revenue: (map[item.productId]?.revenue ?? 0) + item.totalPrice,
        );
      }
    }
    final sorted = map.values.toList()
      ..sort((a, b) => b.revenue.compareTo(a.revenue));
    return sorted.take(5).toList();
  }

  static String _timeAgo(DateTime date) {
    final diff = DateTime.now().difference(date);
    if (diff.inMinutes < 1) return 'الآن';
    if (diff.inMinutes < 60) return 'منذ ${diff.inMinutes} د';
    if (diff.inHours < 24) return 'منذ ${diff.inHours} س';
    return 'منذ ${diff.inDays} ي';
  }

  static String _typeLabel(String type) {
    switch (type) {
      case 'DELIVERY':
        return 'توصيل';
      case 'DINE_IN':
        return 'صالة';
      case 'PICKUP':
        return 'استلام';
      default:
        return type;
    }
  }

  static Color _statusColor(String status) {
    switch (status) {
      case 'NEW':
        return const Color(0xFFF97316);
      case 'PENDING':
        return const Color(0xFFF97316);
      case 'ACCEPTED':
        return const Color(0xFF3B82F6);
      case 'PREPARING':
        return const Color(0xFF8B5CF6);
      case 'READY':
        return const Color(0xFF14B8A6);
      case 'COMPLETED':
        return const Color(0xFF22C55E);
      case 'CANCELLED':
        return const Color(0xFFEF4444);
      default:
        return Colors.grey;
    }
  }

  static String _statusLabel(String status) {
    switch (status) {
      case 'NEW':
        return 'جديد';
      case 'PENDING':
        return 'معلق';
      case 'ACCEPTED':
        return 'مقبول';
      case 'PREPARING':
        return 'تحضير';
      case 'READY':
        return 'جاهز';
      case 'COMPLETED':
        return 'مكتمل';
      case 'CANCELLED':
        return 'ملغي';
      default:
        return status;
    }
  }

  @override
  Widget build(BuildContext context) {
    return BranchAwareScaffold(
      showAllTab: true,
      bodyBuilder: (_) => _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textSecondary = isDark
        ? const Color(0xFF9CA3AF)
        : const Color(0xFF6B7280);

    final todayOrders = _todayOrders;
    final todayRevenue = _todayRevenue;
    final allOrders = _orders;
    final dailySales = _computeDailySales(allOrders);
    final statusCounts = _computeStatusCounts(allOrders);
    final topProducts = _computeTopProducts(allOrders);
    final sorted = allOrders.where((o) => o.contributesToRevenue).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final recentOrders = sorted.take(5).toList();
    final totalOrders = allOrders.length;
    final totalProducts = _products.length;

    return RefreshIndicator(
      onRefresh: _loadDashboard,
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          _buildHeader(isDark),
          const SizedBox(height: 24),
          _buildStatsRow(
            todayRevenue,
            todayOrders.length,
            totalOrders,
            totalProducts,
            isDark,
          ),
          const SizedBox(height: 24),
          _buildChartsRow(
            dailySales,
            statusCounts,
            totalOrders,
            _isLoading,
            isDark,
          ),
          const SizedBox(height: 24),
          _buildBottomRow(topProducts, recentOrders, textSecondary, isDark),
        ],
      ),
    );
  }

  Widget _buildHeader(bool isDark) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF4F46E5), Color(0xFF7C3AED)],
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Icon(Icons.dashboard, color: Colors.white, size: 24),
        ),
        const SizedBox(width: 16),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'لوحة التحكم',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : const Color(0xFF111827),
              ),
            ),
            Text(
              'نظرة عامة على أداء المطعم',
              style: TextStyle(
                fontSize: 14,
                color: isDark
                    ? const Color(0xFF9CA3AF)
                    : const Color(0xFF6B7280),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildStatsRow(
    double rev,
    int todayCount,
    int total,
    int products,
    bool isDark,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cards = [
          StatsCard(
            title: 'إجمالي الإيرادات',
            value: '${rev.toStringAsFixed(0)} ج.م',
            icon: Icons.account_balance_wallet,
            color: const Color(0xFF10B981),
            trend: '+12%',
            isPositive: true,
            comparisonText: 'مقارنة بالأمس',
          ),
          StatsCard(
            title: 'طلبات اليوم',
            value: todayCount.toString(),
            icon: Icons.receipt_long,
            color: const Color(0xFF4F46E5),
            trend: '+8%',
            isPositive: true,
            comparisonText: 'مقارنة بالأمس',
          ),
          StatsCard(
            title: 'إجمالي الطلبات',
            value: total.toString(),
            icon: Icons.pending_actions,
            color: const Color(0xFFF97316),
            trend: 'الكل',
            isPositive: true,
            comparisonText: 'منذ البدء',
          ),
          StatsCard(
            title: 'المنتجات',
            value: products.toString(),
            icon: Icons.restaurant_menu,
            color: const Color(0xFF7C3AED),
            trend: '+5',
            isPositive: true,
            comparisonText: 'منتج نشط',
          ),
        ];
        if (constraints.maxWidth > 800) {
          return Row(
            children: cards
                .map(
                  (c) => Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: c,
                    ),
                  ),
                )
                .toList(),
          );
        }
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: cards
              .map(
                (c) => SizedBox(
                  width: MediaQuery.of(context).size.width * 0.45,
                  child: c,
                ),
              )
              .toList(),
        );
      },
    );
  }

  Widget _buildChartsRow(
    Map<DateTime, double> sales,
    Map<String, int> statuses,
    int total,
    bool loading,
    bool isDark,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth > 900) {
          return Row(
            children: [
              Expanded(
                flex: 3,
                child: SizedBox(
                  height: 280,
                  child: SalesChart(dailySales: sales, isLoading: loading),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                flex: 2,
                child: SizedBox(
                  height: 280,
                  child: OrdersPieChart(
                    statusCounts: statuses,
                    totalOrders: total,
                    isLoading: loading,
                  ),
                ),
              ),
            ],
          );
        }
        return Column(
          children: [
            SizedBox(
              height: 280,
              child: SalesChart(dailySales: sales, isLoading: loading),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 280,
              child: OrdersPieChart(
                statusCounts: statuses,
                totalOrders: total,
                isLoading: loading,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildBottomRow(
    List<_TopProduct> top,
    List<Order> recent,
    Color textSecondary,
    bool isDark,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth > 900) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _buildTopProductsCard(top, textSecondary, isDark),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: _buildRecentOrdersCard(recent, textSecondary, isDark),
              ),
            ],
          );
        }
        return Column(
          children: [
            _buildTopProductsCard(top, textSecondary, isDark),
            const SizedBox(height: 16),
            _buildRecentOrdersCard(recent, textSecondary, isDark),
          ],
        );
      },
    );
  }

  Widget _buildTopProductsCard(
    List<_TopProduct> products,
    Color textSecondary,
    bool isDark,
  ) {
    final maxRev = products.isNotEmpty ? products.first.revenue : 1.0;
    final textPrimary = isDark
        ? const Color(0xFFF9FAFB)
        : const Color(0xFF111827);
    final barColors = [
      const Color(0xFF4F46E5),
      const Color(0xFF7C3AED),
      const Color(0xFF10B981),
      const Color(0xFFF97316),
      const Color(0xFFEF4444),
    ];

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1F2937) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? const Color(0xFF374151) : const Color(0xFFE5E7EB),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF97316).withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.emoji_events,
                  color: Color(0xFFF97316),
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                'أفضل المنتجات مبيعاً',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (products.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'لا توجد مبيعات',
                  style: TextStyle(color: textSecondary),
                ),
              ),
            )
          else
            ...List.generate(products.length, (i) {
              final p = products[i];
              final emojis = ['🥇', '🥈', '🥉', '4⃣', '5⃣'];
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(emojis[i], style: const TextStyle(fontSize: 16)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            p.name,
                            style: TextStyle(fontSize: 13, color: textPrimary),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(
                          '${p.revenue.toStringAsFixed(0)} ج.م',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF10B981),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: p.revenue / maxRev,
                        minHeight: 6,
                        backgroundColor: isDark
                            ? const Color(0xFF374151)
                            : const Color(0xFFE5E7EB),
                        valueColor: AlwaysStoppedAnimation<Color>(barColors[i]),
                      ),
                    ),
                  ],
                ),
              );
            }),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _showBestProductsDialog,
            icon: const Icon(Icons.arrow_forward, size: 16),
            label: const Text('عرض الكل', style: TextStyle(fontSize: 13)),
          ),
        ],
      ),
    );
  }

  Widget _buildRecentOrdersCard(
    List<Order> orders,
    Color textSecondary,
    bool isDark,
  ) {
    final textPrimary = isDark
        ? const Color(0xFFF9FAFB)
        : const Color(0xFF111827);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1F2937) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? const Color(0xFF374151) : const Color(0xFFE5E7EB),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF4F46E5).withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.access_time,
                  color: Color(0xFF4F46E5),
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                'آخر الطلبات',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (orders.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'لا توجد طلبات',
                  style: TextStyle(color: textSecondary),
                ),
              ),
            )
          else
            ...orders.map(
              (order) => InkWell(
                onTap: () {},
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: isDark
                            ? const Color(0xFF374151)
                            : const Color(0xFFE5E7EB),
                        width: 0.5,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: _statusColor(
                            order.status,
                          ).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Center(
                          child: Text(
                            order.displayOrderNumber,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: _statusColor(order.status),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              order.customerName ?? 'عميل',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: textPrimary,
                              ),
                            ),
                            Row(
                              children: [
                                Text(
                                  _typeLabel(order.type),
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: textSecondary,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  _timeAgo(order.createdAt),
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: _statusColor(
                            order.status,
                          ).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          _statusLabel(order.status),
                          style: TextStyle(
                            fontSize: 10,
                            color: _statusColor(order.status),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${order.total.toStringAsFixed(0)} ج.م',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF10B981),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _navigateToOrdersTab,
            icon: const Icon(Icons.arrow_forward, size: 16),
            label: const Text('عرض الكل', style: TextStyle(fontSize: 13)),
          ),
        ],
      ),
    );
  }

  void _navigateToOrdersTab() {
    final adminNav = context.findAncestorStateOfType<AdminLayoutState>();
    adminNav?.navigateToTab(AdminLayoutState.ordersTabIndex);
  }

  /// Aggregate every product across all loaded orders, sorted by quantity sold.
  List<Map<String, dynamic>> _computeAllProducts() {
    final map = <String, Map<String, dynamic>>{};
    for (final order in _orders) {
      if (!order.contributesToRevenue) continue;
      for (final item in order.items) {
        final key = item.productId.isNotEmpty
            ? item.productId
            : item.productName;
        if (key.isEmpty) continue;
        final existing = map[key];
        if (existing != null) {
          existing['qty'] = (existing['qty'] as int) + item.quantity;
          existing['revenue'] =
              (existing['revenue'] as double) + item.totalPrice;
        } else {
          map[key] = {
            'name': item.productName,
            'category':
                item.sizeName ?? '', // الحجم (الفئة غير متوفرة على بنود الطلب)
            'qty': item.quantity,
            'revenue': item.totalPrice,
          };
        }
      }
    }
    final sorted = map.values.toList()
      ..sort((a, b) => (b['qty'] as int).compareTo(a['qty'] as int));
    return sorted;
  }

  void _showBestProductsDialog() {
    final products = _computeAllProducts();
    showDialog(
      context: context,
      builder: (_) => _BestProductsDialog(products: products),
    );
  }
}

class _TopProduct {
  final String name;
  final double revenue;
  _TopProduct({required this.name, required this.revenue});
}

class _BestProductsDialog extends StatelessWidget {
  final List<Map<String, dynamic>> products;

  const _BestProductsDialog({required this.products});

  Color _rankColor(int index) {
    return switch (index) {
      0 => Colors.amber.shade600, // 🥇
      1 => Colors.grey.shade500, // 🥈
      2 => Colors.brown.shade400, // 🥉
      _ => Colors.blueGrey.shade600,
    };
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 40),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // ── Header ──
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.orange.shade700,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(12),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.emoji_events,
                      color: Colors.white,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'أفضل المنتجات مبيعاً',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white),
                      onPressed: () => Navigator.pop(context),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
              ),
              // ── Content ──
              if (products.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    'لا توجد مبيعات بعد',
                    style: TextStyle(color: Colors.grey),
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.all(8),
                    itemCount: products.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, index) {
                      final p = products[index];
                      final qty = p['qty'] as int;
                      final revenue = p['revenue'] as double;
                      final name = p['name'] as String;
                      final category = p['category'] as String;
                      return ListTile(
                        dense: true,
                        leading: CircleAvatar(
                          radius: 16,
                          backgroundColor: _rankColor(index),
                          child: Text(
                            '${index + 1}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        title: Text(name, style: const TextStyle(fontSize: 13)),
                        subtitle: category.isNotEmpty
                            ? Text(
                                category,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Colors.grey,
                                ),
                              )
                            : null,
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '${revenue.toInt()} ج.م',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                            Text(
                              '$qty وحدة',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey.shade500,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              // ── Footer ──
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  '${products.length} منتج',
                  style: TextStyle(color: Colors.grey.shade500, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

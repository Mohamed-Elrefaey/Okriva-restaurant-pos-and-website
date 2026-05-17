import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quickserve_shared/models/order_model.dart';
import 'package:quickserve_shared/providers/orders_provider.dart';
import 'package:quickserve_shared/providers/products_provider.dart';
import 'package:quickserve_shared/widgets/common/stats_card.dart';
import 'package:restaurant_system/widgets/charts/sales_chart.dart';
import 'package:restaurant_system/widgets/charts/orders_pie_chart.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  Timer? _autoRefreshTimer;

  @override
  void initState() {
    super.initState();
    _autoRefreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) context.read<OrdersProvider>().loadOrders();
    });
  }

  @override
  void dispose() {
    _autoRefreshTimer?.cancel();
    super.dispose();
  }

  Map<DateTime, double> _computeDailySales(List<Order> orders) {
    final result = <DateTime, double>{};
    final now = DateTime.now();
    for (int i = 6; i >= 0; i--) {
      result[DateTime(now.year, now.month, now.day - i)] = 0;
    }
    for (final order in orders) {
      final day = DateTime(order.createdAt.year, order.createdAt.month, order.createdAt.day);
      if (result.containsKey(day)) result[day] = (result[day] ?? 0) + order.total;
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
      if (order.status == 'CANCELLED') continue;
      for (final item in order.items) {
        map[item.productId] = _TopProduct(
          name: item.productName,
          revenue: (map[item.productId]?.revenue ?? 0) + item.totalPrice,
        );
      }
    }
    final sorted = map.values.toList()..sort((a, b) => b.revenue.compareTo(a.revenue));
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
      case 'DELIVERY': return 'توصيل';
      case 'DINE_IN': return 'صالة';
      case 'PICKUP': return 'استلام';
      default: return type;
    }
  }

  static Color _statusColor(String status) {
    switch (status) {
      case 'NEW': return const Color(0xFFF97316);
      case 'PENDING': return const Color(0xFFF97316);
      case 'ACCEPTED': return const Color(0xFF3B82F6);
      case 'PREPARING': return const Color(0xFF8B5CF6);
      case 'READY': return const Color(0xFF14B8A6);
      case 'COMPLETED': return const Color(0xFF22C55E);
      case 'CANCELLED': return const Color(0xFFEF4444);
      default: return Colors.grey;
    }
  }

  static String _statusLabel(String status) {
    switch (status) {
      case 'NEW': return 'جديد';
      case 'PENDING': return 'معلق';
      case 'ACCEPTED': return 'مقبول';
      case 'PREPARING': return 'تحضير';
      case 'READY': return 'جاهز';
      case 'COMPLETED': return 'مكتمل';
      case 'CANCELLED': return 'ملغي';
      default: return status;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textSecondary = isDark ? const Color(0xFF9CA3AF) : const Color(0xFF6B7280);

    return Consumer2<OrdersProvider, ProductsProvider>(
      builder: (context, ordersProvider, productsProvider, _) {
        final todayOrders = ordersProvider.todayOrders;
        final todayRevenue = ordersProvider.todayRevenue;
        final allOrders = ordersProvider.orders;
        final dailySales = _computeDailySales(allOrders);
        final statusCounts = _computeStatusCounts(allOrders);
        final topProducts = _computeTopProducts(allOrders);
        final sorted = allOrders.where((o) => o.status != 'CANCELLED').toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        final recentOrders = sorted.take(5).toList();
        final totalOrders = allOrders.length;
        final totalProducts = productsProvider.products.length;

        return RefreshIndicator(
          onRefresh: () async {
            await Future.wait([
              ordersProvider.loadOrders(),
              productsProvider.loadData(forceApi: true),
            ]);
          },
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              _buildHeader(isDark),
              const SizedBox(height: 24),
              _buildStatsRow(todayRevenue, todayOrders.length, totalOrders, totalProducts, isDark),
              const SizedBox(height: 24),
              _buildChartsRow(dailySales, statusCounts, totalOrders, ordersProvider.isLoading, isDark),
              const SizedBox(height: 24),
              _buildBottomRow(topProducts, recentOrders, textSecondary, isDark),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeader(bool isDark) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFF4F46E5), Color(0xFF7C3AED)]),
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
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : const Color(0xFF111827)),
            ),
            Text('نظرة عامة على أداء المطعم',
              style: TextStyle(fontSize: 14, color: isDark ? const Color(0xFF9CA3AF) : const Color(0xFF6B7280))),
          ],
        ),
      ],
    );
  }

  Widget _buildStatsRow(double rev, int todayCount, int total, int products, bool isDark) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cards = [
          StatsCard(title: 'إجمالي الإيرادات', value: '${rev.toStringAsFixed(0)} ج.م',
            icon: Icons.account_balance_wallet, color: const Color(0xFF10B981),
            trend: '+12%', isPositive: true, comparisonText: 'مقارنة بالأمس'),
          StatsCard(title: 'طلبات اليوم', value: todayCount.toString(),
            icon: Icons.receipt_long, color: const Color(0xFF4F46E5),
            trend: '+8%', isPositive: true, comparisonText: 'مقارنة بالأمس'),
          StatsCard(title: 'إجمالي الطلبات', value: total.toString(),
            icon: Icons.pending_actions, color: const Color(0xFFF97316),
            trend: 'الكل', isPositive: true, comparisonText: 'منذ البدء'),
          StatsCard(title: 'المنتجات', value: products.toString(),
            icon: Icons.restaurant_menu, color: const Color(0xFF7C3AED),
            trend: '+5', isPositive: true, comparisonText: 'منتج نشط'),
        ];
        if (constraints.maxWidth > 800) {
          return Row(children: cards.map((c) => Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: c))).toList());
        }
        return Wrap(spacing: 12, runSpacing: 12,
          children: cards.map((c) => SizedBox(width: MediaQuery.of(context).size.width * 0.45, child: c)).toList());
      },
    );
  }

  Widget _buildChartsRow(Map<DateTime, double> sales, Map<String, int> statuses, int total, bool loading, bool isDark) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth > 900) {
          return Row(
            children: [
              Expanded(flex: 3, child: SizedBox(height: 280, child: SalesChart(dailySales: sales, isLoading: loading))),
              const SizedBox(width: 16),
              Expanded(flex: 2, child: SizedBox(height: 280, child: OrdersPieChart(statusCounts: statuses, totalOrders: total, isLoading: loading))),
            ],
          );
        }
        return Column(
          children: [
            SizedBox(height: 280, child: SalesChart(dailySales: sales, isLoading: loading)),
            const SizedBox(height: 16),
            SizedBox(height: 280, child: OrdersPieChart(statusCounts: statuses, totalOrders: total, isLoading: loading)),
          ],
        );
      },
    );
  }

  Widget _buildBottomRow(List<_TopProduct> top, List<Order> recent, Color textSecondary, bool isDark) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth > 900) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _buildTopProductsCard(top, textSecondary, isDark)),
              const SizedBox(width: 16),
              Expanded(child: _buildRecentOrdersCard(recent, textSecondary, isDark)),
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

  Widget _buildTopProductsCard(List<_TopProduct> products, Color textSecondary, bool isDark) {
    final maxRev = products.isNotEmpty ? products.first.revenue : 1.0;
    final textPrimary = isDark ? const Color(0xFFF9FAFB) : const Color(0xFF111827);
    final barColors = [const Color(0xFF4F46E5), const Color(0xFF7C3AED), const Color(0xFF10B981), const Color(0xFFF97316), const Color(0xFFEF4444)];

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1F2937) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: isDark ? const Color(0xFF374151) : const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Container(padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: const Color(0xFFF97316).withOpacity(0.1), borderRadius: BorderRadius.circular(8)),
              child: const Icon(Icons.emoji_events, color: Color(0xFFF97316), size: 18)),
            const SizedBox(width: 12),
            Text('أفضل المنتجات مبيعاً', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: textPrimary)),
          ]),
          const SizedBox(height: 16),
          if (products.isEmpty)
            Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('لا توجد مبيعات', style: TextStyle(color: textSecondary))))
          else
            ...List.generate(products.length, (i) {
              final p = products[i];
              final emojis = ['🥇', '🥈', '🥉', '4⃣', '5⃣'];
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Text(emojis[i], style: const TextStyle(fontSize: 16)),
                      const SizedBox(width: 8),
                      Expanded(child: Text(p.name, style: TextStyle(fontSize: 13, color: textPrimary), overflow: TextOverflow.ellipsis)),
                      Text('${p.revenue.toStringAsFixed(0)} ج.م',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: const Color(0xFF10B981))),
                    ]),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(value: p.revenue / maxRev, minHeight: 6,
                        backgroundColor: isDark ? const Color(0xFF374151) : const Color(0xFFE5E7EB),
                        valueColor: AlwaysStoppedAnimation<Color>(barColors[i])),
                    ),
                  ],
                ),
              );
            }),
          const SizedBox(height: 8),
          TextButton.icon(onPressed: () {},
            icon: const Icon(Icons.arrow_forward, size: 16), label: const Text('عرض الكل', style: TextStyle(fontSize: 13))),
        ],
      ),
    );
  }

  Widget _buildRecentOrdersCard(List<Order> orders, Color textSecondary, bool isDark) {
    final textPrimary = isDark ? const Color(0xFFF9FAFB) : const Color(0xFF111827);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1F2937) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: isDark ? const Color(0xFF374151) : const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Container(padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: const Color(0xFF4F46E5).withOpacity(0.1), borderRadius: BorderRadius.circular(8)),
              child: const Icon(Icons.access_time, color: Color(0xFF4F46E5), size: 18)),
            const SizedBox(width: 12),
            Text('آخر الطلبات', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: textPrimary)),
          ]),
          const SizedBox(height: 12),
          if (orders.isEmpty)
            Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('لا توجد طلبات', style: TextStyle(color: textSecondary))))
          else
            ...orders.map((order) => InkWell(
              onTap: () {},
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: isDark ? const Color(0xFF374151) : const Color(0xFFE5E7EB), width: 0.5))),
                child: Row(children: [
                  Container(width: 36, height: 36,
                    decoration: BoxDecoration(color: _statusColor(order.status).withOpacity(0.1), borderRadius: BorderRadius.circular(8)),
                    child: Center(child: Text('#${order.serialNumber > 0 ? order.serialNumber.toString() : (order.orderNumber.replaceAll(RegExp(r'[^0-9]'), '').length > 3 ? order.orderNumber.replaceAll(RegExp(r'[^0-9]'), '').substring(0, 3) : order.orderNumber.replaceAll(RegExp(r'[^0-9]'), ''))}',
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: _statusColor(order.status))))),
                  const SizedBox(width: 10),
                  Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(order.customerName ?? 'عميل', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: textPrimary)),
                      Row(children: [
                        Text(_typeLabel(order.type), style: TextStyle(fontSize: 11, color: textSecondary)),
                        const SizedBox(width: 8),
                        Text(_timeAgo(order.createdAt), style: TextStyle(fontSize: 11, color: textSecondary)),
                      ]),
                    ],
                  )),
                  Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: _statusColor(order.status).withOpacity(0.1), borderRadius: BorderRadius.circular(4)),
                    child: Text(_statusLabel(order.status),
                      style: TextStyle(fontSize: 10, color: _statusColor(order.status), fontWeight: FontWeight.w600))),
                  const SizedBox(width: 8),
                  Text('${order.total.toStringAsFixed(0)} ج.م',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: const Color(0xFF10B981))),
                ]),
              ),
            )),
          const SizedBox(height: 8),
          TextButton.icon(onPressed: () {},
            icon: const Icon(Icons.arrow_forward, size: 16), label: const Text('عرض الكل', style: TextStyle(fontSize: 13))),
        ],
      ),
    );
  }
}

class _TopProduct {
  final String name;
  final double revenue;
  _TopProduct({required this.name, required this.revenue});
}

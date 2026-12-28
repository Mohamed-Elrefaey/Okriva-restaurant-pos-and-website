import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

class OrdersPieChart extends StatefulWidget {
  final Map<String, int> statusCounts;
  final int totalOrders;
  final bool isLoading;
  final Function(String status)? onStatusTap;

  const OrdersPieChart({
    super.key,
    required this.statusCounts,
    required this.totalOrders,
    this.isLoading = false,
    this.onStatusTap,
  });

  @override
  State<OrdersPieChart> createState() => _OrdersPieChartState();
}

class _OrdersPieChartState extends State<OrdersPieChart> {
  int? _touchedIndex;

  static const _statusColors = {
    'COMPLETED': Color(0xFF22C55E),
    'ACCEPTED': Color(0xFF3B82F6),
    'PREPARING': Color(0xFF8B5CF6),
    'READY': Color(0xFF14B8A6),
    'NEW': Color(0xFFF97316),
    'PENDING': Color(0xFFF97316),
    'CANCELLED': Color(0xFFEF4444),
  };

  static const _statusLabels = {
    'COMPLETED': 'مكتمل',
    'ACCEPTED': 'مقبول',
    'PREPARING': 'قيد التحضير',
    'READY': 'جاهز',
    'NEW': 'جديد',
    'PENDING': 'معلق',
    'CANCELLED': 'ملغي',
  };

  List<_PieSection> get _sections {
    final result = <_PieSection>[];
    widget.statusCounts.forEach((status, count) {
      if (count > 0) {
        result.add(
          _PieSection(
            status: status,
            count: count,
            color: _statusColors[status] ?? Colors.grey,
            label: _statusLabels[status] ?? status,
          ),
        );
      }
    });
    result.sort((a, b) => b.count.compareTo(a.count));
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isDark
        ? const Color(0xFFF9FAFB)
        : const Color(0xFF111827);
    final textSecondary = isDark
        ? const Color(0xFF9CA3AF)
        : const Color(0xFF6B7280);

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
                  color: const Color(0xFF7C3AED).withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.pie_chart,
                  color: Color(0xFF7C3AED),
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                'حالة الطلبات',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          if (widget.isLoading)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (_sections.isEmpty)
            Expanded(
              child: Center(
                child: Text(
                  'لا توجد طلبات',
                  style: TextStyle(color: textSecondary, fontSize: 14),
                ),
              ),
            )
          else
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: PieChart(
                      PieChartData(
                        pieTouchData: PieTouchData(
                          touchCallback: (event, response) {
                            if (event is FlTapUpEvent ||
                                event is FlLongPressEnd) {
                              setState(() => _touchedIndex = null);
                              return;
                            }
                            if (!event.isInterestedForInteractions ||
                                response == null) {
                              setState(() => _touchedIndex = null);
                              return;
                            }
                            final touchedSection = response.touchedSection;
                            if (touchedSection != null &&
                                widget.onStatusTap != null) {
                              final index = touchedSection.touchedSectionIndex;
                              if (index >= 0 && index < _sections.length) {
                                widget.onStatusTap!(_sections[index].status);
                              }
                            }
                            setState(() {
                              _touchedIndex =
                                  response.touchedSection?.touchedSectionIndex;
                            });
                          },
                        ),
                        sections: List.generate(_sections.length, (i) {
                          final isTouched = i == _touchedIndex;
                          final section = _sections[i];
                          final percentage = widget.totalOrders > 0
                              ? (section.count / widget.totalOrders * 100)
                                    .toStringAsFixed(0)
                              : '0';
                          return PieChartSectionData(
                            color: section.color,
                            value: section.count.toDouble(),
                            title: isTouched ? '$percentage%' : '',
                            radius: isTouched ? 60 : 50,
                            titleStyle: TextStyle(
                              fontSize: isTouched ? 14 : 12,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                            badgeWidget: null,
                            badgePositionPercentageOffset: 1.2,
                          );
                        }),
                        centerSpaceRadius: 50,
                        sectionsSpace: 2,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 2,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: List.generate(_sections.length, (i) {
                        final section = _sections[i];
                        final percentage = widget.totalOrders > 0
                            ? (section.count / widget.totalOrders * 100)
                                  .toStringAsFixed(0)
                            : '0';
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: InkWell(
                            onTap: () {
                              if (widget.onStatusTap != null) {
                                widget.onStatusTap!(section.status);
                              }
                            },
                            child: Row(
                              children: [
                                Container(
                                  width: 10,
                                  height: 10,
                                  decoration: BoxDecoration(
                                    color: section.color,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    section.label,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: textSecondary,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${section.count} ($percentage%)',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _PieSection {
  final String status;
  final int count;
  final Color color;
  final String label;

  _PieSection({
    required this.status,
    required this.count,
    required this.color,
    required this.label,
  });
}

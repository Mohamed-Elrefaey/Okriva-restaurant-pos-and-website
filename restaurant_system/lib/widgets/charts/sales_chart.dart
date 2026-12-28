import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class SalesChart extends StatefulWidget {
  final Map<DateTime, double> dailySales;
  final bool isLoading;

  const SalesChart({
    super.key,
    required this.dailySales,
    this.isLoading = false,
  });

  @override
  State<SalesChart> createState() => _SalesChartState();
}

class _SalesChartState extends State<SalesChart> {
  int? _touchedIndex;

  List<MapEntry<DateTime, double>> get _sortedEntries {
    final entries = widget.dailySales.entries.toList();
    entries.sort((a, b) => a.key.compareTo(b.key));
    return entries;
  }

  double get _maxRevenue {
    if (_sortedEntries.isEmpty) return 1000;
    final max = _sortedEntries
        .map((e) => e.value)
        .reduce((a, b) => a > b ? a : b);
    return max * 1.2;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textSecondary = isDark
        ? const Color(0xFF9CA3AF)
        : const Color(0xFF6B7280);
    final gridColor = isDark
        ? const Color(0xFF374151)
        : const Color(0xFFE5E7EB);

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
                  Icons.timeline,
                  color: Color(0xFF4F46E5),
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                'مبيعات آخر 7 أيام',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white : const Color(0xFF111827),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          if (widget.isLoading)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (_sortedEntries.isEmpty)
            Expanded(
              child: Center(
                child: Text(
                  'لا توجد بيانات مبيعات',
                  style: TextStyle(color: textSecondary, fontSize: 14),
                ),
              ),
            )
          else
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(right: 8, left: 8, bottom: 4),
                child: LineChart(
                  LineChartData(
                    gridData: FlGridData(
                      show: true,
                      drawVerticalLine: false,
                      horizontalInterval: _maxRevenue > 0 ? _maxRevenue / 5 : 1,
                      getDrawingHorizontalLine: (value) =>
                          FlLine(color: gridColor, strokeWidth: 0.5),
                    ),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false),
                      ),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 55,
                          getTitlesWidget: (value, meta) {
                            if (value == 0) return const SizedBox.shrink();
                            return Padding(
                              padding: const EdgeInsets.only(left: 4),
                              child: Text(
                                '${value.toInt()}',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: textSecondary,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 28,
                          interval: 1,
                          getTitlesWidget: (value, meta) {
                            final index = value.toInt();
                            if (index < 0 || index >= _sortedEntries.length) {
                              return const SizedBox.shrink();
                            }
                            final day = DateFormat(
                              'E',
                            ).format(_sortedEntries[index].key);
                            final arabicDays = {
                              'Mon': 'إثن',
                              'Tue': 'ثلث',
                              'Wed': 'أرب',
                              'Thu': 'خمي',
                              'Fri': 'جمعة',
                              'Sat': 'سبت',
                              'Sun': 'أحد',
                            };
                            return Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                arabicDays[day] ?? day,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: textSecondary,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    borderData: FlBorderData(show: false),
                    minY: 0,
                    maxY: _maxRevenue,
                    lineTouchData: LineTouchData(
                      enabled: true,
                      touchTooltipData: LineTouchTooltipData(
                        getTooltipItems: (spots) => spots.map((spot) {
                          final index = spot.x.toInt();
                          final date = index < _sortedEntries.length
                              ? DateFormat(
                                  'MM/dd',
                                ).format(_sortedEntries[index].key)
                              : '';
                          return LineTooltipItem(
                            '$date\n${spot.y.toStringAsFixed(0)} ج.م',
                            const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    lineBarsData: [
                      LineChartBarData(
                        spots: List.generate(_sortedEntries.length, (i) {
                          return FlSpot(i.toDouble(), _sortedEntries[i].value);
                        }),
                        isCurved: true,
                        preventCurveOverShooting: true,
                        color: const Color(0xFF4F46E5),
                        barWidth: 3,
                        isStrokeCapRound: true,
                        dotData: FlDotData(
                          show: true,
                          getDotPainter: (spot, percent, barData, index) {
                            if (_touchedIndex == index) {
                              return FlDotCirclePainter(
                                radius: 6,
                                color: const Color(0xFF7C3AED),
                                strokeWidth: 3,
                                strokeColor: Colors.white,
                              );
                            }
                            return FlDotCirclePainter(
                              radius: 3,
                              color: const Color(0xFF4F46E5),
                              strokeWidth: 0,
                            );
                          },
                        ),
                        belowBarData: BarAreaData(
                          show: true,
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              const Color(0xFF4F46E5).withValues(alpha: 0.3),
                              const Color(0xFF4F46E5).withValues(alpha: 0.0),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  duration: const Duration(milliseconds: 1000),
                  curve: Curves.easeOutCubic,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

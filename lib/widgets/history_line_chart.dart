import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../data/models/history_series.dart';

/// Time-series line chart (generalised from the original
/// TemperatureHistoryChart so temperature and humidity share one look).
///
/// X = epoch minutes relative to [from]; gaps (null samples) break the line.
class HistoryLineChart extends StatelessWidget {
  const HistoryLineChart({
    super.key,
    required this.title,
    required this.unit,
    required this.samples,
    required this.from,
    required this.to,
    required this.color,
    this.fixedMinY,
    this.fixedMaxY,
    this.band,
    this.showDate = false,
    this.decimals = 1,
  });

  final String title;
  final String unit;
  final List<SeriesSample> samples;
  final DateTime from;
  final DateTime to;
  final Color color;

  /// Fixed axis bounds; when null the axis auto-scales to the data.
  final double? fixedMinY;
  final double? fixedMaxY;

  /// Optional shaded reference band (e.g. comfort zone).
  final (double, double)? band;
  final bool showDate;
  final int decimals;

  static const _bg = Color(0xFF15181E);
  static const _border = Color(0xFF2A2F3A);
  static const _label = Color(0xFF8C95A4);

  double _x(DateTime t) => t.difference(from).inSeconds / 60.0;

  @override
  Widget build(BuildContext context) {
    final values = samples.where((s) => !s.isGap).map((s) => s.value!);
    final dataMin = values.isEmpty ? 0.0 : values.reduce(math.min);
    final dataMax = values.isEmpty ? 1.0 : values.reduce(math.max);

    var minY = fixedMinY ?? (dataMin - 1).floorToDouble();
    var maxY = fixedMaxY ?? (dataMax + 1).ceilToDouble();
    if (band != null && fixedMinY == null) {
      minY = math.min(minY, band!.$1 - 1);
      maxY = math.max(maxY, band!.$2 + 1);
    }
    if (maxY - minY < 2) maxY = minY + 2;
    final yInterval = _niceInterval(maxY - minY, 5);

    final maxX = math.max(_x(to), 1.0);
    final xInterval = maxX / 4;

    final spots = [
      for (final s in samples)
        s.isGap ? FlSpot.nullSpot : FlSpot(_x(s.time), s.value!),
    ];
    final latest = values.isEmpty ? null : samples.lastWhere((s) => !s.isGap);

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 14, 18, 10),
      decoration: BoxDecoration(
        color: _bg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 6, bottom: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFFF5F7FA),
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (latest != null)
                  Text(
                    'Latest ${latest.value!.toStringAsFixed(decimals)} $unit',
                    style: const TextStyle(color: _label, fontSize: 12),
                  ),
              ],
            ),
          ),
          Expanded(
            child: LineChart(
              LineChartData(
                minX: 0,
                maxX: maxX,
                minY: minY,
                maxY: maxY,
                clipData: const FlClipData.all(),
                gridData: FlGridData(
                  show: true,
                  horizontalInterval: yInterval,
                  verticalInterval: xInterval,
                  getDrawingHorizontalLine: (_) =>
                      const FlLine(color: Color(0xFF232832), strokeWidth: 1),
                  getDrawingVerticalLine: (_) =>
                      const FlLine(color: Color(0xFF1E222B), strokeWidth: 1),
                ),
                rangeAnnotations: band == null
                    ? const RangeAnnotations()
                    : RangeAnnotations(
                        horizontalRangeAnnotations: [
                          HorizontalRangeAnnotation(
                            y1: band!.$1,
                            y2: band!.$2,
                            color: const Color(0xFF4CAF50)
                                .withValues(alpha: 0.14),
                          ),
                        ],
                      ),
                borderData: FlBorderData(
                  show: true,
                  border: const Border(
                    left: BorderSide(color: Color(0xFF2E3440)),
                    bottom: BorderSide(color: Color(0xFF2E3440)),
                  ),
                ),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(),
                  rightTitles: const AxisTitles(),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 46,
                      interval: yInterval,
                      getTitlesWidget: (value, meta) {
                        if (value == meta.min || value == meta.max) {
                          if ((value / yInterval).roundToDouble() !=
                              value / yInterval) {
                            return const SizedBox.shrink();
                          }
                        }
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Text(
                            '${value.toStringAsFixed(yInterval < 1 ? 1 : 0)}$unit',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              color: _label,
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: showDate ? 34 : 24,
                      interval: xInterval,
                      getTitlesWidget: (value, meta) {
                        final dt = from.add(
                          Duration(seconds: (value * 60).round()),
                        );
                        return SideTitleWidget(
                          meta: meta,
                          child: Text(
                            _formatTime(dt),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: _label,
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                lineTouchData: LineTouchData(
                  touchTooltipData: LineTouchTooltipData(
                    getTooltipColor: (_) => const Color(0xFF222732),
                    tooltipBorder: const BorderSide(color: Color(0xFF3A4150)),
                    fitInsideHorizontally: true,
                    getTooltipItems: (spots) => spots.map((spot) {
                      final dt = from.add(
                        Duration(seconds: (spot.x * 60).round()),
                      );
                      return LineTooltipItem(
                        '${spot.y.toStringAsFixed(decimals)} $unit\n',
                        const TextStyle(
                          color: Color(0xFFF5F7FA),
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                        children: [
                          TextSpan(
                            text: _formatTime(dt, forceDate: showDate),
                            style: const TextStyle(
                              color: Color(0xFF9AA3B2),
                              fontWeight: FontWeight.w400,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      );
                    }).toList(),
                  ),
                ),
                lineBarsData: [
                  LineChartBarData(
                    spots: spots,
                    isCurved: true,
                    curveSmoothness: 0.2,
                    preventCurveOverShooting: true,
                    barWidth: 2.5,
                    color: color,
                    isStrokeCapRound: true,
                    dotData: FlDotData(show: values.length <= 30),
                    belowBarData: BarAreaData(
                      show: true,
                      color: color.withValues(alpha: 0.12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatTime(DateTime dt, {bool forceDate = false}) {
    String two(int v) => v.toString().padLeft(2, '0');
    final hm = '${two(dt.hour)}:${two(dt.minute)}';
    return (showDate || forceDate)
        ? '${two(dt.day)}/${two(dt.month)}\n$hm'
        : hm;
  }

  static double _niceInterval(double span, int targetTicks) {
    final raw = span / targetTicks;
    final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    final norm = raw / mag;
    final nice = norm < 1.5
        ? 1
        : norm < 3
        ? 2
        : norm < 7
        ? 5
        : 10;
    return nice * mag;
  }
}

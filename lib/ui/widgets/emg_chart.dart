import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import 'chart_utils.dart';

/// Scrolling plot of the raw sEMG signal in microvolts (Section B2).
class EmgChart extends StatelessWidget {
  const EmgChart({
    super.key,
    required this.timeSec,
    required this.valuesUv,
    required this.minX,
    required this.maxX,
  });

  final List<double> timeSec;
  final List<double> valuesUv;
  final double minX;
  final double maxX;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    double maxAbs = 0.0;
    for (final double v in valuesUv) {
      maxAbs = max(maxAbs, v.abs());
    }
    final double yLim = niceCeil(max(100.0, maxAbs * 1.1));

    return LineChart(
      LineChartData(
        minX: minX,
        maxX: maxX,
        minY: -yLim,
        maxY: yLim,
        clipData: const FlClipData.all(),
        lineTouchData: const LineTouchData(enabled: false),
        gridData: FlGridData(horizontalInterval: yLim / 2, verticalInterval: 1),
        borderData: FlBorderData(
          show: true,
          border: Border.all(color: theme.dividerColor),
        ),
        titlesData: buildTitles(context, yInterval: yLim / 2),
        lineBarsData: <LineChartBarData>[
          LineChartBarData(
            spots: decimateMinMax(timeSec, valuesUv),
            isCurved: false,
            barWidth: 1,
            color: theme.colorScheme.primary,
            dotData: const FlDotData(show: false),
          ),
        ],
      ),
      duration: Duration.zero,
    );
  }
}

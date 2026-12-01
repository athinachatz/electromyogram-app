import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/contraction_event.dart';
import 'chart_utils.dart';

/// RMS envelope with the T_on / T_off thresholds and the detected
/// contractions shaded (Sections B2 and B3.5).
class EnvelopeChart extends StatelessWidget {
  const EnvelopeChart({
    super.key,
    required this.timeSec,
    required this.rmsUv,
    required this.minX,
    required this.maxX,
    required this.thresholdOn,
    required this.thresholdOff,
    required this.contractions,
  });

  final List<double> timeSec;
  final List<double> rmsUv;
  final double minX;
  final double maxX;
  final double? thresholdOn;
  final double? thresholdOff;
  final List<ContractionEvent> contractions;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    double maxVal = thresholdOn ?? 0.0;
    for (final double v in rmsUv) {
      maxVal = max(maxVal, v);
    }
    final double yMax = niceCeil(max(20.0, maxVal * 1.15));

    final List<VerticalRangeAnnotation> shaded = <VerticalRangeAnnotation>[
      for (final ContractionEvent e in contractions)
        if (e.endSec >= minX && e.startSec <= maxX)
          VerticalRangeAnnotation(
            x1: max(minX, e.startSec),
            x2: min(maxX, max(e.endSec, e.startSec + 0.01)),
            color: Colors.orange.withValues(alpha: 0.25),
          ),
    ];

    return LineChart(
      LineChartData(
        minX: minX,
        maxX: maxX,
        minY: 0,
        maxY: yMax,
        clipData: const FlClipData.all(),
        lineTouchData: const LineTouchData(enabled: false),
        gridData: FlGridData(horizontalInterval: yMax / 4, verticalInterval: 1),
        borderData: FlBorderData(
          show: true,
          border: Border.all(color: theme.dividerColor),
        ),
        titlesData: buildTitles(context, yInterval: yMax / 2),
        rangeAnnotations: RangeAnnotations(verticalRangeAnnotations: shaded),
        extraLinesData: ExtraLinesData(
          horizontalLines: <HorizontalLine>[
            if (thresholdOn != null)
              HorizontalLine(
                y: thresholdOn!,
                color: Colors.red,
                strokeWidth: 1,
                dashArray: const <int>[6, 4],
              ),
            if (thresholdOff != null)
              HorizontalLine(
                y: thresholdOff!,
                color: Colors.green.shade700,
                strokeWidth: 1,
                dashArray: const <int>[3, 3],
              ),
          ],
        ),
        lineBarsData: <LineChartBarData>[
          LineChartBarData(
            spots: decimateMinMax(timeSec, rmsUv),
            isCurved: false,
            barWidth: 1.5,
            color: theme.colorScheme.tertiary,
            dotData: const FlDotData(show: false),
          ),
        ],
      ),
      duration: Duration.zero,
    );
  }
}

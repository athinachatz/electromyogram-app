import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

/// Display-only downsampling (allowed by Section B2): splits the data into
/// buckets and keeps the min and max of each, so peaks stay visible while the
/// chart draws ~[maxPoints] points instead of thousands.
/// Processing (RMS, detection) always uses every sample, never this output.
List<FlSpot> decimateMinMax(
  List<double> x,
  List<double> y, {
  int maxPoints = 600,
}) {
  final int n = min(x.length, y.length);
  if (n <= maxPoints) {
    return <FlSpot>[for (int i = 0; i < n; i++) FlSpot(x[i], y[i])];
  }
  final int buckets = maxPoints ~/ 2;
  final double bucketSize = n / buckets;
  final List<FlSpot> spots = <FlSpot>[];
  for (int b = 0; b < buckets; b++) {
    final int start = (b * bucketSize).floor();
    final int end = min(n, ((b + 1) * bucketSize).floor());
    if (end <= start) continue;
    int iMin = start;
    int iMax = start;
    for (int i = start + 1; i < end; i++) {
      if (y[i] < y[iMin]) iMin = i;
      if (y[i] > y[iMax]) iMax = i;
    }
    final int first = min(iMin, iMax);
    final int second = max(iMin, iMax);
    spots.add(FlSpot(x[first], y[first]));
    if (second != first) spots.add(FlSpot(x[second], y[second]));
  }
  return spots;
}

/// Rounds [v] up to 1, 2 or 5 x 10^k, for tidy axis limits.
double niceCeil(double v) {
  if (v <= 0) return 1.0;
  final double exp = pow(10, (log(v) / ln10).floor()).toDouble();
  final double f = v / exp;
  final double nice = f <= 1 ? 1 : (f <= 2 ? 2 : (f <= 5 ? 5 : 10));
  return nice * exp;
}

FlTitlesData buildTitles(BuildContext context, {required double yInterval}) {
  final TextStyle style = Theme.of(context).textTheme.labelSmall!;
  return FlTitlesData(
    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
    leftTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: 44,
        interval: yInterval,
        getTitlesWidget: (double value, TitleMeta meta) => SideTitleWidget(
          meta: meta,
          child: Text(value.toStringAsFixed(0), style: style),
        ),
      ),
    ),
    bottomTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: 22,
        interval: 1.0,
        getTitlesWidget: (double value, TitleMeta meta) {
          // Hide the partial labels at the window edges.
          if (value == meta.min || value == meta.max) {
            return const SizedBox.shrink();
          }
          return SideTitleWidget(
            meta: meta,
            child: Text('${value.toStringAsFixed(0)} s', style: style),
          );
        },
      ),
    ),
  );
}

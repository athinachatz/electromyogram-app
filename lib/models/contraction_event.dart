import 'dart:math';

/// One detected muscle contraction and its features (Section B3.4):
/// start time, duration, peak RMS and mean RMS.
class ContractionEvent {
  final int index;
  final double startSec;
  double endSec;
  double peakRmsUv;
  double sumRmsUv;
  int rmsSampleCount;

  ContractionEvent({
    required this.index,
    required this.startSec,
    required this.endSec,
    required this.peakRmsUv,
  })  : sumRmsUv = peakRmsUv,
        rmsSampleCount = 1;

  double get durationMs => max(0.0, (endSec - startSec) * 1000.0);
  double get meanRmsUv =>
      rmsSampleCount > 0 ? sumRmsUv / rmsSampleCount : peakRmsUv;
}

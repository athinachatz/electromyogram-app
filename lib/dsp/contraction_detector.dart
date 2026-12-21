import 'dart:math';

import '../models/contraction_event.dart';

/// Real-time contraction detector (Section B3).
///
/// 1. Rest calibration: collects the RMS envelope for
///    [calibrationDurationSamples] samples and computes mu0 and sigma0.
/// 2. Hysteresis threshold: onset when RMS >= T_on = mu0 + h*sigma0,
///    offset when RMS < T_off = mu0 + 0.7*h*sigma0.
/// 3. Minimum duration: a contraction is confirmed only after staying above
///    the threshold for [minContractionDurationMs].
/// 4. Per-contraction features are stored in [ContractionEvent].
///
/// Feed it one envelope sample at a time with [processSample].
class ContractionDetector {
  ContractionDetector({
    required this.calibrationDurationSamples,
    this.minContractionDurationMs = 50.0,
    this.hFactor = 3.0,
  });

  final int calibrationDurationSamples;
  final double minContractionDurationMs;

  /// User-adjustable threshold multiplier h (typically 3).
  double hFactor;

  final List<ContractionEvent> contractions = <ContractionEvent>[];
  final List<double> _calibrationRmsValues = <double>[];

  bool _isCalibrating = false;
  double? _mu0;
  double? _sigma0;

  bool _aboveTon = false;
  double? _candidateStartSec;
  double _candidatePeakRms = 0.0;
  double _candidateSumRms = 0.0;
  int _candidateRmsCount = 0;
  ContractionEvent? _activeConfirmedEvent;

  bool get isCalibrating => _isCalibrating;
  bool get isCalibrated => _mu0 != null && _sigma0 != null;
  double? get mu0 => _mu0;
  double? get sigma0 => _sigma0;

  /// 0..1 while calibrating.
  double get calibrationProgress => _isCalibrating
      ? min(1.0, _calibrationRmsValues.length / calibrationDurationSamples)
      : 0.0;

  /// True while a confirmed contraction is in progress.
  bool get isContractionActive => _activeConfirmedEvent != null;

  double? get thresholdOn =>
      (_mu0 != null && _sigma0 != null) ? _mu0! + hFactor * _sigma0! : null;

  double? get thresholdOff => (_mu0 != null && _sigma0 != null)
      ? _mu0! + 0.7 * hFactor * _sigma0!
      : null;

  void startCalibration() {
    _isCalibrating = true;
    _calibrationRmsValues.clear();
    _mu0 = null;
    _sigma0 = null;
    resetDetectionState();
  }

  /// Discards μ₀ and σ₀ (and stops a calibration in progress). Used when the
  /// RMS envelope changes, e.g. a new RMS window: the old statistics no longer
  /// describe the new envelope, so the thresholds would be wrong.
  void invalidateCalibration() {
    _isCalibrating = false;
    _calibrationRmsValues.clear();
    _mu0 = null;
    _sigma0 = null;
    resetDetectionState();
  }

  void resetDetectionState() {
    _aboveTon = false;
    _candidateStartSec = null;
    _candidatePeakRms = 0.0;
    _candidateSumRms = 0.0;
    _candidateRmsCount = 0;
    _activeConfirmedEvent = null;
    contractions.clear();
  }

  /// Processes one RMS envelope sample at time [tSec].
  /// Returns true while a confirmed contraction is active.
  bool processSample(double tSec, double rmsUv) {
    if (_isCalibrating) {
      _calibrationRmsValues.add(rmsUv);
      if (_calibrationRmsValues.length >= calibrationDurationSamples) {
        final double mean = _calibrationRmsValues.reduce((a, b) => a + b) /
            _calibrationRmsValues.length;
        double sqDiffSum = 0.0;
        for (final val in _calibrationRmsValues) {
          final double diff = val - mean;
          sqDiffSum += diff * diff;
        }
        final double stdDev = sqrt(sqDiffSum / _calibrationRmsValues.length);
        _mu0 = mean;
        _sigma0 = max(stdDev, 1.0);
        _isCalibrating = false;
        resetDetectionState();
      }
      return false;
    }

    final double? tOn = thresholdOn;
    final double? tOff = thresholdOff;
    if (tOn == null || tOff == null) return false;

    if (!_aboveTon) {
      if (rmsUv >= tOn) {
        _aboveTon = true;
        _candidateStartSec = tSec;
        _candidatePeakRms = rmsUv;
        _candidateSumRms = rmsUv;
        _candidateRmsCount = 1;
      }
    } else {
      if (rmsUv < tOff) {
        final double startSec = _candidateStartSec ?? tSec;
        final double durationMs = (tSec - startSec) * 1000.0;

        if (_activeConfirmedEvent != null) {
          _activeConfirmedEvent!.endSec = tSec;
          _activeConfirmedEvent = null;
        } else if (durationMs >= minContractionDurationMs) {
          final event = ContractionEvent(
            index: contractions.length + 1,
            startSec: startSec,
            endSec: tSec,
            peakRmsUv: _candidatePeakRms,
          )
            ..sumRmsUv = _candidateSumRms
            ..rmsSampleCount = max(1, _candidateRmsCount);
          contractions.add(event);
        }

        _aboveTon = false;
        _candidateStartSec = null;
        _candidatePeakRms = 0.0;
        _candidateSumRms = 0.0;
        _candidateRmsCount = 0;
      } else {
        _candidatePeakRms = max(_candidatePeakRms, rmsUv);
        _candidateSumRms += rmsUv;
        _candidateRmsCount++;

        final double startSec = _candidateStartSec ?? tSec;
        final double durationMs = (tSec - startSec) * 1000.0;

        if (_activeConfirmedEvent == null &&
            durationMs >= minContractionDurationMs) {
          final event = ContractionEvent(
            index: contractions.length + 1,
            startSec: startSec,
            endSec: tSec,
            peakRmsUv: _candidatePeakRms,
          )
            ..sumRmsUv = _candidateSumRms
            ..rmsSampleCount = max(1, _candidateRmsCount);
          contractions.add(event);
          _activeConfirmedEvent = event;
        } else if (_activeConfirmedEvent != null) {
          _activeConfirmedEvent!.endSec = tSec;
          _activeConfirmedEvent!.peakRmsUv =
              max(_activeConfirmedEvent!.peakRmsUv, rmsUv);
          _activeConfirmedEvent!.sumRmsUv += rmsUv;
          _activeConfirmedEvent!.rmsSampleCount++;
        }
      }
    }

    return _activeConfirmedEvent != null;
  }
}

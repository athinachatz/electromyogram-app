import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:emg_app/dsp/contraction_detector.dart';
import 'package:emg_app/dsp/rms.dart';

void main() {
  group('computeRmsAtEnd', () {
    test('constant signal has RMS equal to its magnitude', () {
      expect(computeRmsAtEnd(List<double>.filled(200, -3.0), 100), 3.0);
    });

    test('sine of amplitude A has RMS A/sqrt(2)', () {
      // 1000 Hz sampling, 50 Hz sine, 100 ms window = 5 full periods.
      final List<double> x = List<double>.generate(
        1000,
        (int n) => 10.0 * sin(2 * pi * 50 * n / 1000),
      );
      expect(computeRmsAtEnd(x, 100), closeTo(10.0 / sqrt(2), 1e-9));
    });

    test('uses only the last N samples', () {
      final List<double> x = <double>[...List<double>.filled(50, 100.0), ...List<double>.filled(50, 1.0)];
      expect(computeRmsAtEnd(x, 50), 1.0);
    });

    test('empty buffer gives 0', () {
      expect(computeRmsAtEnd(<double>[], 100), 0.0);
    });
  });

  group('ContractionDetector', () {
    const int fs = 1000;

    /// Calibrates on a rest envelope alternating 9/11 uV (mu0 = 10, sigma0 = 1).
    ContractionDetector calibrated({double h = 3.0}) {
      final ContractionDetector d = ContractionDetector(
        calibrationDurationSamples: 4 * fs,
        hFactor: h,
      )..startCalibration();
      for (int i = 0; i < 4 * fs; i++) {
        d.processSample(i / fs, i.isEven ? 9.0 : 11.0);
      }
      return d;
    }

    test('calibration computes mu0, sigma0 and thresholds', () {
      final ContractionDetector d = calibrated();
      expect(d.isCalibrating, isFalse);
      expect(d.mu0, closeTo(10.0, 1e-9));
      expect(d.sigma0, closeTo(1.0, 1e-9));
      expect(d.thresholdOn, closeTo(13.0, 1e-9)); // 10 + 3*1
      expect(d.thresholdOff, closeTo(12.1, 1e-9)); // 10 + 0.7*3*1
    });

    test('no detection before calibration', () {
      final ContractionDetector d =
          ContractionDetector(calibrationDurationSamples: 10);
      for (int i = 0; i < 500; i++) {
        expect(d.processSample(i / fs, 1000.0), isFalse);
      }
      expect(d.contractions, isEmpty);
    });

    /// Feeds [ms] milliseconds of a constant envelope value starting at [t0].
    double feed(ContractionDetector d, double t0, int ms, double value) {
      for (int i = 0; i < ms; i++) {
        d.processSample(t0 + i / fs, value);
      }
      return t0 + ms / fs;
    }

    test('detects a contraction with correct start, duration and features', () {
      final ContractionDetector d = calibrated();
      double t = 10.0;
      t = feed(d, t, 500, 10.0); // rest
      t = feed(d, t, 1000, 50.0); // contraction starts at t = 10.5
      t = feed(d, t, 500, 10.0); // rest

      expect(d.contractions, hasLength(1));
      final e = d.contractions.single;
      expect(e.startSec, closeTo(10.5, 1e-9));
      expect(e.durationMs, closeTo(1000.0, 1.0));
      expect(e.peakRmsUv, 50.0);
      expect(e.meanRmsUv, closeTo(50.0, 1e-9));
      expect(d.isContractionActive, isFalse);
    });

    test('rejects bursts shorter than the minimum duration', () {
      final ContractionDetector d = calibrated();
      double t = 10.0;
      t = feed(d, t, 30, 50.0); // 30 ms < 50 ms
      t = feed(d, t, 500, 10.0);
      expect(d.contractions, isEmpty);
    });

    test('hysteresis: dipping between T_off and T_on does not split', () {
      final ContractionDetector d = calibrated(); // T_on 13, T_off 12.1
      double t = 10.0;
      t = feed(d, t, 300, 50.0);
      t = feed(d, t, 200, 12.5); // below T_on but above T_off
      t = feed(d, t, 300, 50.0);
      t = feed(d, t, 300, 10.0);
      expect(d.contractions, hasLength(1));
      expect(d.contractions.single.durationMs, closeTo(800.0, 1.0));
    });

    test('counts separate contractions', () {
      final ContractionDetector d = calibrated();
      double t = 10.0;
      for (int k = 0; k < 3; k++) {
        t = feed(d, t, 400, 40.0);
        t = feed(d, t, 400, 10.0);
      }
      expect(d.contractions.map((e) => e.index), <int>[1, 2, 3]);
    });
  });
}

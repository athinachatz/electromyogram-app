import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:emg_app/dsp/contraction_detector.dart';
import 'package:emg_app/dsp/rms.dart';

void main() {
  group('RunningRms', () {
    test('constant signal has RMS equal to its magnitude', () {
      final RunningRms rms = RunningRms(100)
        ..addAll(List<double>.filled(200, -3.0));
      expect(rms.current, 3.0);
    });

    test('sine of amplitude A has RMS A/sqrt(2) at every sample', () {
      // 1000 Hz sampling, 50 Hz sine, 100 ms window = 5 full periods,
      // so once the window is full every output must be A/sqrt(2).
      final RunningRms rms = RunningRms(100);
      for (int n = 0; n < 3000; n++) {
        final double out = rms.add(10.0 * sin(2 * pi * 50 * n / 1000));
        if (n >= 99) expect(out, closeTo(10.0 / sqrt(2), 1e-9));
      }
    });

    test('uses only the last N samples', () {
      final RunningRms rms = RunningRms(50)
        ..addAll(List<double>.filled(50, 100.0))
        ..addAll(List<double>.filled(50, 1.0));
      expect(rms.current, closeTo(1.0, 1e-12));
    });

    test('averages over what it has before the window fills', () {
      final RunningRms rms = RunningRms(100)..addAll(<double>[3, -3, 3]);
      expect(rms.current, 3.0);
    });

    test('empty window gives 0, reset empties it', () {
      expect(RunningRms(100).current, 0.0);
      final RunningRms rms = RunningRms(10)..addAll(<double>[5, 5, 5]);
      rms.reset();
      expect(rms.current, 0.0);
      expect(rms.add(2.0), 2.0);
    });

    test('no drift after a long run with large spikes', () {
      final Random rng = Random(2);
      final RunningRms rms = RunningRms(250);
      for (int n = 0; n < 200000; n++) {
        // Huge artifacts mixed with tiny noise stress the add/subtract.
        rms.add(n % 997 == 0 ? 1e5 : rng.nextDouble() * 2 - 1);
      }
      // Once the spikes have left the window, the result must be exact.
      rms.addAll(List<double>.filled(1000, 2.0));
      expect(rms.current, closeTo(2.0, 1e-12));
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

    test('invalidateCalibration discards thresholds and stops detecting', () {
      final ContractionDetector d = calibrated();
      d.invalidateCalibration();
      expect(d.isCalibrated, isFalse);
      expect(d.isCalibrating, isFalse);
      expect(d.thresholdOn, isNull);
      feed(d, 10.0, 500, 50.0);
      expect(d.contractions, isEmpty);
    });

    test('invalidateCalibration also stops a calibration in progress', () {
      final ContractionDetector d = ContractionDetector(
        calibrationDurationSamples: 4 * fs,
      )..startCalibration();
      feed(d, 0.0, 1000, 10.0); // 1 s of the 4 s
      d.invalidateCalibration();
      feed(d, 1.0, 4000, 10.0);
      expect(d.isCalibrated, isFalse);
    });
  });
}

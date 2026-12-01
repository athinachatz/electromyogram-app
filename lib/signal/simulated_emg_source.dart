import 'dart:async';
import 'dart:math';

import 'emg_source.dart';

/// Synthetic sEMG for developing and demoing the app without the hardware.
///
/// Background: 50 Hz mains interference + broadband noise.
/// Contraction: a noise-like burst (sEMG is a stochastic signal) shaped by a
/// trapezoidal envelope with 100 ms ramps.
/// Spike: a ~20 ms high-amplitude artefact, e.g. a cable being touched.
class SimulatedEmgSource implements EmgSource {
  SimulatedEmgSource({this.sampleRateHz = 1000, Random? rng})
      : _rng = rng ?? Random();

  @override
  final int sampleRateHz;

  @override
  String get name => 'Simulator';

  final Random _rng;
  final StreamController<List<double>> _controller =
      StreamController<List<double>>.broadcast();
  Timer? _timer;

  double _elapsedSeconds = 0.0;
  int _burstSamplesRemaining = 0;
  int _burstTotalSamples = 800;
  double _currentBurstAmpUv = 250.0;
  int _spikeSamplesRemaining = 0;

  @override
  Stream<List<double>> get samplesUv => _controller.stream;

  /// Starts a simulated contraction. Random duration (0.8–3 s) and amplitude
  /// (150–500 uV) unless given.
  void triggerContraction({double? amplitudeUv, int? durationMs}) {
    final int ms = durationMs ?? (800 + _rng.nextInt(2200));
    _burstTotalSamples = max(1, (ms * sampleRateHz / 1000).round());
    _burstSamplesRemaining = _burstTotalSamples;
    _currentBurstAmpUv = amplitudeUv ?? (150.0 + _rng.nextDouble() * 350.0);
  }

  /// Starts a short motion/cable artefact.
  void triggerSpike() {
    _spikeSamplesRemaining = max(1, (0.02 * sampleRateHz).round());
  }

  @override
  void start() {
    _timer?.cancel();
    const int tickMs = 20;
    final int samplesPerTick = (sampleRateHz * tickMs) ~/ 1000;

    _timer = Timer.periodic(const Duration(milliseconds: tickMs), (_) {
      final List<double> batch = List<double>.generate(
        samplesPerTick,
        (_) => _nextSample(),
      );
      _controller.add(batch);
    });
  }

  @override
  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    stop();
    _controller.close();
  }

  double _nextSample() {
    _elapsedSeconds += 1.0 / sampleRateHz;

    final double mainsNoise = 12.0 * sin(2 * pi * 50.0 * _elapsedSeconds);
    final double gaussianNoise =
        (_rng.nextDouble() + _rng.nextDouble() - 1.0) * 25.0;

    double burstSignal = 0.0;
    if (_burstSamplesRemaining > 0) {
      final double progress =
          1.0 - (_burstSamplesRemaining / max(1, _burstTotalSamples));
      _burstSamplesRemaining--;

      // Trapezoid: ramp up over the first 100 ms, plateau, ramp down over
      // the last 100 ms.
      final double rampFraction = min(0.5, 0.1 * sampleRateHz / _burstTotalSamples);
      final double envelope = min(
        1.0,
        min(progress / rampFraction, (1.0 - progress) / rampFraction),
      );
      burstSignal = _currentBurstAmpUv * envelope * _gaussian();
    }

    double spike = 0.0;
    if (_spikeSamplesRemaining > 0) {
      _spikeSamplesRemaining--;
      spike = 600.0 * (_rng.nextDouble() * 2.0 - 1.0);
    }

    return mainsNoise + gaussianNoise + burstSignal + spike;
  }

  /// Standard normal sample (Box–Muller).
  double _gaussian() {
    final double u1 = max(1e-12, _rng.nextDouble());
    final double u2 = _rng.nextDouble();
    return sqrt(-2.0 * log(u1)) * cos(2 * pi * u2);
  }
}

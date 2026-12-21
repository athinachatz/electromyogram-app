import 'dart:math';
import 'dart:typed_data';

/// Moving RMS with constant cost per sample, whatever the window length.
///
///   x_rms[n] = sqrt( (1/N) * sum_{k=0}^{N-1} x^2[n-k] )
///
/// It keeps the last N squared samples in a ring buffer and a running sum:
/// each new sample adds its square and subtracts the square that leaves the
/// window, so [add] is O(1) instead of O(N).
///
/// Before N samples have arrived it averages over the samples it has.
///
/// Subtracting floating-point numbers for a long time slowly accumulates
/// rounding error, so the sum is recomputed exactly from the ring every time
/// the ring wraps around (once every N samples: still O(1) on average).
class RunningRms {
  RunningRms(int windowSamples)
      : windowSamples = max(1, windowSamples),
        _squares = Float64List(max(1, windowSamples));

  /// Window length N, in samples.
  final int windowSamples;

  final Float64List _squares;
  int _next = 0; // where the next square goes
  int _count = 0; // samples in the window so far (≤ N)
  double _sumSq = 0.0;

  /// Adds one sample and returns the RMS of the window that ends at it.
  double add(double x) {
    final double sq = x * x;
    if (_count == windowSamples) {
      _sumSq -= _squares[_next]; // the oldest square leaves the window
    } else {
      _count++;
    }
    _squares[_next] = sq;
    _sumSq += sq;
    _next++;
    if (_next == windowSamples) {
      _next = 0;
      _resum();
    }
    return current;
  }

  /// RMS of the current window (0 if empty).
  double get current => _count == 0 ? 0.0 : sqrt(max(0.0, _sumSq) / _count);

  /// Feeds the given samples in order, e.g. to refill the window from the
  /// plot buffer after the window length changes.
  void addAll(Iterable<double> xs) {
    for (final double x in xs) {
      add(x);
    }
  }

  /// Empties the window.
  void reset() {
    _next = 0;
    _count = 0;
    _sumSq = 0.0;
  }

  void _resum() {
    double s = 0.0;
    for (int i = 0; i < _count; i++) {
      s += _squares[i];
    }
    _sumSq = s;
  }
}

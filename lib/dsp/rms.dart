import 'dart:math';

/// RMS envelope over the last [winSamples] values of [buffer] (Section B2):
///
///   x_rms[n] = sqrt( (1/N) * sum_{k=0}^{N-1} x^2[n-k] )
///
/// If the buffer holds fewer than [winSamples] values, the RMS is taken over
/// the samples that are available.
double computeRmsAtEnd(List<double> buffer, int winSamples) {
  final int len = buffer.length;
  if (len == 0) return 0.0;
  final int startIdx = max(0, len - winSamples);
  double sumSq = 0.0;
  for (int i = startIdx; i < len; i++) {
    final double v = buffer[i];
    sumSq += v * v;
  }
  return sqrt(sumSq / (len - startIdx));
}

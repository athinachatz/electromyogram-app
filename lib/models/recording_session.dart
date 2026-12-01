/// One saved recording (Section B4): metadata, detection parameters and the
/// full signal.
class RecordingSession {
  final String id;
  final DateTime timestamp;
  final String subjectCode; // Code only, never name (Section B4)
  final String muscleAndSide;
  final int sampleRateHz;
  final double durationSec;
  final int contractionCount;
  final double meanContractionDurationMs;
  final double? mu0;
  final double? sigma0;
  final double hFactor;
  final int rmsWindowMs;
  final List<double> timeSec;
  final List<double> rawUv;
  final List<double> rmsUv;
  final List<bool> isContraction;

  RecordingSession({
    required this.id,
    required this.timestamp,
    required this.subjectCode,
    required this.muscleAndSide,
    required this.sampleRateHz,
    required this.durationSec,
    required this.contractionCount,
    required this.meanContractionDurationMs,
    required this.mu0,
    required this.sigma0,
    required this.hFactor,
    required this.rmsWindowMs,
    required this.timeSec,
    required this.rawUv,
    required this.rmsUv,
    required this.isContraction,
  });

  String toCsvString() {
    final StringBuffer sb = StringBuffer();
    sb.writeln('# Session ID: $id');
    sb.writeln('# Timestamp: ${timestamp.toIso8601String()}');
    sb.writeln('# Subject Code: $subjectCode');
    sb.writeln('# Muscle & Side: $muscleAndSide');
    sb.writeln('# Sample Rate (Hz): $sampleRateHz');
    sb.writeln('# Duration (s): ${durationSec.toStringAsFixed(3)}');
    sb.writeln('# Contraction Count: $contractionCount');
    sb.writeln(
      '# Mean Contraction Duration (ms): ${meanContractionDurationMs.toStringAsFixed(1)}',
    );
    sb.writeln('# mu0 (uV): ${_mu0Str()}');
    sb.writeln('# sigma0 (uV): ${_sigma0Str()}');
    sb.writeln('# h factor: ${hFactor.toStringAsFixed(2)}');
    sb.writeln('# RMS window (ms): $rmsWindowMs');
    sb.writeln('time_s,emg_raw_uv,emg_rms_uv,contraction_active');

    final int n = timeSec.length;
    for (int i = 0; i < n; i++) {
      final double t = timeSec[i];
      final double raw = i < rawUv.length ? rawUv[i] : 0.0;
      final double rms = i < rmsUv.length ? rmsUv[i] : 0.0;
      final int active =
          (i < isContraction.length && isContraction[i]) ? 1 : 0;
      sb.writeln(
        '${t.toStringAsFixed(4)},${raw.toStringAsFixed(3)},${rms.toStringAsFixed(3)},$active',
      );
    }
    return sb.toString();
  }

  String _mu0Str() => mu0 != null ? mu0!.toStringAsFixed(3) : 'NA';
  String _sigma0Str() => sigma0 != null ? sigma0!.toStringAsFixed(3) : 'NA';
}

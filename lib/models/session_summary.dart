/// Everything about a saved session except the signal itself (Section B4).
///
/// Small enough to load for every session when the history opens; the
/// signal is loaded only when needed (e.g. CSV export).
class SessionSummary {
  const SessionSummary({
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
    required this.sampleCount,
  });

  /// Bump when the stored format changes, so old files can still be read.
  static const int formatVersion = 1;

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
  final int sampleCount;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'formatVersion': formatVersion,
        'id': id,
        'timestamp': timestamp.toIso8601String(),
        'subjectCode': subjectCode,
        'muscleAndSide': muscleAndSide,
        'sampleRateHz': sampleRateHz,
        'durationSec': durationSec,
        'contractionCount': contractionCount,
        'meanContractionDurationMs': meanContractionDurationMs,
        'mu0': mu0,
        'sigma0': sigma0,
        'hFactor': hFactor,
        'rmsWindowMs': rmsWindowMs,
        'sampleCount': sampleCount,
      };

  factory SessionSummary.fromJson(Map<String, dynamic> j) => SessionSummary(
        id: j['id'] as String,
        timestamp: DateTime.parse(j['timestamp'] as String),
        subjectCode: j['subjectCode'] as String,
        muscleAndSide: j['muscleAndSide'] as String,
        sampleRateHz: j['sampleRateHz'] as int,
        durationSec: (j['durationSec'] as num).toDouble(),
        contractionCount: j['contractionCount'] as int,
        meanContractionDurationMs:
            (j['meanContractionDurationMs'] as num).toDouble(),
        mu0: (j['mu0'] as num?)?.toDouble(),
        sigma0: (j['sigma0'] as num?)?.toDouble(),
        hFactor: (j['hFactor'] as num).toDouble(),
        rmsWindowMs: j['rmsWindowMs'] as int,
        sampleCount: j['sampleCount'] as int,
      );
}

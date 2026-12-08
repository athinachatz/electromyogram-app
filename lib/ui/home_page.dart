import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../dsp/contraction_detector.dart';
import '../dsp/rms.dart';
import '../models/recording_session.dart';
import '../models/session_summary.dart';
import '../signal/simulated_emg_source.dart';
import '../storage/csv_exporter.dart';
import '../storage/session_repository.dart';
import 'history_sheet.dart';
import 'widgets/contraction_list.dart';
import 'widgets/emg_chart.dart';
import 'widgets/envelope_chart.dart';

class EmgHomePage extends StatefulWidget {
  const EmgHomePage({super.key});

  @override
  State<EmgHomePage> createState() => _EmgHomePageState();
}

class _EmgHomePageState extends State<EmgHomePage> {
  static const int sampleRateHz = 1000;
  static const double windowSeconds = 5.0;
  static final int maxPlotSamples = (sampleRateHz * windowSeconds).toInt();
  static const int maxRecordedSamples = 120 * sampleRateHz; // up to 2 min/session
  static const int calibrationDurationSamples = 4 * sampleRateHz;
  static const double minContractionDurationMs = 50.0;

  // Rolling plot buffers (5s)
  final List<double> _plotRawUv = <double>[];
  final List<double> _plotRmsUv = <double>[];
  final List<double> _plotTimeSec = <double>[];

  // Full session recording buffers
  bool _isRecording = false;
  DateTime? _recordingStartTime;
  final List<double> _recTimeSec = <double>[];
  final List<double> _recRawUv = <double>[];
  final List<double> _recRmsUv = <double>[];
  final List<bool> _recActive = <bool>[];

  // Saved sessions history (summaries only; signals stay on disk until needed)
  final SessionRepository _repository = SessionRepository();
  final List<SessionSummary> _sessions = <SessionSummary>[];
  bool _isSaving = false;

  // Signal source and detection
  final SimulatedEmgSource _source =
      SimulatedEmgSource(sampleRateHz: sampleRateHz);
  StreamSubscription<List<double>>? _subscription;
  final ContractionDetector _detector = ContractionDetector(
    calibrationDurationSamples: calibrationDurationSamples,
    minContractionDurationMs: minContractionDurationMs,
  );

  bool _isRunning = true;

  /// Time comes from the sample count, not the wall clock, so it stays
  /// exact even if batches arrive late.
  int _sampleCounter = 0;
  double get _elapsedSeconds => _sampleCounter / sampleRateHz;

  // Session metadata (coded subject ID only, no names)
  final TextEditingController _subjectCodeController =
      TextEditingController(text: 'SUB-01');
  String _selectedMuscleSide = 'Biceps — Right';
  static const List<String> _muscleSideOptions = <String>[
    'Biceps — Right',
    'Biceps — Left',
    'Forearm Flexors — Right',
    'Forearm Flexors — Left',
  ];

  // Adjustable detection parameters (h lives in the detector)
  int _rmsWindowMs = 100;

  @override
  void initState() {
    super.initState();
    _subscription = _source.samplesUv.listen(_onSamples);
    _source.start();
    _loadSessions();
  }

  Future<void> _loadSessions() async {
    try {
      final List<SessionSummary> saved = await _repository.listSummaries();
      if (!mounted) return;
      setState(() {
        _sessions
          ..clear()
          ..addAll(saved);
      });
    } catch (e) {
      _showMessage('Could not load saved sessions: $e');
    }
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _source.dispose();
    _subjectCodeController.dispose();
    super.dispose();
  }

  int get _rmsWindowSamples =>
      max(1, ((_rmsWindowMs / 1000.0) * sampleRateHz).round());

  // ---------------------------------------------------------------------------
  // Processing: every sample goes through RMS + detection.
  // ---------------------------------------------------------------------------

  void _onSamples(List<double> batch) {
    if (!_isRunning || !mounted) return;

    final int winSamples = _rmsWindowSamples;
    final int contractionsBefore = _detector.contractions.length;

    for (final double rawUv in batch) {
      _sampleCounter++;
      final double tSec = _elapsedSeconds;

      _plotRawUv.add(rawUv);
      _plotTimeSec.add(tSec);
      final double rmsUv = computeRmsAtEnd(_plotRawUv, winSamples);
      _plotRmsUv.add(rmsUv);

      final bool active = _detector.processSample(tSec, rmsUv);

      if (_isRecording && _recTimeSec.length < maxRecordedSamples) {
        _recTimeSec.add(tSec);
        _recRawUv.add(rawUv);
        _recRmsUv.add(rmsUv);
        _recActive.add(active);
      }
    }

    final int excess = _plotRawUv.length - maxPlotSamples;
    if (excess > 0) {
      _plotRawUv.removeRange(0, excess);
      _plotRmsUv.removeRange(0, excess);
      _plotTimeSec.removeRange(0, excess);
    }

    // B3.5: haptic feedback when a new contraction is confirmed.
    if (_detector.contractions.length > contractionsBefore) {
      HapticFeedback.mediumImpact();
    }

    if (_isRecording && _recTimeSec.length >= maxRecordedSamples) {
      _saveCurrentSession(reachedLimit: true);
      return;
    }

    setState(() {});
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  void _toggleRunning() {
    setState(() {
      _isRunning = !_isRunning;
      if (_isRunning) {
        _source.start();
      } else {
        _source.stop();
      }
    });
  }

  void _startCalibration() {
    setState(() {
      _detector.startCalibration();
    });
  }

  void _toggleRecording() {
    if (!_isRecording) {
      setState(() {
        _isRecording = true;
        _recordingStartTime = DateTime.now();
        _recTimeSec.clear();
        _recRawUv.clear();
        _recRmsUv.clear();
        _recActive.clear();
        _detector.resetDetectionState();
      });
    } else {
      _saveCurrentSession();
    }
  }

  void _saveCurrentSession({bool reachedLimit = false}) {
    final contractions = _detector.contractions;
    final String code = _subjectCodeController.text.trim().isEmpty
        ? 'ANON-01'
        : _subjectCodeController.text.trim();
    final double durationSec = _recTimeSec.length >= 2
        ? max(0.0, _recTimeSec.last - _recTimeSec.first)
        : 0.0;
    final double meanDurMs = contractions.isNotEmpty
        ? contractions.map((e) => e.durationMs).reduce((a, b) => a + b) /
            contractions.length
        : 0.0;

    final RecordingSession session = RecordingSession(
      id: 'SES-${DateTime.now().millisecondsSinceEpoch}',
      timestamp: _recordingStartTime ?? DateTime.now(),
      subjectCode: code,
      muscleAndSide: _selectedMuscleSide,
      sampleRateHz: sampleRateHz,
      durationSec: durationSec,
      contractionCount: contractions.length,
      meanContractionDurationMs: meanDurMs,
      mu0: _detector.mu0,
      sigma0: _detector.sigma0,
      hFactor: _detector.hFactor,
      rmsWindowMs: _rmsWindowMs,
      timeSec: List<double>.from(_recTimeSec),
      rawUv: List<double>.from(_recRawUv),
      rmsUv: List<double>.from(_recRmsUv),
      isContraction: List<bool>.from(_recActive),
    );

    setState(() {
      _isRecording = false;
      _isSaving = true;
    });
    _persistSession(session, reachedLimit: reachedLimit);
  }

  /// Writes the session to the phone's storage, then adds it to the history.
  Future<void> _persistSession(
    RecordingSession session, {
    required bool reachedLimit,
  }) async {
    try {
      final SessionSummary summary = await _repository.save(session);
      if (!mounted) return;
      setState(() => _sessions.insert(0, summary));
      _showMessage(
        '${reachedLimit ? 'Max session length reached. ' : ''}'
        'Saved session ${session.id} (${session.contractionCount} contractions)',
      );
    } catch (e) {
      _showMessage('Saving session ${session.id} failed: $e');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _exportSessionCsv(SessionSummary summary) async {
    try {
      final RecordingSession session = await _repository.load(summary);
      await CsvExporter.shareSession(session);
    } catch (e) {
      _showMessage('CSV export failed: $e');
    }
  }

  Future<void> _deleteSession(SessionSummary summary) async {
    try {
      await _repository.delete(summary.id);
      if (!mounted) return;
      setState(() => _sessions.removeWhere((s) => s.id == summary.id));
    } catch (e) {
      _showMessage('Deleting session failed: $e');
    }
  }

  void _openHistorySheet() {
    showHistorySheet(
      context,
      sessions: _sessions,
      onExport: _exportSessionCsv,
      onDelete: _deleteSession,
    );
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final double tEnd = max(
      windowSeconds,
      _plotTimeSec.isNotEmpty ? _plotTimeSec.last : 0.0,
    );
    final double tStart = tEnd - windowSeconds;

    return Scaffold(
      appBar: AppBar(
        title: const Text('sEMG Monitor'),
        actions: [
          IconButton(
            tooltip: 'Session history',
            onPressed: _openHistorySheet,
            icon: Badge(
              isLabelVisible: _sessions.isNotEmpty,
              label: Text('${_sessions.length}'),
              child: const Icon(Icons.history),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            _buildStatusCard(theme),
            const SizedBox(height: 12),
            Text('EMG signal (µV at electrodes)',
                style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            SizedBox(
              height: 170,
              child: EmgChart(
                timeSec: _plotTimeSec,
                valuesUv: _plotRawUv,
                minX: tStart,
                maxX: tEnd,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'RMS envelope ($_rmsWindowMs ms window) — '
              'red: T_on, green: T_off',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 150,
              child: EnvelopeChart(
                timeSec: _plotTimeSec,
                rmsUv: _plotRmsUv,
                minX: tStart,
                maxX: tEnd,
                thresholdOn: _detector.thresholdOn,
                thresholdOff: _detector.thresholdOff,
                contractions: _detector.contractions,
              ),
            ),
            const SizedBox(height: 12),
            _buildControls(),
            const Divider(height: 24),
            _buildParameters(theme),
            const Divider(height: 24),
            _buildSessionMetadata(),
            const Divider(height: 24),
            Text('Recent contractions', style: theme.textTheme.titleSmall),
            ContractionList(contractions: _detector.contractions),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusCard(ThemeData theme) {
    final bool active = _detector.isContractionActive;
    final double? mu0 = _detector.mu0;
    final double? sigma0 = _detector.sigma0;

    Widget calibrationInfo;
    if (_detector.isCalibrating) {
      calibrationInfo = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Calibrating — keep the muscle relaxed…'),
          const SizedBox(height: 4),
          LinearProgressIndicator(value: _detector.calibrationProgress),
        ],
      );
    } else if (mu0 != null && sigma0 != null) {
      calibrationInfo = Text(
        'μ₀ = ${mu0.toStringAsFixed(1)} µV   σ₀ = ${sigma0.toStringAsFixed(1)} µV\n'
        'T_on = ${_detector.thresholdOn!.toStringAsFixed(1)} µV   '
        'T_off = ${_detector.thresholdOff!.toStringAsFixed(1)} µV',
        style: theme.textTheme.bodySmall,
      );
    } else {
      calibrationInfo = Text(
        'Not calibrated — press "Calibrate" and relax for 4 s.',
        style: theme.textTheme.bodySmall
            ?.copyWith(color: theme.colorScheme.error),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.sensors,
                        size: 16,
                        color: _isRunning ? Colors.green : Colors.grey,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${_source.name} • ${_isRunning ? 'streaming' : 'paused'}',
                        style: theme.textTheme.labelMedium,
                      ),
                      if (_isRecording) ...[
                        const SizedBox(width: 8),
                        const Icon(Icons.fiber_manual_record,
                            size: 14, color: Colors.red),
                        Text(
                          ' REC ${(_recTimeSec.length / sampleRateHz).toStringAsFixed(0)} s',
                          style: theme.textTheme.labelMedium
                              ?.copyWith(color: Colors.red),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  calibrationInfo,
                ],
              ),
            ),
            const SizedBox(width: 12),
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: active
                    ? Colors.orange
                    : theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  Text(
                    '${_detector.contractions.length}',
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: active ? Colors.white : null,
                    ),
                  ),
                  Text(
                    'contractions',
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: active ? Colors.white : null),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Buttons sit in fixed slots (Expanded), so nothing moves when a label
  /// changes, e.g. "Start Session" -> "Stop & Save" during an experiment.
  Widget _buildControls() {
    const Widget gap = SizedBox(width: 8);
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: _toggleRunning,
                icon: Icon(_isRunning ? Icons.pause : Icons.play_arrow),
                label: Text(_isRunning ? 'Pause' : 'Resume'),
              ),
            ),
            gap,
            Expanded(
              child: OutlinedButton.icon(
                onPressed: (_detector.isCalibrating || !_isRunning)
                    ? null
                    : _startCalibration,
                icon: const Icon(Icons.tune),
                label: const Text('Calibrate'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: (_isRunning && !_isSaving) ? _toggleRecording : null,
            style: _isRecording
                ? FilledButton.styleFrom(backgroundColor: Colors.red)
                : null,
            icon: Icon(_isRecording ? Icons.stop : Icons.fiber_manual_record),
            label: Text(_isSaving
                ? 'Saving…'
                : (_isRecording ? 'Stop & Save' : 'Start Session')),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed:
                    _isRunning ? () => _source.triggerContraction() : null,
                icon: const Icon(Icons.fitness_center),
                label: const Text('Sim. contraction'),
              ),
            ),
            gap,
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isRunning ? _source.triggerSpike : null,
                icon: const Icon(Icons.bolt),
                label: const Text('Sim. spike'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildParameters(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Detection parameters', style: theme.textTheme.titleSmall),
        Row(
          children: [
            SizedBox(
              width: 120,
              child: Text('h = ${_detector.hFactor.toStringAsFixed(1)}'),
            ),
            Expanded(
              child: Slider(
                value: _detector.hFactor,
                min: 1.0,
                max: 6.0,
                divisions: 10,
                label: _detector.hFactor.toStringAsFixed(1),
                onChanged: (double v) =>
                    setState(() => _detector.hFactor = v),
              ),
            ),
          ],
        ),
        Row(
          children: [
            SizedBox(
              width: 120,
              child: Text('RMS win = $_rmsWindowMs ms'),
            ),
            Expanded(
              child: Slider(
                value: _rmsWindowMs.toDouble(),
                min: 50,
                max: 250,
                divisions: 20,
                label: '$_rmsWindowMs ms',
                onChanged: (double v) =>
                    setState(() => _rmsWindowMs = v.round()),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSessionMetadata() {
    return Column(
      children: [
        TextField(
          controller: _subjectCodeController,
          enabled: !_isRecording,
          decoration: const InputDecoration(
            labelText: 'Subject code',
            helperText: 'Use a code only — never a name',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _selectedMuscleSide,
          decoration: const InputDecoration(
            labelText: 'Muscle & side',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          items: _muscleSideOptions
              .map((String m) =>
                  DropdownMenuItem<String>(value: m, child: Text(m)))
              .toList(),
          onChanged: _isRecording
              ? null
              : (String? v) {
                  if (v != null) setState(() => _selectedMuscleSide = v);
                },
        ),
      ],
    );
  }
}

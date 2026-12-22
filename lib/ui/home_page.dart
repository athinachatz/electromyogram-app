import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../ble/ble_emg_source.dart';
import '../dsp/contraction_detector.dart';
import '../dsp/rms.dart';
import '../models/recording_session.dart';
import '../models/session_summary.dart';
import '../models/subject.dart';
import '../signal/emg_source.dart';
import '../signal/simulated_emg_source.dart';
import '../storage/csv_exporter.dart';
import '../storage/session_repository.dart';
import '../storage/subject_repository.dart';
import 'history_sheet.dart';
import 'scan_page.dart';
import 'subject_sheet.dart';
import 'widgets/contraction_list.dart';
import 'widgets/emg_chart.dart';
import 'widgets/envelope_chart.dart';

class EmgHomePage extends StatefulWidget {
  const EmgHomePage({super.key});

  @override
  State<EmgHomePage> createState() => _EmgHomePageState();
}

class _EmgHomePageState extends State<EmgHomePage> {
  static const double windowSeconds = 5.0;
  static const int maxRecordedSeconds = 120; // up to 2 min/session
  static const int calibrationSeconds = 4;
  static const double minContractionDurationMs = 50.0;

  /// Comes from the active source: 1000 Hz for the simulator, whatever the
  /// device reports in its config for BLE.
  int get sampleRateHz => _source.sampleRateHz;
  int get maxPlotSamples => (sampleRateHz * windowSeconds).toInt();
  int get maxRecordedSamples => maxRecordedSeconds * sampleRateHz;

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

  /// False until the saved sessions are read: before that the per-subject
  /// session count is unknown, so recording cannot start.
  bool _historyLoaded = false;

  // Signal source (simulator or BLE device) and detection
  EmgSource _source = SimulatedEmgSource(sampleRateHz: 1000);
  StreamSubscription<List<double>>? _subscription;
  late ContractionDetector _detector = _newDetector(hFactor: 3.0);

  ContractionDetector _newDetector({required double hFactor}) =>
      ContractionDetector(
        calibrationDurationSamples: calibrationSeconds * sampleRateHz,
        minContractionDurationMs: minContractionDurationMs,
        hFactor: hFactor,
      );

  bool _isRunning = true;

  /// Time comes from the sample count, not the wall clock, so it stays
  /// exact even if batches arrive late.
  int _sampleCounter = 0;
  double get _elapsedSeconds => _sampleCounter / sampleRateHz;

  // Session metadata (coded subject ID only, no names)
  final SubjectRepository _subjectRepository = SubjectRepository();
  final List<String> _subjects = <String>['SUB-01'];
  String _selectedSubject = 'SUB-01';
  List<SessionSummary> get _subjectSessions =>
      sessionsOf(_sessions, _selectedSubject);

  String _selectedMuscleSide = 'Biceps — Right';
  static const List<String> _muscleSideOptions = <String>[
    'Biceps — Right',
    'Biceps — Left',
    'Forearm Flexors — Right',
    'Forearm Flexors — Left',
  ];

  // Adjustable detection parameters (h lives in the detector)
  int _rmsWindowMs = 100;

  /// Running RMS over every incoming sample (O(1) per sample).
  late RunningRms _rms = RunningRms(_rmsWindowSamples);

  /// Why the calibration was discarded (RMS window or subject changed), for
  /// the status card. Null if it was not.
  String? _recalibrationReason;

  /// Discards the calibration, if there is one, and tells the user why.
  void _discardCalibration(String reason) {
    if (!_detector.isCalibrated && !_detector.isCalibrating) return;
    setState(() {
      _detector.invalidateCalibration();
      _recalibrationReason = reason;
    });
    _showMessage('$reason — calibrate again.');
  }

  /// Changes the RMS window. Locked while recording, so a whole session uses
  /// one window, the one stored with it.
  ///
  /// μ₀ and σ₀ describe the envelope of the window used during calibration.
  /// A different window gives a different envelope (a shorter window is
  /// noisier, so σ₀ grows), so the old thresholds would be wrong: the
  /// calibration is discarded and the user is asked to calibrate again.
  void _setRmsWindowMs(int ms) {
    if (_isRecording || ms == _rmsWindowMs) return;
    setState(() {
      _rmsWindowMs = ms;
      // Refill the new window from the most recent raw samples, so the
      // envelope continues smoothly instead of restarting from zero.
      final int n = _rmsWindowSamples;
      _rms = RunningRms(n)
        ..addAll(_plotRawUv.skip(max(0, _plotRawUv.length - n)));
    });
    // Shown once: while dragging, later changes find no calibration left.
    _discardCalibration('RMS window changed');
  }

  @override
  void initState() {
    super.initState();
    _subscription = _source.samplesUv.listen(_onSamples);
    _source.start();
    _loadSessions();
  }

  // ---------------------------------------------------------------------------
  // Signal source switching (B1)
  // ---------------------------------------------------------------------------

  /// Replaces the active source. Plot, time axis and calibration restart,
  /// because thresholds from one source do not apply to another.
  void _switchSource(EmgSource next) {
    _subscription?.cancel();
    final EmgSource old = _source;
    if (old is BleEmgSource) old.linkState.removeListener(_onLinkStateChanged);
    old.dispose();

    setState(() {
      _source = next;
      _plotRawUv.clear();
      _plotRmsUv.clear();
      _plotTimeSec.clear();
      _sampleCounter = 0;
      _detector = _newDetector(hFactor: _detector.hFactor);
      _recalibrationReason = null;
      // New source, possibly a different fs: rebuild the RMS window.
      _rms = RunningRms(_rmsWindowSamples);
    });

    if (next is BleEmgSource) next.linkState.addListener(_onLinkStateChanged);
    _subscription = next.samplesUv.listen(_onSamples);
    if (_isRunning) next.start();
  }

  void _onLinkStateChanged() {
    final EmgSource s = _source;
    if (s is! BleEmgSource || !mounted) return;
    if (s.linkState.value == BleLinkState.disconnected) {
      _showMessage('Lost the connection to ${s.name}.');
    }
    setState(() {});
  }

  Future<void> _connectDevice() async {
    final BleEmgSource? source = await Navigator.of(context).push(
      MaterialPageRoute<BleEmgSource>(builder: (_) => const ScanPage()),
    );
    if (source == null || !mounted) return;
    _switchSource(source);
    _showMessage(
      'Connected to ${source.name} '
      '(${source.config.sampleRateHz} Hz, gain ${source.config.gain.toStringAsFixed(0)}). '
      'Calibrate before detecting.',
    );
  }

  Future<void> _disconnectDevice() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('Disconnect device?'),
        content: Text('Disconnect from ${_source.name} and switch back to '
            'the simulator?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dctx).pop(true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      _switchSource(SimulatedEmgSource(sampleRateHz: 1000));
    }
  }

  /// Loads the saved sessions and subjects. Codes found only in sessions are
  /// added to the subjects, so every recording can be reached.
  Future<void> _loadSessions() async {
    try {
      final List<SessionSummary> saved = await _repository.listSummaries();
      final stored = await _subjectRepository.load();
      if (!mounted) return;
      final Set<String> codes = <String>{
        ...stored.codes,
        for (final SessionSummary s in saved) s.subjectCode,
      };
      if (codes.isEmpty) codes.add('SUB-01');
      setState(() {
        _sessions
          ..clear()
          ..addAll(saved);
        _subjects
          ..clear()
          ..addAll(codes.toList()..sort());
        _selectedSubject = codes.contains(stored.selected)
            ? stored.selected!
            : _subjects.first;
        _historyLoaded = true;
      });
    } catch (e) {
      _showMessage('Could not load saved sessions: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Subjects (B4)
  // ---------------------------------------------------------------------------

  void _openSubjectSheet() {
    showSubjectSheet(
      context,
      subjects: () => _subjects,
      selected: () => _selectedSubject,
      sessionCount: (code) => sessionsOf(_sessions, code).length,
      onSelect: _selectSubject,
      onAdd: (code) {
        setState(() => _subjects
          ..add(code)
          ..sort());
        _selectSubject(code);
      },
      onRemove: (code) {
        setState(() => _subjects.remove(code));
        if (code == _selectedSubject) {
          _selectSubject(_subjects.first);
        } else {
          _saveSubjects();
        }
      },
    );
  }

  /// Another person has another rest level, so the calibration of the
  /// previous subject must not be used for the new one.
  void _selectSubject(String code) {
    if (code == _selectedSubject) return;
    setState(() => _selectedSubject = code);
    _discardCalibration('Subject changed');
    _saveSubjects();
  }

  Future<void> _saveSubjects() async {
    try {
      await _subjectRepository.save(_subjects, _selectedSubject);
    } catch (e) {
      _showMessage('Could not save the subject list: $e');
    }
  }

  Future<void> _showSessionLimitDialog() async {
    final bool? open = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('Session limit reached'),
        content: Text(
          '$_selectedSubject already has ${_subjectSessions.length} sessions '
          '(limit: $maxSessionsPerSubject).\n\n'
          'Export the ones you need as CSV and delete at least one to record '
          'again. Nothing is deleted automatically.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dctx).pop(true),
            child: const Text('Open sessions'),
          ),
        ],
      ),
    );
    if (open == true && mounted) _openHistorySheet();
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  void dispose() {
    _subscription?.cancel();
    final EmgSource s = _source;
    if (s is BleEmgSource) s.linkState.removeListener(_onLinkStateChanged);
    _source.dispose();
    super.dispose();
  }

  int get _rmsWindowSamples =>
      max(1, ((_rmsWindowMs / 1000.0) * sampleRateHz).round());

  // ---------------------------------------------------------------------------
  // Processing: every sample goes through RMS + detection.
  // ---------------------------------------------------------------------------

  void _onSamples(List<double> batch) {
    if (!_isRunning || !mounted) return;

    final int contractionsBefore = _detector.contractions.length;

    for (final double rawUv in batch) {
      _sampleCounter++;
      final double tSec = _elapsedSeconds;

      _plotRawUv.add(rawUv);
      _plotTimeSec.add(tSec);
      final double rmsUv = _rms.add(rawUv);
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
      _recalibrationReason = null;
    });
  }

  void _toggleRecording() {
    if (!_isRecording) {
      if (isSessionLimitReached(_sessions, _selectedSubject)) {
        _showSessionLimitDialog();
        return;
      }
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
      subjectCode: _selectedSubject,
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
      subjectCode: _selectedSubject,
      sessionsOfSubject: () => _subjectSessions,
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
          // B1: connect to / disconnect from the sEMG device. Disabled while
          // recording so that one session never mixes two sources.
          if (_source is BleEmgSource)
            IconButton(
              tooltip: 'Disconnect device',
              onPressed: _isRecording ? null : _disconnectDevice,
              icon: const Icon(Icons.bluetooth_connected),
            )
          else
            IconButton(
              tooltip: 'Connect device',
              onPressed: _isRecording ? null : _connectDevice,
              icon: const Icon(Icons.bluetooth_searching),
            ),
          IconButton(
            tooltip: 'Session history',
            onPressed: _openHistorySheet,
            icon: Badge(
              isLabelVisible: _subjectSessions.isNotEmpty,
              label: Text('${_subjectSessions.length}'),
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
    final EmgSource src = _source;
    final BleEmgSource? ble = src is BleEmgSource ? src : null;

    // B1: connection status indicator.
    final String linkText;
    final Color linkColor;
    switch (ble?.linkState.value) {
      case BleLinkState.reconnecting:
        linkText = 'reconnecting…';
        linkColor = Colors.orange;
      case BleLinkState.disconnected:
        linkText = 'disconnected';
        linkColor = Colors.red;
      case BleLinkState.connected:
      case null:
        linkText = _isRunning
            ? (ble == null ? 'streaming' : 'connected, streaming')
            : 'paused';
        linkColor = _isRunning ? Colors.green : Colors.grey;
    }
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
        _recalibrationReason != null
            ? '$_recalibrationReason — press "Calibrate" '
                'and relax for 4 s to compute new thresholds.'
            : 'Not calibrated — press "Calibrate" and relax for 4 s.',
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
                        color: linkColor,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          '${_source.name} • $linkText',
                          style: theme.textTheme.labelMedium,
                          overflow: TextOverflow.ellipsis,
                        ),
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
                  if (ble != null && ble.lostSamples > 0)
                    Text(
                      'Lost packets: ${ble.lostSamples} samples '
                      '(${(ble.lostSamples / sampleRateHz).toStringAsFixed(2)} s, '
                      'filled with 0 µV)',
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: Colors.orange.shade800),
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
    final EmgSource src = _source;
    final SimulatedEmgSource? sim = src is SimulatedEmgSource ? src : null;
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
            onPressed: (_isRunning && !_isSaving && _historyLoaded)
                ? _toggleRecording
                : null,
            style: _isRecording
                ? FilledButton.styleFrom(backgroundColor: Colors.red)
                : null,
            icon: Icon(_isRecording ? Icons.stop : Icons.fiber_manual_record),
            label: Text(_isSaving
                ? 'Saving…'
                : (_isRecording ? 'Stop & Save' : 'Start Session')),
          ),
        ),
        if (sim != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed:
                      _isRunning ? () => sim.triggerContraction() : null,
                  icon: const Icon(Icons.fitness_center),
                  label: const Text('Sim. contraction'),
                ),
              ),
              gap,
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isRunning ? sim.triggerSpike : null,
                  icon: const Icon(Icons.bolt),
                  label: const Text('Sim. spike'),
                ),
              ),
            ],
          ),
        ],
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
                // Locked while recording, so a session uses one RMS window
                // (the one saved with it). null greys the slider out.
                onChanged: _isRecording
                    ? null
                    : (double v) => _setRmsWindowMs(v.round()),
              ),
            ),
            if (_isRecording)
              const Icon(Icons.lock_outline, size: 18),
          ],
        ),
      ],
    );
  }

  Widget _buildSessionMetadata() {
    return Column(
      children: [
        // Locked while recording, so a session belongs to one subject.
        InkWell(
          onTap: (_isRecording || !_historyLoaded) ? null : _openSubjectSheet,
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: 'Subject',
              helperText: '${_subjectSessions.length}/$maxSessionsPerSubject '
                  'sessions saved',
              border: const OutlineInputBorder(),
              isDense: true,
              enabled: !_isRecording,
              suffixIcon: const Icon(Icons.arrow_drop_down),
            ),
            child: Text(_selectedSubject),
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

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../models/recording_session.dart';
import '../models/session_summary.dart';

/// Stores sessions on the phone, in the app's private folder (Section B4:
/// data stays on the device; other apps cannot read it).
///
/// Each session is two files in `<app documents>/sessions/`:
///   `<id>.json`  the [SessionSummary] (small, read for the history list)
///   `<id>.bin`   the signal, little-endian, n = sampleCount:
///                  n x Float64  time (s)
///                  n x Float32  raw EMG (uV)
///                  n x Float32  RMS envelope (uV)
///                  n x Uint8    contraction active (0/1)
///
/// The .bin is written before the .json, and each through a temporary file
/// that is then renamed, so a session only appears in the list once it is
/// completely on disk.
class SessionRepository {
  SessionRepository({Future<Directory> Function()? baseDirectory})
      : _baseDirectory = baseDirectory ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _baseDirectory;
  Directory? _dir;

  static const int bytesPerSample = 8 + 4 + 4 + 1;

  Future<Directory> _sessionsDir() async {
    if (_dir != null) return _dir!;
    final Directory base = await _baseDirectory();
    final Directory dir = Directory('${base.path}${Platform.pathSeparator}sessions');
    await dir.create(recursive: true);
    return _dir = dir;
  }

  Future<File> _file(String id, String ext) async {
    final Directory dir = await _sessionsDir();
    return File('${dir.path}${Platform.pathSeparator}$id.$ext');
  }

  /// Writes [session] to disk and returns its summary.
  Future<SessionSummary> save(RecordingSession session) async {
    final SessionSummary summary = session.summary;
    await _writeAtomic(await _file(session.id, 'bin'), encodeSignal(session));
    await _writeAtomic(
      await _file(session.id, 'json'),
      utf8.encode(const JsonEncoder.withIndent('  ').convert(summary.toJson())),
    );
    return summary;
  }

  /// Summaries of all saved sessions, newest first. Unreadable files are
  /// skipped rather than breaking the whole list.
  Future<List<SessionSummary>> listSummaries() async {
    final Directory dir = await _sessionsDir();
    final List<SessionSummary> result = <SessionSummary>[];
    await for (final FileSystemEntity f in dir.list()) {
      if (f is! File || !f.path.endsWith('.json')) continue;
      try {
        final Object? decoded = jsonDecode(await f.readAsString());
        result.add(SessionSummary.fromJson(decoded! as Map<String, dynamic>));
      } catch (_) {
        // Corrupt or foreign file: ignore it.
      }
    }
    result.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return result;
  }

  /// Loads the full session, signal included.
  Future<RecordingSession> load(SessionSummary summary) async {
    final Uint8List bytes = await (await _file(summary.id, 'bin')).readAsBytes();
    return decodeSignal(summary, bytes);
  }

  Future<void> delete(String id) async {
    for (final String ext in <String>['bin', 'json']) {
      final File f = await _file(id, ext);
      if (await f.exists()) await f.delete();
    }
  }

  static Future<void> _writeAtomic(File target, List<int> bytes) async {
    final File tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(target.path);
  }

  // ---------------------------------------------------------------------------
  // Binary signal format
  // ---------------------------------------------------------------------------

  static Uint8List encodeSignal(RecordingSession s) {
    final int n = s.timeSec.length;
    final ByteData data = ByteData(n * bytesPerSample);
    final int rawOffset = n * 8;
    final int rmsOffset = rawOffset + n * 4;
    final int activeOffset = rmsOffset + n * 4;
    for (int i = 0; i < n; i++) {
      data.setFloat64(i * 8, s.timeSec[i], Endian.little);
      data.setFloat32(rawOffset + i * 4,
          i < s.rawUv.length ? s.rawUv[i] : 0.0, Endian.little);
      data.setFloat32(rmsOffset + i * 4,
          i < s.rmsUv.length ? s.rmsUv[i] : 0.0, Endian.little);
      data.setUint8(activeOffset + i,
          (i < s.isContraction.length && s.isContraction[i]) ? 1 : 0);
    }
    return data.buffer.asUint8List();
  }

  static RecordingSession decodeSignal(SessionSummary summary, Uint8List bytes) {
    final int n = summary.sampleCount;
    if (bytes.length != n * bytesPerSample) {
      throw FormatException(
        'Signal file for ${summary.id} has ${bytes.length} bytes, '
        'expected ${n * bytesPerSample}.',
      );
    }
    final ByteData data = ByteData.sublistView(bytes);
    final int rawOffset = n * 8;
    final int rmsOffset = rawOffset + n * 4;
    final int activeOffset = rmsOffset + n * 4;
    return RecordingSession.fromSummary(
      summary,
      timeSec: List<double>.generate(
          n, (i) => data.getFloat64(i * 8, Endian.little)),
      rawUv: List<double>.generate(
          n, (i) => data.getFloat32(rawOffset + i * 4, Endian.little)),
      rmsUv: List<double>.generate(
          n, (i) => data.getFloat32(rmsOffset + i * 4, Endian.little)),
      isContraction:
          List<bool>.generate(n, (i) => data.getUint8(activeOffset + i) == 1),
    );
  }
}

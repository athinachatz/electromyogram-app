import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:emg_app/models/recording_session.dart';
import 'package:emg_app/storage/session_repository.dart';

RecordingSession _session(String id, DateTime ts, int n) => RecordingSession(
      id: id,
      timestamp: ts,
      subjectCode: 'SUB-07',
      muscleAndSide: 'Biceps — Left',
      sampleRateHz: 1000,
      durationSec: n / 1000,
      contractionCount: 2,
      meanContractionDurationMs: 812.5,
      mu0: 13.25,
      sigma0: null, // nullable fields must survive the round trip
      hFactor: 3.5,
      rmsWindowMs: 150,
      timeSec: List<double>.generate(n, (i) => 12.0 + i / 1000),
      rawUv: List<double>.generate(n, (i) => (i % 7 - 3) * 10.5),
      rmsUv: List<double>.generate(n, (i) => i * 0.25),
      isContraction: List<bool>.generate(n, (i) => i % 3 == 0),
    );

void main() {
  late Directory tmp;
  late SessionRepository repo;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('emg_repo_test');
    repo = SessionRepository(baseDirectory: () async => tmp);
  });

  tearDown(() async {
    await tmp.delete(recursive: true);
  });

  test('save then load returns the same session', () async {
    final RecordingSession original =
        _session('SES-1', DateTime(2026, 12, 8, 10, 30), 2500);
    await repo.save(original);

    final summaries = await repo.listSummaries();
    expect(summaries, hasLength(1));
    final s = summaries.single;
    expect(s.id, 'SES-1');
    expect(s.subjectCode, 'SUB-07');
    expect(s.muscleAndSide, 'Biceps — Left');
    expect(s.timestamp, DateTime(2026, 12, 8, 10, 30));
    expect(s.mu0, 13.25);
    expect(s.sigma0, isNull);
    expect(s.hFactor, 3.5);
    expect(s.rmsWindowMs, 150);
    expect(s.sampleCount, 2500);

    final loaded = await repo.load(s);
    expect(loaded.timeSec, original.timeSec); // Float64: exact
    expect(loaded.isContraction, original.isContraction);
    for (int i = 0; i < 2500; i++) {
      // Float32: ~7 significant digits, far below uV-level noise.
      expect(loaded.rawUv[i], closeTo(original.rawUv[i], 1e-4));
      expect(loaded.rmsUv[i], closeTo(original.rmsUv[i], 1e-3));
    }
    expect(loaded.toCsvString(), contains('time_s,emg_raw_uv'));
  });

  test('lists newest first and survives a new repository instance', () async {
    await repo.save(_session('SES-old', DateTime(2026, 12, 1), 10));
    await repo.save(_session('SES-new', DateTime(2026, 12, 5), 10));

    // A fresh instance = the app being closed and reopened.
    final reopened = SessionRepository(baseDirectory: () async => tmp);
    final ids = (await reopened.listSummaries()).map((s) => s.id).toList();
    expect(ids, <String>['SES-new', 'SES-old']);
  });

  test('delete removes both files', () async {
    await repo.save(_session('SES-x', DateTime(2026, 12, 1), 10));
    await repo.delete('SES-x');
    expect(await repo.listSummaries(), isEmpty);
    final left = Directory('${tmp.path}/sessions').listSync();
    expect(left, isEmpty);
  });

  test('a corrupt summary file is skipped, not fatal', () async {
    await repo.save(_session('SES-ok', DateTime(2026, 12, 1), 10));
    await File('${tmp.path}/sessions/broken.json').writeAsString('{not json');
    final ids = (await repo.listSummaries()).map((s) => s.id).toList();
    expect(ids, <String>['SES-ok']);
  });

  test('a truncated signal file is reported', () async {
    await repo.save(_session('SES-t', DateTime(2026, 12, 1), 100));
    final bin = File('${tmp.path}/sessions/SES-t.bin');
    await bin.writeAsBytes((await bin.readAsBytes()).sublist(0, 50));
    final s = (await repo.listSummaries()).single;
    expect(() => repo.load(s), throwsFormatException);
  });
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:emg_app/models/session_summary.dart';
import 'package:emg_app/models/subject.dart';
import 'package:emg_app/storage/subject_repository.dart';

SessionSummary _summary(int i, String code) => SessionSummary(
      id: 'SES-$code-$i',
      timestamp: DateTime(2026, 12, 1, 10, i),
      subjectCode: code,
      muscleAndSide: 'Biceps — Right',
      sampleRateHz: 1000,
      durationSec: 1,
      contractionCount: 0,
      meanContractionDurationMs: 0,
      mu0: null,
      sigma0: null,
      hFactor: 3,
      rmsWindowMs: 100,
      sampleCount: 1000,
    );

void main() {
  group('subject codes', () {
    test('accepts codes and ignores case and spaces', () {
      expect(validateNewSubjectCode(' sub-02 ', <String>['SUB-01']), isNull);
      expect(normalizeSubjectCode(' sub-02 '), 'SUB-02');
    });

    test('rejects empty, name-like, malformed and duplicate codes', () {
      for (final String bad in <String>[
        '', 'MARIA', 'A', 'SUB 02', '../X1', 'SUB-1234567890', 'sub-01', //
      ]) {
        expect(validateNewSubjectCode(bad, <String>['SUB-01']), isNotNull,
            reason: bad);
      }
    });
  });

  test('sessions and the limit are counted per subject', () {
    final List<SessionSummary> all = <SessionSummary>[
      for (int i = 0; i < maxSessionsPerSubject; i++) _summary(i, 'SUB-01'),
      _summary(0, 'SUB-02'),
    ];
    expect(sessionsOf(all, 'SUB-01'), hasLength(15));
    expect(sessionsOf(all, 'SUB-02').single.id, 'SES-SUB-02-0');
    expect(isSessionLimitReached(all, 'SUB-01'), isTrue);
    expect(isSessionLimitReached(all, 'SUB-02'), isFalse);
    expect(isSessionLimitReached(all.skip(1), 'SUB-01'), isFalse); // 14
  });

  group('SubjectRepository', () {
    late Directory tmp;
    late SubjectRepository repo;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('emg_subj_test');
      repo = SubjectRepository(baseDirectory: () async => tmp);
    });
    tearDown(() => tmp.delete(recursive: true));

    test('first run is empty, then codes and selection survive', () async {
      expect((await repo.load()).codes, isEmpty);
      await repo.save(<String>['SUB-01', 'SUB-02'], 'SUB-02');
      final loaded =
          await SubjectRepository(baseDirectory: () async => tmp).load();
      expect(loaded.codes, <String>['SUB-01', 'SUB-02']);
      expect(loaded.selected, 'SUB-02');
    });

    test('a corrupt file gives an empty list, not an error', () async {
      for (final String text in <String>['{oops', '[]', '{"codes": 3}']) {
        await File('${tmp.path}/subjects.json').writeAsString(text);
        expect((await repo.load()).codes, isEmpty, reason: text);
      }
    });
  });
}

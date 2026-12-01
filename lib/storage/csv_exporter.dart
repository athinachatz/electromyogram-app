import 'dart:convert';
import 'dart:typed_data';

import 'package:share_plus/share_plus.dart';

import '../models/recording_session.dart';

/// Exports a session as CSV through the Android share sheet
/// (save to Files, Drive, e-mail, ...).
class CsvExporter {
  static Future<void> shareSession(RecordingSession session) async {
    final String csvContent = session.toCsvString();
    final XFile file = XFile.fromData(
      Uint8List.fromList(utf8.encode(csvContent)),
      mimeType: 'text/csv',
      name: '${session.id}.csv',
    );
    await SharePlus.instance.share(
      ShareParams(
        files: <XFile>[file],
        fileNameOverrides: <String>['${session.id}.csv'],
        subject: 'sEMG Session ${session.id}',
        text:
            'sEMG CSV export for ${session.subjectCode} (${session.muscleAndSide})',
      ),
    );
  }
}

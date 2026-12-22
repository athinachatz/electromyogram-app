import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'session_repository.dart';

/// Stores the list of subject codes and the selected one in
/// `<app documents>/subjects.json` (Section B4). Sessions are stored
/// separately and carry their own subject code.
class SubjectRepository {
  SubjectRepository({Future<Directory> Function()? baseDirectory})
      : _baseDirectory = baseDirectory ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _baseDirectory;

  Future<File> _file() async => File(
      '${(await _baseDirectory()).path}${Platform.pathSeparator}subjects.json');

  /// Returns the saved codes and selection. A missing or corrupt file gives
  /// an empty list: the caller also adds the codes found in the sessions, so
  /// no recording becomes unreachable.
  Future<({List<String> codes, String? selected})> load() async {
    try {
      final File f = await _file();
      if (await f.exists()) {
        final Map<String, dynamic> j =
            jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        return (
          codes: (j['codes'] as List<dynamic>).cast<String>().toList(),
          selected: j['selected'] as String?,
        );
      }
    } on FormatException catch (_) {
      // Not JSON: fall through.
    } on TypeError catch (_) {
      // JSON of another shape: fall through.
    }
    return (codes: <String>[], selected: null);
  }

  Future<void> save(List<String> codes, String selected) async {
    await SessionRepository.writeAtomic(
      await _file(),
      utf8.encode(jsonEncode(
          <String, dynamic>{'codes': codes, 'selected': selected})),
    );
  }
}

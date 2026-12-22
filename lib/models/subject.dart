import 'session_summary.dart';

/// Subjects are identified by a code, never by name (Section B4). A subject
/// is just that code: there is no account and no password.

/// Sessions kept on the phone for each subject. At the limit the app refuses
/// a new recording; it never deletes an old session by itself.
const int maxSessionsPerSubject = 15;

final RegExp _codePattern = RegExp(r'^[A-Z0-9][A-Z0-9_-]{1,11}$');

/// "sub-02 " and "SUB-02" are the same subject.
String normalizeSubjectCode(String raw) => raw.trim().toUpperCase();

/// Returns why [raw] cannot be added as a new code, or null if it can.
///
/// A digit is required because it makes it harder to type a plain name.
String? validateNewSubjectCode(String raw, Iterable<String> existing) {
  final String code = normalizeSubjectCode(raw);
  if (code.isEmpty) return 'Enter a code';
  if (!_codePattern.hasMatch(code)) {
    return '2–12 characters: A–Z, 0–9, - or _';
  }
  if (!code.contains(RegExp('[0-9]'))) {
    return 'Include a number, e.g. SUB-02 (not a name)';
  }
  if (existing.any((e) => normalizeSubjectCode(e) == code)) {
    return '$code already exists';
  }
  return null;
}

/// The sessions of one subject, in the order of [all].
List<SessionSummary> sessionsOf(Iterable<SessionSummary> all, String code) =>
    all.where((s) => s.subjectCode == code).toList();

bool isSessionLimitReached(Iterable<SessionSummary> all, String code) =>
    sessionsOf(all, code).length >= maxSessionsPerSubject;

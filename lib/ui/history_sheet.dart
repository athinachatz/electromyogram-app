import 'package:material_ui/material_ui.dart';

import '../models/session_summary.dart';
import '../models/subject.dart';

/// Bottom sheet listing the saved sessions of one subject (Section B4), with
/// CSV export and delete.
///
/// [sessionsOfSubject] is called on every redraw, so the list is up to date
/// after [onDelete].
void showHistorySheet(
  BuildContext context, {
  required String subjectCode,
  required List<SessionSummary> Function() sessionsOfSubject,
  required Future<void> Function(SessionSummary) onExport,
  required Future<void> Function(SessionSummary) onDelete,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (ctx, setSheetState) => DraggableScrollableSheet(
          initialChildSize: 0.7,
          minChildSize: 0.4,
          maxChildSize: 0.92,
          expand: false,
          builder: (_, scrollController) {
            final List<SessionSummary> sessions = sessionsOfSubject();
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          '$subjectCode — ${sessions.length}'
                          '/$maxSessionsPerSubject sessions',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (sessions.isEmpty)
                    const Expanded(
                      child: Center(
                        child: Text(
                          'No sessions saved for this subject yet.\nPress "Start Session" and then "Stop & Save".',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  else
                    Expanded(
                      child: ListView.separated(
                        controller: scrollController,
                        itemCount: sessions.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (_, idx) {
                          final s = sessions[idx];
                          final String dt =
                              '${s.timestamp.year}-${s.timestamp.month.toString().padLeft(2, '0')}-${s.timestamp.day.toString().padLeft(2, '0')} '
                              '${s.timestamp.hour.toString().padLeft(2, '0')}:${s.timestamp.minute.toString().padLeft(2, '0')}';
                          return Card(
                            child: ListTile(
                              title: Text(
                                '${s.subjectCode} • ${s.muscleAndSide}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              subtitle: Text(
                                '$dt\n'
                                'Duration: ${s.durationSec.toStringAsFixed(1)}s | '
                                'Contractions: ${s.contractionCount} | '
                                'Mean Dur: ${s.meanContractionDurationMs.toStringAsFixed(0)} ms | '
                                'Samples: ${s.sampleCount}',
                              ),
                              isThreeLine: true,
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Export CSV',
                                    icon: const Icon(Icons.download),
                                    onPressed: () => onExport(s),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete session',
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () async {
                                      final bool ok =
                                          await _confirmDelete(ctx, s);
                                      if (!ok) return;
                                      await onDelete(s);
                                      setSheetState(() {});
                                    },
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      );
    },
  );
}

Future<bool> _confirmDelete(BuildContext context, SessionSummary s) async {
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (dctx) => AlertDialog(
      title: const Text('Delete session?'),
      content: Text(
        '${s.subjectCode} • ${s.muscleAndSide}\n${s.id}\n\n'
        'The recording will be permanently removed from this phone. '
        'Export it as CSV first if you need it.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dctx).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dctx).pop(true),
          style: FilledButton.styleFrom(backgroundColor: Colors.red),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  return ok ?? false;
}

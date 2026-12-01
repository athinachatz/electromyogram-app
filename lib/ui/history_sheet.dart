import 'package:material_ui/material_ui.dart';

import '../models/recording_session.dart';

/// Bottom sheet listing the saved sessions (Section B4), with CSV export.
void showHistorySheet(
  BuildContext context, {
  required List<RecordingSession> sessions,
  required Future<void> Function(RecordingSession) onExport,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) {
      return DraggableScrollableSheet(
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        expand: false,
        builder: (_, scrollController) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Session History (${sessions.length})',
                      style: Theme.of(context).textTheme.titleLarge,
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
                        'No sessions saved yet.\nPress "Start Session" and then "Stop & Save".',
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
                              'Samples: ${s.rawUv.length}',
                            ),
                            isThreeLine: true,
                            trailing: IconButton(
                              tooltip: 'Export CSV',
                              icon: const Icon(Icons.download),
                              onPressed: () => onExport(s),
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
      );
    },
  );
}

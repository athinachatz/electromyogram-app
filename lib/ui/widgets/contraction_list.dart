import 'package:material_ui/material_ui.dart';

import '../../models/contraction_event.dart';

/// Features of the most recent contractions (Section B3.4).
class ContractionList extends StatelessWidget {
  const ContractionList({
    super.key,
    required this.contractions,
    this.maxRows = 5,
  });

  final List<ContractionEvent> contractions;
  final int maxRows;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    if (contractions.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          'No contractions detected yet.',
          style: theme.textTheme.bodySmall,
        ),
      );
    }
    final List<ContractionEvent> recent =
        contractions.reversed.take(maxRows).toList();
    return Table(
      columnWidths: const <int, TableColumnWidth>{
        0: FixedColumnWidth(32),
      },
      children: <TableRow>[
        TableRow(
          children: <String>['#', 'Start (s)', 'Dur (ms)', 'Peak (µV)', 'Mean (µV)']
              .map((String h) => Text(h, style: theme.textTheme.labelMedium))
              .toList(),
        ),
        for (final ContractionEvent e in recent)
          TableRow(
            children: <String>[
              '${e.index}',
              e.startSec.toStringAsFixed(2),
              e.durationMs.toStringAsFixed(0),
              e.peakRmsUv.toStringAsFixed(1),
              e.meanRmsUv.toStringAsFixed(1),
            ]
                .map((String v) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(v, style: theme.textTheme.bodySmall),
                    ))
                .toList(),
          ),
      ],
    );
  }
}

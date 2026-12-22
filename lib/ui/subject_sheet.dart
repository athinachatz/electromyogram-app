import 'package:material_ui/material_ui.dart';

import '../models/subject.dart';

/// Bottom sheet to choose, add or remove a subject (Section B4).
///
/// Only subjects without sessions can be removed, so removing a mistyped
/// code can never delete a recording.
void showSubjectSheet(
  BuildContext context, {
  required List<String> Function() subjects,
  required String Function() selected,
  required int Function(String code) sessionCount,
  required void Function(String code) onSelect,
  required void Function(String code) onAdd,
  required void Function(String code) onRemove,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.7,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text('Subjects',
                    style: Theme.of(ctx).textTheme.titleLarge),
                subtitle: const Text('Codes only — never a name'),
                trailing: FilledButton.icon(
                  onPressed: () async {
                    final String? code = await showDialog<String>(
                      context: ctx,
                      builder: (_) => _AddSubjectDialog(existing: subjects()),
                    );
                    if (code == null) return;
                    onAdd(code);
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                  icon: const Icon(Icons.person_add),
                  label: const Text('Add'),
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final String code in subjects())
                      ListTile(
                        leading: Icon(code == selected()
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off),
                        title: Text(code),
                        subtitle: Text('${sessionCount(code)}'
                            '/$maxSessionsPerSubject sessions'),
                        trailing:
                            sessionCount(code) == 0 && subjects().length > 1
                                ? IconButton(
                                    tooltip: 'Remove empty subject',
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () {
                                      onRemove(code);
                                      setSheetState(() {});
                                    },
                                  )
                                : null,
                        onTap: () {
                          onSelect(code);
                          Navigator.of(ctx).pop();
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _AddSubjectDialog extends StatefulWidget {
  const _AddSubjectDialog({required this.existing});

  final List<String> existing;

  @override
  State<_AddSubjectDialog> createState() => _AddSubjectDialogState();
}

class _AddSubjectDialogState extends State<_AddSubjectDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String? error =
        validateNewSubjectCode(_controller.text, widget.existing);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(normalizeSubjectCode(_controller.text));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New subject'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.characters,
        decoration: InputDecoration(
          labelText: 'Subject code',
          hintText: 'SUB-02',
          helperText: 'Use a code only — never a name',
          errorText: _error,
          errorMaxLines: 2,
        ),
        // Not onSubmitted: that would drop the focus after an error.
        onEditingComplete: _submit,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Add')),
      ],
    );
  }
}

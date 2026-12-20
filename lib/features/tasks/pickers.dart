import 'package:flutter/material.dart';

import '../../core/database/app_database.dart';
import '../../domain/entities/tasks.dart';
import 'task_repository.dart';
import 'task_widgets.dart';

/// Bottom sheet at full width; Material 3 otherwise sizes sheets to content.
Future<T?> _sheet<T>(BuildContext context, {required WidgetBuilder builder, bool scroll = false}) =>
    showModalBottomSheet<T>(
      context: context,
      showDragHandle: true,
      isScrollControlled: scroll,
      // Lift the sheet above the keyboard when a field in it has focus.
      builder: (c) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
        child: SizedBox(width: double.infinity, child: builder(c)),
      ),
    );

/// Returns null when cancelled.
Future<String?> editTextDialog(BuildContext context, {required String title, required String initial}) =>
    showDialog<String>(context: context, builder: (_) => _EditTextDialog(title: title, initial: initial));

/// Owns its controller, so it is disposed only after the closing animation.
class _EditTextDialog extends StatefulWidget {
  const _EditTextDialog({required this.title, required this.initial});
  final String title;
  final String initial;

  @override
  State<_EditTextDialog> createState() => _EditTextDialogState();
}

class _EditTextDialogState extends State<_EditTextDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: const Key('editTextField'),
        controller: _controller,
        autofocus: true,
        maxLines: null,
        textCapitalization: TextCapitalization.sentences,
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          key: const Key('editTextSave'),
          onPressed: () => Navigator.pop(context, _controller.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

Future<String?> pickState(BuildContext context, List<TaskState> states, String? current) {
  return _sheet<String>(
    context,
    scroll: false,
    builder: (context) => SafeArea(
      child: states.isEmpty
          ? const Padding(padding: EdgeInsets.all(24), child: Text('Statuses are still syncing.'))
          : ListView(
              shrinkWrap: true,
              children: [
                for (final s in states)
                  ListTile(
                    key: Key('state-${s.externalId}'),
                    leading: CategoryIcon(category: TaskCategory.fromName(s.category), color: s.color, announce: false),
                    title: Text(s.name),
                    trailing: s.externalId == current ? const Icon(Icons.check) : null,
                    onTap: () => Navigator.pop(context, s.externalId),
                  ),
              ],
            ),
    ),
  );
}

Future<TaskPriority?> pickPriority(BuildContext context, TaskPriority current) {
  return _sheet<TaskPriority>(
    context,
    scroll: false,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final p in TaskPriority.values)
            ListTile(
              key: Key('priority-${p.name}'),
              leading: PriorityDot(p, size: 12, announce: false),
              title: Text(priorityLabel(p)),
              trailing: p == current ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(context, p),
            ),
        ],
      ),
    ),
  );
}

/// Returns a [Change] with the new date or null (cleared); null when cancelled.
Future<Change<LocalDate?>?> pickDate(BuildContext context, LocalDate? current, LocalDate today) async {
  if (current != null) {
    final action = await _sheet<String>(
      context,
      scroll: false,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_calendar_outlined),
              title: const Text('Change date'),
              onTap: () => Navigator.pop(context, 'change'),
            ),
            ListTile(
              key: const Key('clearDate'),
              leading: const Icon(Icons.event_busy_outlined),
              title: const Text('Remove date'),
              onTap: () => Navigator.pop(context, 'clear'),
            ),
          ],
        ),
      ),
    );
    if (action == null) return null;
    if (action == 'clear') return const Change(null);
  }
  if (!context.mounted) return null;
  final initial = (current ?? today).toDateTime();
  final picked = await showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(initial.year - 5),
    lastDate: DateTime(initial.year + 10),
  );
  return picked == null ? null : Change(LocalDate.fromDateTime(picked));
}

/// Multi-select of (id, label) options. Returns null when cancelled.
Future<Set<String>?> pickMany(
  BuildContext context, {
  required String title,
  required List<(String, String)> options,
  required Set<String> selected,
}) {
  return _sheet<Set<String>>(
    context,
    scroll: true,
    builder: (context) {
      final chosen = {...selected};
      return StatefulBuilder(
        builder: (context, setState) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
                  child: Row(
                    children: [
                      Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
                      FilledButton(
                        key: const Key('pickManyDone'),
                        onPressed: () => Navigator.pop(context, chosen),
                        child: const Text('Done'),
                      ),
                    ],
                  ),
                ),
                if (options.isEmpty)
                  const Padding(padding: EdgeInsets.all(24), child: Text('Nothing to choose from yet.')),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final (id, label) in options)
                        CheckboxListTile(
                          key: Key('option-$id'),
                          value: chosen.contains(id),
                          title: Text(label),
                          onChanged: (v) => setState(() => v == true ? chosen.add(id) : chosen.remove(id)),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Returns a [Change] with the parent id or null (no parent); null when cancelled.
Future<Change<String?>?> pickParent(BuildContext context, List<TaskItem> candidates, String? current) {
  return _sheet<Change<String?>>(
    context,
    scroll: true,
    builder: (context) {
      var query = '';
      return StatefulBuilder(builder: (context, setState) {
        final q = query.toLowerCase();
        final list = candidates
            .where((t) => q.isEmpty || t.task.name.toLowerCase().contains(q) || t.key.toLowerCase().contains(q))
            .take(100)
            .toList();
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.75),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    autofocus: true,
                    decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Find a task'),
                    onChanged: (v) => setState(() => query = v),
                  ),
                ),
                if (current != null)
                  ListTile(
                    leading: const Icon(Icons.link_off),
                    title: const Text('No parent'),
                    onTap: () => Navigator.pop(context, const Change<String?>(null)),
                  ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final t in list)
                        ListTile(
                          leading: CategoryIcon(category: t.category, color: t.state?.color),
                          title: Text(t.task.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(t.key),
                          trailing: t.id == current ? const Icon(Icons.check) : null,
                          onTap: () => Navigator.pop(context, Change<String?>(t.id)),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      });
    },
  );
}

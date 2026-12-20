import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/entities/tasks.dart';
import '../tasks/task_widgets.dart';
import 'home_screen.dart';
import 'home_sections.dart';

/// A full list (Upcoming, Completed, …) with the home filters applied.
class TaskListScreen extends ConsumerWidget {
  const TaskListScreen({super.key, required this.kind});
  final TaskListKind kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(allTasksProvider);
    final mineOnly = ref.watch(mineOnlyProvider);
    final filter = ref.watch(homeFilterProvider);
    final today = LocalDate.fromDateTime(ref.watch(clockProvider)());
    return Scaffold(
      appBar: AppBar(title: Text(kind.title)),
      body: switch (tasks) {
        AsyncData(value: final all) => () {
            final items = buildTaskList(all, kind, today: today, mineOnly: mineOnly, include: filterOf(filter));
            final note = [if (mineOnly) 'Assigned to you', if (filter != null) 'Filtered projects'].join(' · ');
            if (items.isEmpty) {
              return EmptyState(
                icon: Icons.inbox_outlined,
                title: 'Nothing here',
                body: note.isEmpty ? 'No tasks match this list.' : 'No tasks match this list. Showing: $note.',
              );
            }
            return ListView.builder(
              itemCount: items.length + (note.isEmpty ? 0 : 1),
              itemBuilder: (context, i) {
                if (note.isNotEmpty && i == 0) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text('${items.length} tasks · $note', style: Theme.of(context).textTheme.bodySmall),
                  );
                }
                return TaskTile(item: items[i - (note.isEmpty ? 0 : 1)], today: today);
              },
            );
          }(),
        AsyncError(:final error) => Center(child: Text('Could not read local data: ${error.runtimeType}')),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/providers.dart';
import '../../domain/entities/tasks.dart';
import '../tasks/task_repository.dart';
import '../tasks/task_widgets.dart';

/// Tasks of one project, grouped by status category.
class ProjectTasksScreen extends ConsumerStatefulWidget {
  const ProjectTasksScreen({super.key, required this.connectionId, required this.projectId});
  final String connectionId;
  final String projectId;

  @override
  ConsumerState<ProjectTasksScreen> createState() => _ProjectTasksScreenState();
}

class _ProjectTasksScreenState extends ConsumerState<ProjectTasksScreen> {
  bool _showClosed = false;

  @override
  Widget build(BuildContext context) {
    final key = (widget.connectionId, widget.projectId);
    final tasks = ref.watch(projectTasksProvider(key));
    final project = ref
        .watch(projectsProvider)
        .value
        ?.where((p) => p.$1.id == widget.connectionId && p.$2.externalId == widget.projectId)
        .firstOrNull;
    final today = LocalDate.fromDateTime(ref.watch(clockProvider)());

    return Scaffold(
      appBar: AppBar(
        title: Text(project?.$2.name ?? 'Project'),
        actions: [
          if (project != null)
            IconButton(
              tooltip: 'Open in browser',
              icon: const Icon(Icons.open_in_new),
              onPressed: () async {
                final adapter = await ref.read(connectionRepositoryProvider).adapterFor(project.$1);
                await launchUrl(adapter.webUrlForProject(project.$2.workspaceSlug, project.$2.externalId),
                    mode: LaunchMode.externalApplication);
              },
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        key: const Key('newTaskInProject'),
        tooltip: 'New task',
        onPressed: () => context.push('/tasks/new?cid=${widget.connectionId}&pid=${widget.projectId}'),
        child: const Icon(Icons.add),
      ),
      body: switch (tasks) {
        AsyncData(value: final items) => RefreshIndicator(
            onRefresh: () async {
              final c = project?.$1;
              if (c != null) await ref.read(projectSyncProvider).syncConnection(c, forceSweep: true);
            },
            child: _grouped(items, today),
          ),
        AsyncError(:final error) => Center(child: Text('Could not read local data: ${error.runtimeType}')),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }

  Widget _grouped(List<TaskItem> items, LocalDate today) {
    if (items.isEmpty) {
      return ListView(physics: const AlwaysScrollableScrollPhysics(), children: const [
        SizedBox(
          height: 420,
          child: EmptyState(
            icon: Icons.checklist,
            title: 'No tasks yet',
            body: 'Create the first task of this project, or pull down to sync.',
          ),
        ),
      ]);
    }
    const order = [
      TaskCategory.inProgress,
      TaskCategory.todo,
      TaskCategory.backlog,
      TaskCategory.done,
      TaskCategory.cancelled,
    ];
    final children = <Widget>[];
    var closedCount = 0;
    for (final cat in order) {
      final group = items.where((i) => i.category == cat).toList()
        ..sort((a, b) {
          final p = a.priority.rank.compareTo(b.priority.rank);
          if (p != 0) return p;
          final ad = a.dueDate, bd = b.dueDate;
          if (ad != null && bd != null) return ad.compareTo(bd);
          if (ad != null) return -1;
          if (bd != null) return 1;
          return b.task.sequenceId.compareTo(a.task.sequenceId);
        });
      if (group.isEmpty) continue;
      if (cat.isClosed) {
        closedCount += group.length;
        if (!_showClosed) continue;
      }
      children.add(SectionHeader(categoryLabel(cat), count: group.length));
      children.addAll(group.map((i) => TaskTile(item: i, today: today, showProject: false)));
    }
    if (closedCount > 0) {
      children.add(Padding(
        padding: const EdgeInsets.all(8),
        child: TextButton(
          key: const Key('toggleClosed'),
          onPressed: () => setState(() => _showClosed = !_showClosed),
          child: Text(_showClosed ? 'Hide closed tasks' : 'Show $closedCount closed tasks'),
        ),
      ));
    }
    children.add(const SizedBox(height: 88));
    return ListView(physics: const AlwaysScrollableScrollPhysics(), children: children);
  }
}

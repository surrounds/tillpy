import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../core/database/app_database.dart';
import '../../app/theme.dart';
import '../../domain/entities/tasks.dart';
import '../connections/error_text.dart';
import '../home/home_screen.dart';
import '../tasks/task_widgets.dart';

class ProjectsScreen extends ConsumerWidget {
  const ProjectsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connections = ref.watch(connectionsProvider);
    final projects = ref.watch(projectsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Projects'),
        actions: [
          IconButton(
            key: const Key('openSettings'),
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
      body: switch ((connections, projects)) {
        (AsyncData(value: final cs), AsyncData(value: final ps)) => cs.isEmpty
            ? const NoConnections()
            : RefreshIndicator(
                onRefresh: () => ref.read(projectSyncProvider).syncAll(forceSweep: true),
                child: _ProjectList(connections: cs, projects: ps),
              ),
        (AsyncError(:final error), _) || (_, AsyncError(:final error)) =>
          Center(child: Text('Could not read local data: ${error.runtimeType}')),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _ProjectList extends ConsumerWidget {
  const _ProjectList({required this.connections, required this.projects});

  final List<Connection> connections;
  final List<(Connection, Project)> projects;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favorites = ref.watch(favoritesProvider).value ?? const <String>{};
    final starred = projects.where((p) => favorites.contains('${p.$1.id}/${p.$2.externalId}')).toList();
    final children = <Widget>[
      if (starred.isNotEmpty) ...[
        const SectionHeader('Favorites'),
        for (final (_, p) in starred) _ProjectTile(project: p, showConnection: true),
      ],
    ];
    for (final c in connections) {
      final own = projects.where((p) => p.$1.id == c.id).map((p) => p.$2).toList();
      children.add(_ConnectionHeader(connection: c, count: own.length));
      String? workspace;
      for (final p in own) {
        if (p.workspaceSlug != workspace) {
          workspace = p.workspaceSlug;
          children.add(Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(workspace, style: Theme.of(context).textTheme.labelMedium),
          ));
        }
        children.add(_ProjectTile(project: p));
      }
      if (own.isEmpty && c.lastSyncedAt == null && c.lastErrorKind == null) {
        children.add(const ListTile(leading: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)), title: Text('Loading projects…')));
      }
    }
    return ListView(physics: const AlwaysScrollableScrollPhysics(), children: children);
  }
}

class _ConnectionHeader extends StatelessWidget {
  const _ConnectionHeader({required this.connection, required this.count});
  final Connection connection;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = providerErrorKindFromName(connection.lastErrorKind);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: CircleAvatar(backgroundColor: Color(connection.color), radius: 8),
          title: Text(connection.name, style: theme.textTheme.titleMedium),
          onTap: () => context.push('/connections/${connection.id}'),
          subtitle: Text(!connection.enabled
              ? 'Paused'
              : connection.lastSyncedAt == null
              ? 'Not synced yet'
              : '$count projects · synced ${_ago(connection.lastSyncedAt!)}'),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              describeProviderError(error),
              key: Key('syncError-${connection.id}'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }
}

class _ProjectTile extends ConsumerWidget {
  const _ProjectTile({required this.project, this.showConnection = false});
  final Project project;
  final bool showConnection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = '${project.connectionId}/${project.externalId}';
    final stats = ref.watch(projectStatsProvider).value?[key] ?? const {};
    final favorite = ref.watch(favoritesProvider).value?.contains(key) ?? false;
    final color = parseHexColor(project.color) ?? Theme.of(context).colorScheme.primary;
    return ListTile(
      key: Key('project-${project.externalId}'),
      onTap: () => context.push('/projects/${project.connectionId}/${project.externalId}'),
      // Room for the progress bar under the counts.
      isThreeLine: stats.isNotEmpty,
      trailing: IconButton(
        key: Key('star-${project.externalId}${showConnection ? '-fav' : ''}'),
        tooltip: favorite ? 'Remove from favorites' : 'Add to favorites',
        icon: Icon(favorite ? Icons.star : Icons.star_border, color: favorite ? Palette.amber : null),
        onPressed: () => ref.read(favoritesRepositoryProvider).toggle(project.connectionId, project.externalId),
      ),
      leading: CircleAvatar(
        backgroundColor: color.withValues(alpha: 0.15),
        child: project.emoji != null
            ? Text(project.emoji!, style: const TextStyle(fontSize: 18))
            : Text(
                project.identifier.isEmpty ? '?' : project.identifier.characters.first,
                style: TextStyle(color: color, fontWeight: FontWeight.w600),
              ),
      ),
      title: Text(project.name),
      subtitle: ProjectProgress(identifier: project.identifier, stats: stats),
    );
  }
}

/// Task counts by status category as a thin bar, with open and done totals.
class ProjectProgress extends StatelessWidget {
  const ProjectProgress({super.key, required this.identifier, required this.stats});
  final String identifier;
  final Map<TaskCategory, int> stats;

  @override
  Widget build(BuildContext context) {
    final colors = TillpyColors.of(context);
    int n(TaskCategory c) => stats[c] ?? 0;
    final done = n(TaskCategory.done);
    final open = n(TaskCategory.backlog) + n(TaskCategory.todo) + n(TaskCategory.inProgress);
    final segments = [
      (TaskCategory.done, Palette.done),
      (TaskCategory.inProgress, Palette.amber),
      (TaskCategory.todo, colors.textSecondary),
      (TaskCategory.backlog, colors.line),
    ];
    final total = segments.fold(0, (sum, s) => sum + n(s.$1));
    final label = total == 0 ? identifier : '$identifier · $open open · $done done';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, semanticsLabel: label),
        if (total > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: ExcludeSemantics(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: SizedBox(
                  height: 5,
                  child: Row(
                    // Fill the bar's height; an empty ColoredBox would collapse to 0.
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (cat, color) in segments)
                        if (n(cat) > 0) Expanded(flex: n(cat), child: ColoredBox(color: color)),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

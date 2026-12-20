import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/database/app_database.dart';
import '../../domain/entities/tasks.dart';
import '../connections/error_text.dart';
import '../tasks/task_repository.dart';
import '../tasks/task_widgets.dart';
import 'filter_sheet.dart';
import 'home_sections.dart';

/// `include` for the current home filter.
bool Function(TaskItem)? filterOf(Set<String>? keys) =>
    keys == null ? null : (i) => keys.contains(projectKey(i.connectionId, i.project.externalId));

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connections = ref.watch(connectionsProvider);
    final tasks = ref.watch(allTasksProvider);
    final mineOnly = ref.watch(mineOnlyProvider);
    final filter = ref.watch(homeFilterProvider);
    final progress = ref.watch(syncProgressProvider).value ?? const {};
    final favoriteKeys = ref.watch(favoritesProvider).value ?? const <String>{};
    final favorites = [
      for (final p in ref.watch(projectsProvider).value ?? const <(Connection, Project)>[])
        if (favoriteKeys.contains(projectKey(p.$1.id, p.$2.externalId))) p,
    ];
    final now = ref.watch(clockProvider)();
    final today = LocalDate.fromDateTime(now);
    final onBar = Theme.of(context).appBarTheme.foregroundColor;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Home'),
        actions: [
          IconButton(
            key: const Key('openSearch'),
            tooltip: 'Search',
            icon: const Icon(Icons.search),
            onPressed: () => context.push('/search'),
          ),
          IconButton(
            key: const Key('homeFilter'),
            tooltip: filter == null ? 'Filter projects' : 'Filter projects (on)',
            onPressed: () => showProjectFilter(context, ref),
            icon: Badge(
              isLabelVisible: filter != null,
              backgroundColor: Palette.amber,
              smallSize: 8,
              child: Icon(filter == null ? Icons.filter_list : Icons.filter_list_alt),
            ),
          ),
          TextButton.icon(
            key: const Key('mineToggle'),
            style: TextButton.styleFrom(foregroundColor: onBar),
            onPressed: () => ref.read(mineOnlyProvider.notifier).toggle(),
            icon: Icon(mineOnly ? Icons.person_outline : Icons.group_outlined),
            label: Text(mineOnly ? 'My tasks' : 'All tasks'),
          ),
        ],
      ),
      floatingActionButton: connections.value?.isNotEmpty == true
          ? FloatingActionButton(
              key: const Key('newTask'),
              tooltip: 'New task',
              onPressed: () => context.push('/tasks/new'),
              child: const Icon(Icons.add),
            )
          : null,
      body: switch ((connections, tasks)) {
        (AsyncData(value: final cs), AsyncData(value: final ts)) => cs.isEmpty
            ? const NoConnections()
            : RefreshIndicator(
                onRefresh: () => ref.read(projectSyncProvider).syncAll(forceSweep: true),
                child: _HomeList(
                  all: ts,
                  today: today,
                  now: now,
                  mineOnly: mineOnly,
                  include: filterOf(filter),
                  filtered: filter != null,
                  favorites: favorites,
                  notices: [
                    for (final c in cs.where((c) => c.enabled))
                      if (progress[c.id] case final p?)
                        (false, '${c.name}: syncing ${p.done} of ${p.total} projects…')
                      else if (c.lastSyncedAt == null && c.lastErrorKind == null)
                        (false, '${c.name}: syncing…'),
                    for (final c in cs.where((c) => c.enabled))
                      if (providerErrorKindFromName(c.lastErrorKind) case final kind?)
                        (true, '${c.name}: ${describeProviderError(kind)}'),
                  ],
                ),
              ),
        (AsyncError(:final error), _) || (_, AsyncError(:final error)) =>
          Center(child: Text('Could not read local data: ${error.runtimeType}')),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

sealed class _Row {}

class _Notice extends _Row {
  _Notice(this.error, this.text);
  final bool error;
  final String text;
}

class _Shortcuts extends _Row {}

class _Favorites extends _Row {}

class _Header extends _Row {
  _Header(this.title, this.count);
  final String title;
  final int count;
}

class _Task extends _Row {
  _Task(this.item);
  final TaskItem item;
}

class _Empty extends _Row {}

/// Built lazily: only rows on screen are created, so long lists stay cheap.
class _HomeList extends StatelessWidget {
  const _HomeList({
    required this.all,
    required this.today,
    required this.now,
    required this.mineOnly,
    required this.include,
    required this.filtered,
    required this.notices,
    required this.favorites,
  });

  final List<TaskItem> all;
  final LocalDate today;
  final DateTime now;
  final bool mineOnly;
  final bool Function(TaskItem)? include;
  final bool filtered;
  final List<(bool, String)> notices;
  final List<(Connection, Project)> favorites;

  @override
  Widget build(BuildContext context) {
    final sections = buildHomeSections(all, today: today, now: now, mineOnly: mineOnly, include: include);
    final syncing = notices.any((n) => !n.$1);
    final rows = <_Row>[
      for (final n in notices) _Notice(n.$1, n.$2),
      _Shortcuts(),
      if (favorites.isNotEmpty) _Favorites(),
      if (sections.isEmpty && !syncing) _Empty(),
      for (final s in sections) ...[
        _Header(s.title, s.items.length),
        for (final i in s.items) _Task(i),
      ],
    ];
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 88),
      itemCount: rows.length,
      itemBuilder: (context, index) => switch (rows[index]) {
        _Notice(:final error, :final text) => Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Row(
              children: [
                if (!error) ...[
                  const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(text, style: TextStyle(color: error ? Theme.of(context).colorScheme.error : null)),
                ),
              ],
            ),
          ),
        _Favorites() => _FavoriteChips(favorites),
        _Shortcuts() => _ShortcutChips(all: all, today: today, mineOnly: mineOnly, include: include),
        _Empty() => SizedBox(
            height: 380,
            child: EmptyState(
              icon: Icons.wb_sunny_outlined,
              title: filtered ? 'Nothing in the chosen projects' : (mineOnly ? 'Nothing assigned to you' : 'No open tasks'),
              body: mineOnly
                  ? 'Tasks assigned to you with a due date or high priority show up here. '
                      'Switch to All tasks to see everyone’s work.'
                  : 'Tasks with a due date, high priority or recent changes show up here.',
            ),
          ),
        _Header(:final title, :final count) => SectionHeader(title, count: count),
        _Task(:final item) => TaskTile(item: item, today: today),
      },
    );
  }
}

class _ShortcutChips extends StatelessWidget {
  const _ShortcutChips({required this.all, required this.today, required this.mineOnly, required this.include});
  final List<TaskItem> all;
  final LocalDate today;
  final bool mineOnly;
  final bool Function(TaskItem)? include;

  @override
  Widget build(BuildContext context) {
    const kinds = [TaskListKind.upcoming, TaskListKind.noDate, TaskListKind.completed, TaskListKind.allOpen];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Row(
        children: [
          for (final k in kinds)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ActionChip(
                key: Key('list-${k.name}'),
                label: Text(k == TaskListKind.completed
                    ? k.title
                    : '${k.title} ${buildTaskList(all, k, today: today, mineOnly: mineOnly, include: include).length}'),
                onPressed: () => context.push('/list/${k.name}'),
              ),
            ),
        ],
      ),
    );
  }
}

/// Favorite projects as one-tap shortcuts.
class _FavoriteChips extends StatelessWidget {
  const _FavoriteChips(this.favorites);
  final List<(Connection, Project)> favorites;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader('Favorite projects'),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              for (final (c, p) in favorites)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ActionChip(
                    key: Key('fav-${p.externalId}'),
                    avatar: p.emoji == null ? const Icon(Icons.star, size: 16, color: Palette.amber) : Text(p.emoji!),
                    label: Text(p.name),
                    onPressed: () => context.push('/projects/${c.id}/${p.externalId}'),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class NoConnections extends ConsumerWidget {
  const NoConnections({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return EmptyState(
      icon: Icons.dns_outlined,
      title: 'Connect your first server',
      body: 'Projects and tasks come straight from your own Plane server. Nothing goes through ours.',
      action: Column(
        children: [
          FilledButton.icon(
            key: const Key('addFirstConnection'),
            onPressed: () => context.push('/connections/add'),
            icon: const Icon(Icons.add),
            label: const Text('Add connection'),
          ),
          const SizedBox(height: 8),
          TextButton(
            key: const Key('tryDemo'),
            onPressed: () async {
              // Read both first: adding connections replaces this widget, and
              // `ref` cannot be used once it is gone.
              final connections = ref.read(connectionRepositoryProvider);
              final sync = ref.read(projectSyncProvider);
              await connections.addDemo();
              await sync.syncAll();
            },
            child: const Text('Try with demo data'),
          ),
        ],
      ),
    );
  }
}

import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';
import '../../domain/adapters/provider_adapter.dart';
import '../connections/connection_repository.dart';
import '../tasks/task_repository.dart';
import '../tasks/task_store.dart';

/// Builds an FTS5 query from what the user typed: each word becomes a quoted
/// prefix term, so quotes, `-`, `*`, `:` and other syntax are plain text.
String ftsQuery(String input) {
  final words = input
      .split(RegExp(r'\s+'))
      .map((w) => w.replaceAll('"', '').trim())
      .where((w) => w.isNotEmpty)
      .take(8);
  return words.map((w) => '"$w"*').join(' ');
}

/// `WEB-42` style key, case-insensitive.
final _keyPattern = RegExp(r'^\s*([A-Za-z][A-Za-z0-9]{0,11})-(\d+)\s*$');

({String identifier, int sequence})? parseTaskKey(String input) {
  final m = _keyPattern.firstMatch(input);
  return m == null ? null : (identifier: m[1]!.toUpperCase(), sequence: int.parse(m[2]!));
}

class SearchResults {
  const SearchResults({this.keyMatch, this.tasks = const [], this.projects = const []});
  final TaskItem? keyMatch;
  final List<TaskItem> tasks;
  final List<(Connection, Project)> projects;
  bool get isEmpty => keyMatch == null && tasks.isEmpty && projects.isEmpty;
}

/// A hit from the provider's own search, not yet in the local cache.
class RemoteHit {
  const RemoteHit({required this.connection, required this.project, required this.taskId, required this.name, required this.key});
  final Connection connection;
  final Project project;
  final String taskId;
  final String name;
  final String key;
}

class SearchRepository {
  SearchRepository({required AppDatabase db, required ConnectionRepository connections, required TaskRepository tasks})
      : _db = db,
        _connections = connections,
        _tasks = tasks,
        _store = TaskStore(db);

  final AppDatabase _db;
  final ConnectionRepository _connections;
  final TaskRepository _tasks;
  final TaskStore _store;

  /// Local search over the cache. Works offline.
  Future<SearchResults> search(String input, {int limit = 100}) async {
    final key = parseTaskKey(input);
    TaskItem? keyMatch;
    if (key != null) keyMatch = await _byKey(key.identifier, key.sequence);

    final q = ftsQuery(input);
    if (q.isEmpty) return SearchResults(keyMatch: keyMatch);
    final rows = await _db.customSelect(
      'SELECT kind, connection_id, ref_id, task_id FROM search_index WHERE search_index MATCH ? '
      'ORDER BY bm25(search_index, 0, 0, 0, 0, 3.0, 1.0) LIMIT ?',
      variables: [Variable.withString(q), Variable.withInt(limit * 2)],
    ).get();

    final taskKeys = <(String, String)>[];
    final projectKeys = <(String, String)>[];
    for (final r in rows) {
      final c = r.read<String>('connection_id');
      if (r.read<String>('kind') == 'project') {
        projectKeys.add((c, r.read<String>('ref_id')));
      } else {
        final k = (c, r.read<String>('task_id'));
        if (!taskKeys.contains(k)) taskKeys.add(k);
      }
    }
    final items = await _tasks.tasksByKeys(taskKeys.take(limit).toList());
    final projects = await _projects(projectKeys);
    return SearchResults(
      keyMatch: keyMatch,
      tasks: items.where((i) => i.id != keyMatch?.id).toList(),
      projects: projects,
    );
  }

  Future<TaskItem?> _byKey(String identifier, int sequence) async {
    final row = await (_db.select(_db.tasks).join([
      innerJoin(_db.projects,
          _db.projects.connectionId.equalsExp(_db.tasks.connectionId) & _db.projects.externalId.equalsExp(_db.tasks.projectId)),
    ])
          ..where(_db.projects.identifier.upper().equals(identifier) &
              _db.tasks.sequenceId.equals(sequence) &
              _db.tasks.deleted.equals(false))
          ..limit(1))
        .getSingleOrNull();
    if (row == null) return null;
    final t = row.readTable(_db.tasks);
    return (await _tasks.tasksByKeys([(t.connectionId, t.externalId)])).firstOrNull;
  }

  Future<List<(Connection, Project)>> _projects(List<(String, String)> keys) async {
    if (keys.isEmpty) return const [];
    final all = await (_db.select(_db.projects).join([
      innerJoin(_db.connections, _db.connections.id.equalsExp(_db.projects.connectionId)),
    ])
          ..where(_db.projects.deleted.equals(false) & _db.connections.enabled.equals(true)))
        .get();
    final wanted = keys.toSet();
    return [
      for (final r in all)
        if (wanted.contains((r.readTable(_db.projects).connectionId, r.readTable(_db.projects).externalId)))
          (r.readTable(_db.connections), r.readTable(_db.projects)),
    ];
  }

  /// Asks each enabled connection's server. Errors of one server are
  /// skipped so the others still answer.
  Future<List<RemoteHit>> searchServers(String input) async {
    final text = input.trim();
    if (text.length < 2) return const [];
    final connections = (await _connections.all()).where((c) => c.enabled).toList();
    final hits = <RemoteHit>[];
    for (final c in connections) {
      try {
        final adapter = await _connections.adapterFor(c);
        if (!adapter.capabilities.remoteSearch) continue;
        final workspaces = await (_db.select(_db.workspaces)..where((w) => w.connectionId.equals(c.id))).get();
        final projects = await (_db.select(_db.projects)..where((p) => p.connectionId.equals(c.id))).get();
        for (final ws in workspaces) {
          for (final h in await adapter.searchTasks(ws.slug, text)) {
            final p = projects.where((p) => p.externalId == h.projectId).firstOrNull;
            if (p == null) continue;
            hits.add(RemoteHit(connection: c, project: p, taskId: h.id, name: h.name, key: '${p.identifier}-${h.sequenceId}'));
          }
        }
      } on ProviderException {
        continue;
      }
    }
    return hits;
  }

  /// Fetches a task found on the server and stores it, so it can be opened.
  /// Throws [ProviderException], e.g. notFound when it was deleted meanwhile.
  Future<void> fetch(RemoteHit hit) async {
    final adapter = await _connections.adapterFor(hit.connection);
    final t = await adapter.task(hit.project.workspaceSlug, hit.project.externalId, hit.taskId);
    await _store.upsertTasks(hit.connection.id, [t], DateTime.now());
  }
}

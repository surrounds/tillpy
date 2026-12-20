import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';
import '../../domain/adapters/provider_adapter.dart';
import 'task_store.dart';

/// Pulls tasks of one project:
/// 1. metadata (states, labels, members) once a day, or when a task points to
///    a state that is not stored yet;
/// 2. delta: tasks changed since the last cursor, newest first;
/// 3. sweep: every task without descriptions, every [sweepEvery] or on
///    demand. Marks tasks the server no longer returns as deleted.
class TaskSync {
  TaskSync({
    required AppDatabase db,
    DateTime Function()? now,
    this.metaEvery = const Duration(hours: 24),
    this.sweepEvery = const Duration(hours: 6),
  })  : _db = db,
        _store = TaskStore(db),
        _now = now ?? DateTime.now;

  final AppDatabase _db;
  final TaskStore _store;
  final DateTime Function() _now;
  final Duration metaEvery;
  final Duration sweepEvery;

  static String metaScope(String projectId) => 'meta:$projectId';
  static String deltaScope(String projectId) => 'tasks:$projectId';
  static String sweepScope(String projectId) => 'sweep:$projectId';

  /// Returns how many tasks arrived. Throws [ProviderException].
  Future<int> syncProject(
    ProviderAdapter adapter,
    String connectionId,
    Project project, {
    bool forceSweep = false,
  }) async {
    final pid = project.externalId;
    final ws = project.workspaceSlug;
    final now = _now();

    final metaAt = await _store.cursor(connectionId, metaScope(pid));
    var metaFetched = false;
    if (metaAt == null || now.difference(metaAt) >= metaEvery) {
      await _syncMeta(adapter, connectionId, ws, pid);
      metaFetched = true;
    }

    final since = await _store.cursor(connectionId, deltaScope(pid));
    var count = 0;
    DateTime? newest;
    await for (final page in adapter.tasksChangedSince(ws, pid, since)) {
      await _store.upsertTasks(connectionId, page.items, now);
      count += page.items.length;
      for (final t in page.items) {
        if (newest == null || t.updatedAt.isAfter(newest)) newest = t.updatedAt;
      }
    }
    // The cursor is the server's own newest timestamp, never the device clock.
    if (newest != null && (since == null || newest.isAfter(since))) {
      await _store.setCursor(connectionId, deltaScope(pid), newest);
    }

    final sweptAt = await _store.cursor(connectionId, sweepScope(pid));
    if (since == null && !forceSweep) {
      // A first sync listed every task through the delta already.
      await _store.setCursor(connectionId, sweepScope(pid), now);
    } else if (forceSweep || sweptAt == null || now.difference(sweptAt) >= sweepEvery) {
      await _sweep(adapter, connectionId, ws, pid, now);
    }

    if (!metaFetched && await _hasUnknownStates(connectionId, pid)) {
      await _syncMeta(adapter, connectionId, ws, pid);
    }
    return count;
  }

  Future<void> _syncMeta(ProviderAdapter adapter, String connectionId, String ws, String pid) async {
    final meta = await adapter.projectMeta(ws, pid);
    await _store.saveMeta(connectionId, pid, meta);
    await _store.setCursor(connectionId, metaScope(pid), _now());
  }

  Future<void> _sweep(ProviderAdapter adapter, String connectionId, String ws, String pid, DateTime now) async {
    final seen = <String>{};
    await for (final page in adapter.taskSweep(ws, pid)) {
      seen.addAll(page.items.map((t) => t.id));
      await _store.upsertTasks(connectionId, page.items, now);
    }
    // Only reached when every page arrived: a partial listing never deletes.
    await (_db.update(_db.tasks)
          ..where((t) =>
              t.connectionId.equals(connectionId) &
              t.projectId.equals(pid) &
              t.deleted.equals(false) &
              t.externalId.isNotIn(seen)))
        .write(const TasksCompanion(deleted: Value(true)));
    await _store.setCursor(connectionId, sweepScope(pid), now);
  }

  Future<bool> _hasUnknownStates(String connectionId, String pid) async {
    final row = await _db.customSelect(
      'SELECT 1 FROM tasks t WHERE t.connection_id = ? AND t.project_id = ? AND t.deleted = 0 '
      'AND t.state_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM task_states s '
      'WHERE s.connection_id = t.connection_id AND s.external_id = t.state_id) LIMIT 1',
      variables: [Variable.withString(connectionId), Variable.withString(pid)],
      readsFrom: {_db.tasks, _db.taskStates},
    ).getSingleOrNull();
    return row != null;
  }
}

import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';
import '../../domain/entities/tasks.dart';
import '../connections/connection_repository.dart';
import 'task_store.dart';

/// A task row with what the UI needs around it.
class TaskItem {
  const TaskItem({
    required this.connection,
    required this.project,
    required this.task,
    required this.state,
    required this.mine,
  });

  final Connection connection;
  final Project project;
  final Task task;
  final TaskState? state;

  /// Assigned to the user of this connection.
  final bool mine;

  TaskCategory get category => TaskCategory.fromName(state?.category);
  TaskPriority get priority => TaskPriority.fromName(task.priority);
  LocalDate? get startDate => LocalDate.tryParse(task.startDate);
  LocalDate? get dueDate => LocalDate.tryParse(task.dueDate);

  /// Human key, e.g. `WEB-42`.
  String get key => '${project.identifier}-${task.sequenceId}';
  String get id => task.externalId;
  String get connectionId => connection.id;
}

class CommentItem {
  const CommentItem(this.comment, this.author);
  final Comment comment;
  final Member? author;
}

/// Reads tasks from the local database and sends edits to the provider.
/// Edits are optimistic: the database changes first, and is put back if the
/// server refuses.
class TaskRepository {
  TaskRepository({required AppDatabase db, required ConnectionRepository connections, DateTime Function()? now})
      : _db = db,
        _connections = connections,
        _store = TaskStore(db),
        _now = now ?? DateTime.now;

  final AppDatabase _db;
  final ConnectionRepository _connections;
  final TaskStore _store;
  final DateTime Function() _now;

  // ---------------------------------------------------------------- reading

  Stream<List<TaskItem>> watchTasks({String? connectionId, String? projectId, String? parentId, String? taskId}) =>
      _query(connectionId: connectionId, projectId: projectId, parentId: parentId, taskIds: taskId == null ? null : [taskId])
          .watch();

  _TaskQuery _query({String? connectionId, String? projectId, String? parentId, List<String>? taskIds}) {
    final t = _db.tasks;
    final p = _db.projects;
    final c = _db.connections;
    final s = _db.taskStates;
    final a = _db.taskAssignees;
    final mine = existsQuery(_db.selectOnly(a)
      ..addColumns([a.memberId])
      ..where(a.connectionId.equalsExp(t.connectionId) & a.taskId.equalsExp(t.externalId) & a.memberId.equalsExp(c.remoteUserId)));
    final q = _db.select(t).join([
      innerJoin(p, p.connectionId.equalsExp(t.connectionId) & p.externalId.equalsExp(t.projectId)),
      innerJoin(c, c.id.equalsExp(t.connectionId)),
      leftOuterJoin(s, s.connectionId.equalsExp(t.connectionId) & s.externalId.equalsExp(t.stateId)),
    ])
      ..addColumns([mine]);
    Expression<bool> where = t.deleted.equals(false) &
        p.deleted.equals(false) &
        p.archived.equals(false) &
        c.enabled.equals(true);
    if (connectionId != null) where = where & t.connectionId.equals(connectionId);
    if (projectId != null) where = where & t.projectId.equals(projectId);
    if (parentId != null) where = where & t.parentId.equals(parentId);
    if (taskIds != null) where = where & t.externalId.isIn(taskIds);
    q
      ..where(where)
      ..orderBy([OrderingTerm.desc(t.remoteUpdatedAt)]);
    return _TaskQuery(
      q,
      (r) => TaskItem(
        connection: r.readTable(c),
        project: r.readTable(p),
        task: r.readTable(t),
        state: r.readTableOrNull(s),
        mine: r.read(mine) ?? false,
      ),
    );
  }

  /// Every visible task, read once.
  Future<List<TaskItem>> allTasks() => _query().get();

  /// Tasks by (connection id, task id), in the order given.
  Future<List<TaskItem>> tasksByKeys(List<(String, String)> keys) async {
    if (keys.isEmpty) return const [];
    final byConnection = <String, List<String>>{};
    for (final (c, t) in keys) {
      (byConnection[c] ??= []).add(t);
    }
    final found = <(String, String), TaskItem>{};
    for (final MapEntry(key: c, value: ids) in byConnection.entries) {
      for (final i in await _query(connectionId: c, taskIds: ids).get()) {
        found[(c, i.id)] = i;
      }
    }
    return [for (final k in keys) ?found[k]];
  }

  /// Task counts per project and status category, keyed `connectionId/projectId`.
  Stream<Map<String, Map<TaskCategory, int>>> watchProjectStats() {
    return _db
        .customSelect(
          'SELECT t.connection_id AS c, t.project_id AS p, COALESCE(s.category, ?) AS cat, COUNT(*) AS n '
          'FROM tasks t LEFT JOIN task_states s ON s.connection_id = t.connection_id AND s.external_id = t.state_id '
          'WHERE t.deleted = 0 GROUP BY t.connection_id, t.project_id, cat',
          variables: [Variable.withString(TaskCategory.todo.name)],
          readsFrom: {_db.tasks, _db.taskStates},
        )
        .watch()
        .map((rows) {
      final out = <String, Map<TaskCategory, int>>{};
      for (final r in rows) {
        final key = '${r.read<String>('c')}/${r.read<String>('p')}';
        (out[key] ??= {})[TaskCategory.fromName(r.read<String>('cat'))] = r.read<int>('n');
      }
      return out;
    });
  }

  Stream<TaskItem?> watchTask(String connectionId, String taskId) =>
      watchTasks(connectionId: connectionId, taskId: taskId).map((items) => items.firstOrNull);

  Stream<List<Member>> watchAssignees(String connectionId, String taskId) {
    final a = _db.taskAssignees;
    final m = _db.members;
    final q = _db.select(a).join([
      leftOuterJoin(m, m.connectionId.equalsExp(a.connectionId) & m.externalId.equalsExp(a.memberId)),
    ])
      ..where(a.connectionId.equals(connectionId) & a.taskId.equals(taskId));
    return q.watch().map((rows) => [
          for (final r in rows)
            r.readTableOrNull(m) ??
                Member(connectionId: connectionId, externalId: r.readTable(a).memberId, displayName: 'Unknown member'),
        ]);
  }

  Stream<List<Label>> watchTaskLabels(String connectionId, String taskId) {
    final tl = _db.taskLabels;
    final l = _db.labels;
    final q = _db.select(tl).join([
      innerJoin(l, l.connectionId.equalsExp(tl.connectionId) & l.externalId.equalsExp(tl.labelId)),
    ])
      ..where(tl.connectionId.equals(connectionId) & tl.taskId.equals(taskId))
      ..orderBy([OrderingTerm.asc(l.name.collate(Collate.noCase))]);
    return q.watch().map((rows) => [for (final r in rows) r.readTable(l)]);
  }

  Stream<List<CommentItem>> watchComments(String connectionId, String taskId) {
    final cm = _db.comments;
    final m = _db.members;
    final q = _db.select(cm).join([
      leftOuterJoin(m, m.connectionId.equalsExp(cm.connectionId) & m.externalId.equalsExp(cm.authorId)),
    ])
      ..where(cm.connectionId.equals(connectionId) & cm.taskId.equals(taskId))
      ..orderBy([OrderingTerm.asc(cm.createdAt)]);
    return q.watch().map((rows) => [for (final r in rows) CommentItem(r.readTable(cm), r.readTableOrNull(m))]);
  }

  Stream<List<TaskState>> watchStates(String connectionId, String projectId) => (_db.select(_db.taskStates)
        ..where((s) => s.connectionId.equals(connectionId) & s.projectId.equals(projectId) & s.deleted.equals(false))
        ..orderBy([(s) => OrderingTerm.asc(s.sequence)]))
      .watch();

  Stream<List<Label>> watchProjectLabels(String connectionId, String projectId) => (_db.select(_db.labels)
        ..where((l) => l.connectionId.equals(connectionId) & l.projectId.equals(projectId) & l.deleted.equals(false))
        ..orderBy([(l) => OrderingTerm.asc(l.name.collate(Collate.noCase))]))
      .watch();

  Stream<List<Member>> watchProjectMembers(String connectionId, String projectId) {
    final pm = _db.projectMembers;
    final m = _db.members;
    final q = _db.select(m).join([
      innerJoin(pm, pm.connectionId.equalsExp(m.connectionId) & pm.memberId.equalsExp(m.externalId)),
    ])
      ..where(pm.connectionId.equals(connectionId) & pm.projectId.equals(projectId))
      ..orderBy([OrderingTerm.asc(m.displayName.collate(Collate.noCase))]);
    return q.watch().map((rows) => [for (final r in rows) r.readTable(m)]);
  }

  // ---------------------------------------------------------------- writing

  /// Fetches the task with its description, and its comments.
  Future<void> refresh(TaskItem item) async {
    final adapter = await _connections.adapterFor(item.connection);
    final ws = item.project.workspaceSlug;
    final fresh = await adapter.task(ws, item.project.externalId, item.id);
    await _store.upsertTasks(item.connectionId, [fresh], _now());
    final comments = await adapter.comments(ws, item.project.externalId, item.id);
    await _store.saveComments(item.connectionId, item.id, comments);
  }

  /// Applies [patch] locally at once, then on the server. Restores the
  /// previous values and rethrows if the server refuses.
  Future<void> update(TaskItem item, TaskPatch patch) async {
    if (patch.isEmpty) return;
    final cid = item.connectionId;
    final before = await (_db.select(_db.tasks)..where((t) => t.connectionId.equals(cid) & t.externalId.equals(item.id)))
        .getSingle();
    final assigneesBefore = await (_db.select(_db.taskAssignees)
          ..where((a) => a.connectionId.equals(cid) & a.taskId.equals(item.id)))
        .get();
    final labelsBefore =
        await (_db.select(_db.taskLabels)..where((l) => l.connectionId.equals(cid) & l.taskId.equals(item.id))).get();

    await _applyLocally(cid, item.id, patch);
    try {
      final adapter = await _connections.adapterFor(item.connection);
      final saved = await adapter.updateTask(item.project.workspaceSlug, item.project.externalId, item.id, patch);
      await _store.upsertTasks(cid, [saved], _now());
    } catch (_) {
      await _db.transaction(() async {
        await _db.into(_db.tasks).insertOnConflictUpdate(before);
        await (_db.delete(_db.taskAssignees)..where((a) => a.connectionId.equals(cid) & a.taskId.equals(item.id))).go();
        await (_db.delete(_db.taskLabels)..where((l) => l.connectionId.equals(cid) & l.taskId.equals(item.id))).go();
        await _db.batch((b) {
          b.insertAll(_db.taskAssignees, assigneesBefore);
          b.insertAll(_db.taskLabels, labelsBefore);
        });
      });
      rethrow;
    }
  }

  Future<void> _applyLocally(String cid, String taskId, TaskPatch patch) async {
    await _db.transaction(() async {
      await (_db.update(_db.tasks)..where((t) => t.connectionId.equals(cid) & t.externalId.equals(taskId))).write(
        TasksCompanion(
          name: patch.name == null ? const Value.absent() : Value(patch.name!.value),
          stateId: patch.stateId == null ? const Value.absent() : Value(patch.stateId!.value),
          priority: patch.priority == null ? const Value.absent() : Value(patch.priority!.value.name),
          parentId: patch.parentId == null ? const Value.absent() : Value(patch.parentId!.value),
          startDate: patch.startDate == null ? const Value.absent() : Value(patch.startDate!.value?.iso),
          dueDate: patch.dueDate == null ? const Value.absent() : Value(patch.dueDate!.value?.iso),
        ),
      );
      if (patch.assigneeIds != null) {
        await (_db.delete(_db.taskAssignees)..where((a) => a.connectionId.equals(cid) & a.taskId.equals(taskId))).go();
        await _db.batch((b) => b.insertAll(_db.taskAssignees, [
              for (final m in patch.assigneeIds!.value.toSet())
                TaskAssigneesCompanion.insert(connectionId: cid, taskId: taskId, memberId: m),
            ]));
      }
      if (patch.labelIds != null) {
        await (_db.delete(_db.taskLabels)..where((l) => l.connectionId.equals(cid) & l.taskId.equals(taskId))).go();
        await _db.batch((b) => b.insertAll(_db.taskLabels, [
              for (final l in patch.labelIds!.value.toSet())
                TaskLabelsCompanion.insert(connectionId: cid, taskId: taskId, labelId: l),
            ]));
      }
    });
  }

  /// Creates a task on the server, then stores it. Returns its id.
  Future<String> create(Connection connection, Project project, CreateTaskInput input) async {
    final adapter = await _connections.adapterFor(connection);
    final created = await adapter.createTask(project.workspaceSlug, input);
    await _store.upsertTasks(connection.id, [created], _now());
    return created.id;
  }

  Future<void> addComment(TaskItem item, String text) async {
    final adapter = await _connections.adapterFor(item.connection);
    final c = await adapter.addComment(item.project.workspaceSlug, item.project.externalId, item.id, text);
    await _store.addComment(item.connectionId, c);
  }

  Future<Uri> webUrl(TaskItem item) async {
    final adapter = await _connections.adapterFor(item.connection);
    return adapter.webUrlForTask(item.project.workspaceSlug, item.project.externalId, item.id, item.key);
  }
}

/// A task query that can be read once or watched.
class _TaskQuery {
  _TaskQuery(this._q, this._map);
  final JoinedSelectStatement<HasResultSet, dynamic> _q;
  final TaskItem Function(TypedResult) _map;

  Future<List<TaskItem>> get() async => (await _q.get()).map(_map).toList();
  Stream<List<TaskItem>> watch() => _q.watch().map((rows) => rows.map(_map).toList());
}

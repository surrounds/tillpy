import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';
import '../../core/text/html_text.dart';
import '../../domain/entities/tasks.dart';

/// Writes provider data into the local tables. Shared by sync and by edits,
/// so both store tasks the same way.
class TaskStore {
  TaskStore(this._db);

  final AppDatabase _db;

  /// Upserts tasks with their assignees and labels. A task without a loaded
  /// description keeps the stored one.
  Future<void> upsertTasks(String connectionId, List<RemoteTask> tasks, DateTime syncedAt) async {
    if (tasks.isEmpty) return;
    await _db.transaction(() async {
      final ids = tasks.map((t) => t.id).toList();
      await _db.batch((b) {
        b.insertAllOnConflictUpdate(_db.tasks, [for (final t in tasks) _companion(connectionId, t, syncedAt)]);
        b.deleteWhere(_db.taskAssignees, (a) => a.connectionId.equals(connectionId) & a.taskId.isIn(ids));
        b.deleteWhere(_db.taskLabels, (l) => l.connectionId.equals(connectionId) & l.taskId.isIn(ids));
        b.insertAll(_db.taskAssignees, [
          for (final t in tasks)
            for (final m in t.assigneeIds.toSet())
              TaskAssigneesCompanion.insert(connectionId: connectionId, taskId: t.id, memberId: m),
        ]);
        b.insertAll(_db.taskLabels, [
          for (final t in tasks)
            for (final l in t.labelIds.toSet())
              TaskLabelsCompanion.insert(connectionId: connectionId, taskId: t.id, labelId: l),
        ]);
      });
    });
  }

  TasksCompanion _companion(String connectionId, RemoteTask t, DateTime syncedAt) {
    return TasksCompanion(
      connectionId: Value(connectionId),
      externalId: Value(t.id),
      projectId: Value(t.projectId),
      sequenceId: Value(t.sequenceId),
      name: Value(t.name),
      descriptionHtml: t.descriptionLoaded ? Value(t.descriptionHtml) : const Value.absent(),
      descriptionText: t.descriptionLoaded ? Value(htmlToPlainText(t.descriptionHtml)) : const Value.absent(),
      stateId: Value(t.stateId),
      priority: Value(t.priority.name),
      parentId: Value(t.parentId),
      startDate: Value(t.startDate?.iso),
      dueDate: Value(t.dueDate?.iso),
      completedAt: Value(t.completedAt),
      createdAt: Value(t.createdAt),
      sortOrder: Value(t.sortOrder),
      remoteUpdatedAt: Value(t.updatedAt),
      localSyncedAt: Value(syncedAt),
      deleted: const Value(false),
    );
  }

  Future<void> saveMeta(String connectionId, String projectId, ProjectMeta meta) async {
    await _db.transaction(() async {
      await _db.batch((b) {
        b.insertAllOnConflictUpdate(_db.taskStates, [
          for (final s in meta.states)
            TaskStatesCompanion.insert(
              connectionId: connectionId,
              externalId: s.id,
              projectId: projectId,
              name: s.name,
              category: s.category.name,
              rawGroup: s.rawGroup,
              color: Value(s.color),
              sequence: Value(s.sequence),
              isDefault: Value(s.isDefault),
              deleted: const Value(false),
            ),
        ]);
        b.insertAllOnConflictUpdate(_db.labels, [
          for (final l in meta.labels)
            LabelsCompanion.insert(
              connectionId: connectionId,
              externalId: l.id,
              projectId: projectId,
              name: l.name,
              color: Value(l.color),
              parentId: Value(l.parentId),
              deleted: const Value(false),
            ),
        ]);
        b.insertAllOnConflictUpdate(_db.members, [
          for (final m in meta.members)
            MembersCompanion.insert(
              connectionId: connectionId,
              externalId: m.id,
              displayName: m.displayName,
              email: Value(m.email),
              avatarUrl: Value(m.avatarUrl),
            ),
        ]);
        b.deleteWhere(
            _db.projectMembers, (pm) => pm.connectionId.equals(connectionId) & pm.projectId.equals(projectId));
        b.insertAll(_db.projectMembers, [
          for (final m in meta.members)
            ProjectMembersCompanion.insert(connectionId: connectionId, projectId: projectId, memberId: m.id),
        ], mode: InsertMode.insertOrIgnore);
      });
      final stateIds = meta.states.map((s) => s.id).toList();
      await (_db.update(_db.taskStates)
            ..where((s) => s.connectionId.equals(connectionId) & s.projectId.equals(projectId) & s.externalId.isNotIn(stateIds)))
          .write(const TaskStatesCompanion(deleted: Value(true)));
      final labelIds = meta.labels.map((l) => l.id).toList();
      await (_db.update(_db.labels)
            ..where((l) => l.connectionId.equals(connectionId) & l.projectId.equals(projectId) & l.externalId.isNotIn(labelIds)))
          .write(const LabelsCompanion(deleted: Value(true)));
    });
  }

  Future<void> saveComments(String connectionId, String taskId, List<RemoteComment> comments) async {
    await _db.transaction(() async {
      await (_db.delete(_db.comments)..where((c) => c.connectionId.equals(connectionId) & c.taskId.equals(taskId))).go();
      await _db.batch((b) => b.insertAll(_db.comments, [
            for (final c in comments) _comment(connectionId, c),
          ]));
    });
  }

  Future<void> addComment(String connectionId, RemoteComment c) =>
      _db.into(_db.comments).insertOnConflictUpdate(_comment(connectionId, c));

  CommentsCompanion _comment(String connectionId, RemoteComment c) => CommentsCompanion.insert(
        connectionId: connectionId,
        externalId: c.id,
        taskId: c.taskId,
        bodyHtml: c.bodyHtml,
        bodyText: htmlToPlainText(c.bodyHtml),
        authorId: Value(c.authorId),
        createdAt: c.createdAt,
        remoteUpdatedAt: c.updatedAt,
      );

  Future<DateTime?> cursor(String connectionId, String scope) async {
    final row = await (_db.select(_db.syncCursors)
          ..where((c) => c.connectionId.equals(connectionId) & c.scope.equals(scope)))
        .getSingleOrNull();
    return row?.value;
  }

  Future<void> setCursor(String connectionId, String scope, DateTime value) => _db
      .into(_db.syncCursors)
      .insertOnConflictUpdate(SyncCursorsCompanion.insert(connectionId: connectionId, scope: scope, value: value));
}

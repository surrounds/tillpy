import 'dart:async';

import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';
import '../../domain/adapters/provider_adapter.dart';
import '../connections/connection_repository.dart';
import '../tasks/task_sync.dart';

/// Outcome of syncing one connection.
class SyncOutcome {
  const SyncOutcome(this.connectionId, {this.error, this.projects = 0, this.tasks = 0, this.skippedProjects = 0});
  final String connectionId;
  final ProviderException? error;
  final int projects;
  final int tasks;

  /// Projects the token may list but not open (403/404). They do not fail
  /// the connection.
  final int skippedProjects;
  bool get ok => error == null;
}

/// Projects done out of total, while a connection syncs its tasks.
typedef SyncProgress = ({int done, int total});

/// Pulls projects and their tasks into the local database. Each connection
/// syncs on its own; one failing server never blocks the others.
class ProjectSync {
  ProjectSync({
    required AppDatabase db,
    required ConnectionRepository connections,
    TaskSync? taskSync,
    DateTime Function()? now,
  })  : _db = db,
        _connections = connections,
        _now = now ?? DateTime.now,
        _tasks = taskSync ?? TaskSync(db: db, now: now);

  final AppDatabase _db;
  final ConnectionRepository _connections;
  final DateTime Function() _now;
  final TaskSync _tasks;
  final Map<String, Future<SyncOutcome>> _running = {};
  final Map<String, SyncProgress> _progress = {};
  final _progressController = StreamController<Map<String, SyncProgress>>.broadcast();

  /// Per connection, while its tasks sync. Empty when nothing runs.
  Stream<Map<String, SyncProgress>> get progress async* {
    yield Map.of(_progress);
    yield* _progressController.stream;
  }

  void _report(String connectionId, SyncProgress? p) {
    if (p == null) {
      _progress.remove(connectionId);
    } else {
      _progress[connectionId] = p;
    }
    _progressController.add(Map.of(_progress));
  }

  /// [forceSweep] also re-lists every task to catch deletions (pull to refresh).
  Future<List<SyncOutcome>> syncAll({bool forceSweep = false}) async {
    final all = (await _connections.all()).where((c) => c.enabled).toList();
    return Future.wait(all.map((c) => syncConnection(c, forceSweep: forceSweep)));
  }

  /// A second call while a sync of the same connection runs joins it.
  Future<SyncOutcome> syncConnection(Connection connection, {bool forceSweep = false}) {
    final running = _running[connection.id];
    if (running != null) return running;
    // Block body on purpose: an arrow would return the removed future, and
    // whenComplete would then wait for the future it is part of.
    final future = _syncConnection(connection, forceSweep: forceSweep).whenComplete(() {
      _running.remove(connection.id);
    });
    return _running[connection.id] = future;
  }

  Future<SyncOutcome> _syncConnection(Connection connection, {required bool forceSweep}) async {
    try {
      final adapter = await _connections.adapterFor(connection);
      final workspaces = await (_db.select(_db.workspaces)..where((w) => w.connectionId.equals(connection.id))).get();
      var count = 0;
      for (final ws in workspaces) {
        count += await _syncWorkspace(adapter, connection.id, ws.slug);
      }
      final projects = await (_db.select(_db.projects)
            ..where((p) =>
                p.connectionId.equals(connection.id) &
                p.deleted.equals(false) &
                p.archived.equals(false) &
                p.isMember.equals(true)))
          .get();
      var tasks = 0;
      var skipped = 0;
      try {
        for (final (i, p) in projects.indexed) {
          _report(connection.id, (done: i, total: projects.length));
          try {
            tasks += await _tasks.syncProject(adapter, connection.id, p, forceSweep: forceSweep);
          } on ProviderException catch (e) {
            if (e.kind != ProviderErrorKind.forbidden && e.kind != ProviderErrorKind.notFound) rethrow;
            skipped++;
          }
        }
      } finally {
        _report(connection.id, null);
      }
      await _connections.recordSync(connection.id);
      return SyncOutcome(connection.id, projects: count, tasks: tasks, skippedProjects: skipped);
    } on ProviderException catch (e) {
      await _connections.recordSync(connection.id, error: e.kind);
      return SyncOutcome(connection.id, error: e);
    } catch (e) {
      final err = ProviderException(ProviderErrorKind.unexpected, e.runtimeType.toString());
      await _connections.recordSync(connection.id, error: err.kind);
      return SyncOutcome(connection.id, error: err);
    }
  }

  Future<int> _syncWorkspace(ProviderAdapter adapter, String connectionId, String slug) async {
    final syncedAt = _now();
    final seen = <String>{};
    await for (final page in adapter.projects(slug)) {
      for (final p in page.items) {
        seen.add(p.id);
      }
      // Upsert, not insert-or-replace: REPLACE deletes the row first, which
      // would cascade to tasks that reference the project.
      await _db.batch((b) => b.insertAllOnConflictUpdate(_db.projects, [
            for (final p in page.items)
              ProjectsCompanion.insert(
                connectionId: connectionId,
                externalId: p.id,
                workspaceSlug: slug,
                name: p.name,
                identifier: p.identifier,
                description: Value(p.description),
                emoji: Value(p.emoji),
                color: Value(p.color),
                isMember: Value(p.isMember),
                archived: Value(p.archived),
                remoteUpdatedAt: p.updatedAt,
                localSyncedAt: syncedAt,
                deleted: const Value(false),
              ),
          ]));
    }
    // Only reached when every page arrived, so a partial fetch never marks
    // projects as deleted.
    await (_db.update(_db.projects)
          ..where((p) => p.connectionId.equals(connectionId) & p.workspaceSlug.equals(slug) & p.externalId.isNotIn(seen)))
        .write(const ProjectsCompanion(deleted: Value(true)));
    return seen.length;
  }

  /// Visible projects with their connection, sorted for display.
  Stream<List<(Connection, Project)>> watchProjects() {
    final q = _db.select(_db.projects).join([
      innerJoin(_db.connections, _db.connections.id.equalsExp(_db.projects.connectionId)),
    ])
      ..where(_db.projects.deleted.equals(false) &
          _db.projects.archived.equals(false) &
          _db.connections.enabled.equals(true))
      ..orderBy([
        OrderingTerm.asc(_db.connections.createdAt),
        OrderingTerm.asc(_db.projects.workspaceSlug),
        OrderingTerm.asc(_db.projects.name.collate(Collate.noCase)),
      ]);
    return q.watch().map((rows) => [
          for (final r in rows) (r.readTable(_db.connections), r.readTable(_db.projects)),
        ]);
  }
}

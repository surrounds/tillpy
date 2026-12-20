import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';
import '../../domain/adapters/provider_adapter.dart';
import '../connections/connection_repository.dart';

/// Outcome of syncing one connection.
class SyncOutcome {
  const SyncOutcome(this.connectionId, {this.error, this.projects = 0});
  final String connectionId;
  final ProviderException? error;
  final int projects;
  bool get ok => error == null;
}

/// Pulls projects into the local database. Each connection syncs on its own;
/// one failing server never blocks the others.
class ProjectSync {
  ProjectSync({required AppDatabase db, required ConnectionRepository connections, DateTime Function()? now})
      : _db = db,
        _connections = connections,
        _now = now ?? DateTime.now;

  final AppDatabase _db;
  final ConnectionRepository _connections;
  final DateTime Function() _now;

  Future<List<SyncOutcome>> syncAll() async {
    final all = (await _connections.all()).where((c) => c.enabled).toList();
    return Future.wait(all.map(syncConnection));
  }

  Future<SyncOutcome> syncConnection(Connection connection) async {
    try {
      final adapter = await _connections.adapterFor(connection);
      final workspaces = await (_db.select(_db.workspaces)..where((w) => w.connectionId.equals(connection.id))).get();
      var count = 0;
      for (final ws in workspaces) {
        count += await _syncWorkspace(adapter, connection.id, ws.slug);
      }
      await _connections.recordSync(connection.id);
      return SyncOutcome(connection.id, projects: count);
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
      ..where(_db.projects.deleted.equals(false) & _db.projects.archived.equals(false))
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

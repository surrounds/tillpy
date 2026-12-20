import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/app_database.dart';
import '../../core/network/request_scheduler.dart';
import '../../core/network/server_address.dart';
import '../../core/security/credential_store.dart';
import '../../domain/adapters/provider_adapter.dart';
import '../../domain/entities/remote.dart';
import '../../integrations/demo/demo_adapter.dart';

typedef AdapterFactory = ProviderAdapter Function(
  ProviderType type,
  Uri baseUrl,
  String token,
  RequestScheduler scheduler,
);

/// Result of checking a server and workspace before saving.
class ConnectionCheck {
  const ConnectionCheck({required this.address, required this.probe, required this.workspace});
  final ServerAddress address;
  final ConnectionProbe probe;
  final RemoteWorkspace workspace;
}

/// Owns connections: their rows, tokens and per-connection request schedulers.
class ConnectionRepository {
  ConnectionRepository({
    required AppDatabase db,
    required CredentialStore credentials,
    required AdapterFactory adapterFactory,
    DateTime Function()? now,
  })  : _db = db,
        _credentials = credentials,
        _adapterFactory = adapterFactory,
        _now = now ?? DateTime.now;

  final AppDatabase _db;
  final CredentialStore _credentials;
  final AdapterFactory _adapterFactory;
  final DateTime Function() _now;
  final Map<String, RequestScheduler> _schedulers = {};

  Stream<List<Connection>> watchAll() =>
      (_db.select(_db.connections)..orderBy([(c) => OrderingTerm.asc(c.createdAt)])).watch();

  Future<List<Connection>> all() => _db.select(_db.connections).get();

  Stream<List<Workspace>> watchWorkspaces() => _db.select(_db.workspaces).watch();

  /// Checks server, token and workspace. Throws [ProviderException].
  Future<ConnectionCheck> check({
    required ProviderType type,
    required ServerAddress address,
    required String token,
    required String workspaceSlug,
  }) async {
    final scheduler = RequestScheduler();
    try {
      final adapter = _adapterFactory(type, address.origin, token.trim(), scheduler);
      final probe = await adapter.probe();
      final workspace = await adapter.resolveWorkspace(workspaceSlug.trim());
      return ConnectionCheck(address: address, probe: probe, workspace: workspace);
    } finally {
      scheduler.dispose();
    }
  }

  /// Saves a checked connection. Returns its id.
  Future<String> add({
    required ProviderType type,
    required String name,
    required int color,
    required String token,
    required ConnectionCheck check,
  }) async {
    final id = const Uuid().v4();
    await _credentials.write(id, token.trim());
    try {
      await _db.transaction(() async {
        await _db.into(_db.connections).insert(ConnectionsCompanion.insert(
              id: id,
              name: name.trim(),
              providerType: type.id,
              baseUrl: check.address.origin.toString(),
              color: color,
              remoteUserId: check.probe.user.id,
              remoteUserName: check.probe.user.displayName,
              serverVersion: Value(check.probe.serverVersion),
              createdAt: _now(),
            ));
        await _db.into(_db.workspaces).insert(WorkspacesCompanion.insert(
              connectionId: id,
              slug: check.workspace.slug,
              name: check.workspace.name,
            ));
      });
    } catch (_) {
      await _credentials.delete(id);
      rethrow;
    }
    return id;
  }

  /// Adds the two demo connections (sample data, no server).
  Future<void> addDemo() async {
    const names = {'acme': 'Acme (demo)', 'homelab': 'Home lab (demo)'};
    const colors = {'acme': 0xFFB5523B, 'homelab': 0xFF2E7D6B};
    for (final host in DemoServer.hosts) {
      final baseUrl = Uri.parse('demo://$host');
      final adapter = DemoAdapter(baseUrl);
      final probe = await adapter.probe();
      final ws = await adapter.resolveWorkspace(DemoAdapter.workspace);
      final id = const Uuid().v4();
      // The demo needs no secret; a placeholder keeps one code path.
      await _credentials.write(id, 'demo');
      await _db.transaction(() async {
        await _db.into(_db.connections).insert(ConnectionsCompanion.insert(
              id: id,
              name: names[host]!,
              providerType: ProviderType.demo.id,
              baseUrl: baseUrl.toString(),
              color: colors[host]!,
              remoteUserId: probe.user.id,
              remoteUserName: probe.user.displayName,
              serverVersion: Value(probe.serverVersion),
              createdAt: _now(),
            ));
        await _db.into(_db.workspaces).insert(WorkspacesCompanion.insert(connectionId: id, slug: ws.slug, name: ws.name));
      });
    }
  }

  Future<void> rename(String id, String name) => (_db.update(_db.connections)..where((c) => c.id.equals(id)))
      .write(ConnectionsCompanion(name: Value(name.trim())));

  Future<void> setColor(String id, int color) =>
      (_db.update(_db.connections)..where((c) => c.id.equals(id))).write(ConnectionsCompanion(color: Value(color)));

  /// A paused connection keeps its cache but is not synced, and its tasks are
  /// hidden from lists.
  Future<void> setEnabled(String id, bool enabled) => (_db.update(_db.connections)..where((c) => c.id.equals(id)))
      .write(ConnectionsCompanion(enabled: Value(enabled)));

  /// Checks access to another workspace on the same server and adds it.
  /// Throws [ProviderException].
  Future<void> addWorkspace(Connection c, String slug) async {
    final adapter = await adapterFor(c);
    final ws = await adapter.resolveWorkspace(slug.trim());
    await _db.into(_db.workspaces).insert(
          WorkspacesCompanion.insert(connectionId: c.id, slug: ws.slug, name: ws.name),
          mode: InsertMode.insertOrIgnore,
        );
  }

  /// Removes a workspace and everything cached from it. The last workspace
  /// of a connection cannot be removed; remove the connection instead.
  Future<void> removeWorkspace(String connectionId, String slug) async {
    await _db.transaction(() async {
      final count = await (_db.select(_db.workspaces)..where((w) => w.connectionId.equals(connectionId))).get();
      if (count.length <= 1) throw StateError('A connection needs at least one workspace');
      final projectIds = (await (_db.select(_db.projects)
                ..where((p) => p.connectionId.equals(connectionId) & p.workspaceSlug.equals(slug)))
              .get())
          .map((p) => p.externalId)
          .toList();
      final taskIds = (await (_db.select(_db.tasks)
                ..where((t) => t.connectionId.equals(connectionId) & t.projectId.isIn(projectIds)))
              .get())
          .map((t) => t.externalId)
          .toList();
      await (_db.delete(_db.taskAssignees)..where((a) => a.connectionId.equals(connectionId) & a.taskId.isIn(taskIds))).go();
      await (_db.delete(_db.taskLabels)..where((l) => l.connectionId.equals(connectionId) & l.taskId.isIn(taskIds))).go();
      await (_db.delete(_db.comments)..where((m) => m.connectionId.equals(connectionId) & m.taskId.isIn(taskIds))).go();
      await (_db.delete(_db.taskReminders)..where((r) => r.connectionId.equals(connectionId) & r.taskId.isIn(taskIds))).go();
      await (_db.delete(_db.favorites)..where((f) => f.connectionId.equals(connectionId) & f.projectId.isIn(projectIds))).go();
      await (_db.delete(_db.tasks)..where((t) => t.connectionId.equals(connectionId) & t.projectId.isIn(projectIds))).go();
      await (_db.delete(_db.taskStates)..where((t) => t.connectionId.equals(connectionId) & t.projectId.isIn(projectIds))).go();
      await (_db.delete(_db.labels)..where((t) => t.connectionId.equals(connectionId) & t.projectId.isIn(projectIds))).go();
      await (_db.delete(_db.projectMembers)..where((t) => t.connectionId.equals(connectionId) & t.projectId.isIn(projectIds))).go();
      for (final pid in projectIds) {
        await (_db.delete(_db.syncCursors)..where((c) => c.connectionId.equals(connectionId) & c.scope.like('%:$pid'))).go();
      }
      await (_db.delete(_db.projects)..where((p) => p.connectionId.equals(connectionId) & p.workspaceSlug.equals(slug))).go();
      await (_db.delete(_db.workspaces)..where((w) => w.connectionId.equals(connectionId) & w.slug.equals(slug))).go();
    });
  }

  /// Swaps the token after checking it. It must belong to the same user, since
  /// "assigned to me" in the cache depends on it. Throws [ProviderException]
  /// or [StateError] for another user.
  Future<void> replaceToken(Connection c, String token) async {
    final scheduler = RequestScheduler();
    try {
      final adapter = _adapterFactory(ProviderType.fromId(c.providerType), Uri.parse(c.baseUrl), token.trim(), scheduler);
      final probe = await adapter.probe();
      if (probe.user.id != c.remoteUserId) throw StateError('Token belongs to another user');
      await _credentials.write(c.id, token.trim());
      _schedulers.remove(c.id)?.dispose();
      await (_db.update(_db.connections)..where((x) => x.id.equals(c.id))).write(ConnectionsCompanion(
        serverVersion: Value(probe.serverVersion),
        remoteUserName: Value(probe.user.displayName),
        lastErrorKind: const Value(null),
      ));
    } finally {
      scheduler.dispose();
    }
  }

  /// Removes the connection, its token and everything cached for it.
  Future<void> remove(String id) async {
    _schedulers.remove(id)?.dispose();
    await _credentials.delete(id);
    await (_db.delete(_db.connections)..where((c) => c.id.equals(id))).go();
  }

  /// Wipes every connection, token and cached row.
  Future<void> removeAll() async {
    for (final s in _schedulers.values) {
      s.dispose();
    }
    _schedulers.clear();
    await _credentials.deleteAll();
    await _db.delete(_db.connections).go();
  }

  Future<ProviderAdapter> adapterFor(Connection c) async {
    final token = await _credentials.read(c.id);
    if (token == null) {
      throw const ProviderException(ProviderErrorKind.unauthorized, 'Token missing from secure storage');
    }
    final scheduler = _schedulers.putIfAbsent(c.id, RequestScheduler.new);
    return _adapterFactory(ProviderType.fromId(c.providerType), Uri.parse(c.baseUrl), token, scheduler);
  }

  Future<void> recordSync(String id, {ProviderErrorKind? error}) {
    return (_db.update(_db.connections)..where((c) => c.id.equals(id))).write(ConnectionsCompanion(
      lastSyncedAt: error == null ? Value(_now()) : const Value.absent(),
      lastErrorKind: Value(error?.name),
    ));
  }
}

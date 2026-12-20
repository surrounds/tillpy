import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/app_database.dart';
import '../../core/network/request_scheduler.dart';
import '../../core/network/server_address.dart';
import '../../core/security/credential_store.dart';
import '../../domain/adapters/provider_adapter.dart';
import '../../domain/entities/remote.dart';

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

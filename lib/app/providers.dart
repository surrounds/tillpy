import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/database/app_database.dart';
import '../core/security/credential_store.dart';
import '../domain/entities/remote.dart';
import '../features/connections/connection_repository.dart';
import '../features/projects/project_sync.dart';
import '../integrations/plane/plane_adapter.dart';
import '../integrations/plane/plane_client.dart';

/// Overridden in tests with an in-memory database.
final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final credentialStoreProvider = Provider<CredentialStore>((ref) => SecureCredentialStore());

final adapterFactoryProvider = Provider<AdapterFactory>((ref) {
  return (type, baseUrl, token, scheduler) => switch (type) {
        ProviderType.plane => PlaneAdapter(PlaneClient(baseUrl: baseUrl, apiKey: token, scheduler: scheduler)),
      };
});

final connectionRepositoryProvider = Provider<ConnectionRepository>((ref) => ConnectionRepository(
      db: ref.watch(databaseProvider),
      credentials: ref.watch(credentialStoreProvider),
      adapterFactory: ref.watch(adapterFactoryProvider),
    ));

final projectSyncProvider = Provider<ProjectSync>((ref) => ProjectSync(
      db: ref.watch(databaseProvider),
      connections: ref.watch(connectionRepositoryProvider),
    ));

final connectionsProvider = StreamProvider<List<Connection>>(
  (ref) => ref.watch(connectionRepositoryProvider).watchAll(),
);

final projectsProvider = StreamProvider<List<(Connection, Project)>>(
  (ref) => ref.watch(projectSyncProvider).watchProjects(),
);

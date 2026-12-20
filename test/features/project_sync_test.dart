import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tillpy/core/database/app_database.dart';
import 'package:tillpy/core/network/server_address.dart';
import 'package:tillpy/core/security/credential_store.dart';
import 'package:tillpy/domain/adapters/provider_adapter.dart';
import 'package:tillpy/domain/entities/remote.dart';
import 'package:tillpy/features/connections/connection_repository.dart';
import 'package:tillpy/features/projects/project_sync.dart';
import 'package:tillpy/integrations/plane/plane_adapter.dart';
import 'package:tillpy/integrations/plane/plane_client.dart';

import '../support/fake_http.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;
  late MemoryCredentialStore creds;
  late Map<String, Map<String, FakeRoute>> servers; // by host
  late ConnectionRepository repo;
  late ProjectSync sync;

  Map<String, dynamic> page(List<Map<String, dynamic>> items) =>
      {...fixture('projects_page.json') as Map<String, dynamic>, 'results': items, 'next_page_results': false};
  List<Map<String, dynamic>> sample() => ((fixture('projects_page.json') as Map)['results'] as List).cast<Map<String, dynamic>>();

  Map<String, FakeRoute> healthyServer(List<Map<String, dynamic>> projects) => {
        '/api/instances/': (_) => FakeResponse(200, body: fixture('instances.json')),
        '/api/v1/users/me/': (_) => FakeResponse(200, body: fixture('users_me.json')),
        '/api/v1/workspaces/acme/projects/': (_) => FakeResponse(200, body: page(projects)),
      };

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    creds = MemoryCredentialStore();
    servers = {};
    repo = ConnectionRepository(
      db: db,
      credentials: creds,
      adapterFactory: (type, baseUrl, token, scheduler) {
        final dio = Dio()..httpClientAdapter = FakeHttpAdapter(servers[baseUrl.host] ?? {});
        return PlaneAdapter(PlaneClient(baseUrl: baseUrl, apiKey: token, scheduler: scheduler, dio: dio));
      },
    );
    sync = ProjectSync(db: db, connections: repo);
  });

  tearDown(() => db.close());

  Future<Connection> connect(String host, {String name = 'Work'}) async {
    final address = ServerAddress.parse('https://$host/acme')!;
    final check = await repo.check(type: ProviderType.plane, address: address, token: 'tok-$host', workspaceSlug: 'acme');
    final id = await repo.add(type: ProviderType.plane, name: name, color: 0xFF000000, token: 'tok-$host', check: check);
    return (await repo.all()).firstWhere((c) => c.id == id);
  }

  test('token goes to the credential store, never to the database', () async {
    servers['a.test'] = healthyServer(sample());
    final c = await connect('a.test');
    expect(await creds.read(c.id), 'tok-a.test');
    final dump = (await db.customSelect('SELECT * FROM connections').get()).map((r) => r.data.toString()).join();
    expect(dump, isNot(contains('tok-a.test')));
  });

  test('pulls projects and lists them with their connection', () async {
    servers['a.test'] = healthyServer(sample());
    final c = await connect('a.test');
    final outcome = await sync.syncConnection(c);
    expect(outcome.ok, isTrue);
    expect(outcome.projects, 2);
    final rows = await sync.watchProjects().first;
    expect(rows.map((r) => r.$2.identifier), ['MOB', 'WEB']); // sorted by name
    expect(rows.every((r) => r.$1.id == c.id), isTrue);
  });

  test('a project missing from the server is hidden after a full sync', () async {
    servers['a.test'] = healthyServer(sample());
    final c = await connect('a.test');
    await sync.syncConnection(c);
    servers['a.test'] = healthyServer([sample().first]);
    await sync.syncConnection(c);
    final rows = await sync.watchProjects().first;
    expect(rows.map((r) => r.$2.identifier), ['WEB']);
  });

  test('a failed sync keeps cached projects and records the error', () async {
    servers['a.test'] = healthyServer(sample());
    final c = await connect('a.test');
    await sync.syncConnection(c);
    servers['a.test']!['/api/v1/workspaces/acme/projects/'] = (_) => FakeResponse(403, body: fixture('forbidden.json'));
    final outcome = await sync.syncConnection(c);
    expect(outcome.error?.kind, ProviderErrorKind.forbidden);
    expect((await sync.watchProjects().first), hasLength(2));
    final after = (await repo.all()).single;
    expect(after.lastErrorKind, 'forbidden');
    expect(after.lastSyncedAt, isNotNull); // from the earlier success
  });

  test('two servers sync independently; one failing does not block the other', () async {
    servers['a.test'] = healthyServer(sample());
    servers['b.test'] = healthyServer([sample().last]);
    await connect('a.test', name: 'A');
    await connect('b.test', name: 'B');
    servers['a.test']!['/api/v1/workspaces/acme/projects/'] = (_) => const FakeResponse(500, body: {'error': 'boom'});
    final outcomes = await sync.syncAll();
    expect(outcomes.where((o) => o.ok), hasLength(1));
    final rows = await sync.watchProjects().first;
    expect(rows.map((r) => '${r.$1.name}:${r.$2.identifier}'), ['B:MOB']);
  });

  test('the same project id on two servers is two projects', () async {
    servers['a.test'] = healthyServer(sample());
    servers['b.test'] = healthyServer(sample());
    await connect('a.test', name: 'A');
    await connect('b.test', name: 'B');
    await sync.syncAll();
    expect(await sync.watchProjects().first, hasLength(4));
  });

  test('removing a connection deletes its token and cached projects', () async {
    servers['a.test'] = healthyServer(sample());
    final c = await connect('a.test');
    await sync.syncConnection(c);
    await repo.remove(c.id);
    expect(await creds.read(c.id), isNull);
    expect(await db.select(db.projects).get(), isEmpty);
    expect(await db.select(db.workspaces).get(), isEmpty);
  });
}

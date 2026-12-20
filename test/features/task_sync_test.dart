import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tillpy/core/database/app_database.dart';
import 'package:tillpy/core/network/request_scheduler.dart';
import 'package:tillpy/core/network/server_address.dart';
import 'package:tillpy/core/security/credential_store.dart';
import 'package:tillpy/domain/adapters/provider_adapter.dart';
import 'package:tillpy/domain/entities/remote.dart';
import 'package:tillpy/domain/entities/tasks.dart';
import 'package:tillpy/features/connections/connection_repository.dart';
import 'package:tillpy/features/projects/project_sync.dart';
import 'package:tillpy/features/tasks/task_repository.dart';
import 'package:tillpy/integrations/plane/plane_adapter.dart';
import 'package:tillpy/integrations/plane/plane_client.dart';

import '../support/fake_http.dart';

const web = '00000000-0000-0000-0000-000000000002';
const mob = '00000000-0000-0000-0000-000000000005';
const newest = '00000000-0000-0000-0000-000000000300';
const middle = '00000000-0000-0000-0000-000000000301';
const old = '00000000-0000-0000-0000-000000000302';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;
  late FakeHttpAdapter http;
  late Map<String, FakeRoute> routes;
  late ConnectionRepository repo;
  late ProjectSync sync;
  late TaskRepository tasks;
  late List<Map<String, dynamic>> serverItems;
  var now = DateTime.utc(2026, 12, 11, 12);

  Map<String, dynamic> page(String name, List<Map<String, dynamic>> items) =>
      {...fixture(name) as Map<String, dynamic>, 'results': items, 'next_page_results': false};

  String p(String id) => '/api/v1/workspaces/acme/projects/$id';

  setUp(() {
    now = DateTime.utc(2026, 12, 11, 12);
    db = AppDatabase(NativeDatabase.memory());
    serverItems = ((fixture('work_items_page.json') as Map)['results'] as List).cast<Map<String, dynamic>>().toList();
    routes = {
      '/api/instances/': (_) => FakeResponse(200, body: fixture('instances.json')),
      '/api/v1/users/me/': (_) => FakeResponse(200, body: fixture('users_me.json')),
      '/api/v1/workspaces/acme/projects/': (_) => FakeResponse(200, body: fixture('projects_page.json')),
      '${p(web)}/states/': (_) => FakeResponse(200, body: fixture('states_page.json')),
      '${p(web)}/labels/': (_) => FakeResponse(200, body: fixture('labels_page.json')),
      '${p(web)}/project-members/': (_) => FakeResponse(200, body: fixture('project_members.json')),
      '${p(web)}/work-items/': (r) {
        final sweep = r.uri.queryParameters['per_page'] == '1000';
        final items = [
          for (final i in serverItems) sweep ? ({...i}..remove('description_html')) : i,
        ];
        return FakeResponse(200, body: page('work_items_page.json', items));
      },
      // The token can list MOB but not open it.
      '${p(mob)}/states/': (_) => FakeResponse(403, body: fixture('forbidden.json')),
    };
    http = FakeHttpAdapter(routes);
    repo = ConnectionRepository(
      db: db,
      credentials: MemoryCredentialStore(),
      now: () => now,
      adapterFactory: (type, baseUrl, token, scheduler) => PlaneAdapter(PlaneClient(
        baseUrl: baseUrl,
        apiKey: token,
        scheduler: RequestScheduler(maxAttempts: 1),
        dio: Dio()..httpClientAdapter = http,
      )),
    );
    sync = ProjectSync(db: db, connections: repo, now: () => now);
    tasks = TaskRepository(db: db, connections: repo, now: () => now);
  });

  tearDown(() => db.close());

  Future<Connection> connect() async {
    final check = await repo.check(
        type: ProviderType.plane, address: ServerAddress.parse('https://a.test/acme')!, token: 't', workspaceSlug: 'acme');
    final id = await repo.add(type: ProviderType.plane, name: 'Work', color: 0, token: 't', check: check);
    return (await repo.all()).firstWhere((c) => c.id == id);
  }

  int workItemCalls() => http.requests.where((r) => r.uri.path.endsWith('/work-items/')).length;

  test('first sync stores tasks with state, assignees and labels; a forbidden project does not fail it', () async {
    final c = await connect();
    final outcome = await sync.syncConnection(c);
    expect(outcome.ok, isTrue);
    expect(outcome.tasks, 3);
    expect(outcome.skippedProjects, 1);

    final items = await tasks.watchTasks().first;
    expect(items.map((i) => i.task.name), ['Newest task', 'Middle task', 'Old task']);
    final n = items.first;
    expect(n.key, 'WEB-10');
    expect(n.category, TaskCategory.inProgress);
    expect(n.state?.name, 'In Progress');
    expect(n.mine, isTrue);
    expect(items[1].mine, isFalse);
    expect((await tasks.watchTaskLabels(c.id, newest).first).single.name, 'Bug');
    expect((await tasks.watchAssignees(c.id, newest).first).single.displayName, 'tester');
    // First sync lists everything through the delta; no extra sweep request.
    expect(workItemCalls(), 1);
  });

  test('next sync asks only for changes and keeps descriptions', () async {
    final c = await connect();
    await sync.syncConnection(c);
    now = now.add(const Duration(minutes: 10));
    serverItems[0] = {...serverItems[0], 'name': 'Newest task, renamed', 'updated_at': '2026-12-11T06:55:00-05:00'};
    final before = workItemCalls();
    await sync.syncConnection(c);
    expect(workItemCalls(), before + 1, reason: 'one delta page, no sweep within 6 hours');
    final n = (await tasks.watchTask(c.id, newest).first)!;
    expect(n.task.name, 'Newest task, renamed');
    expect(n.task.descriptionHtml, '<p>About newest task.</p>');
  });

  test('sweep marks tasks deleted on the server, and keeps stored descriptions', () async {
    final c = await connect();
    await sync.syncConnection(c);
    serverItems.removeWhere((i) => i['id'] == old);
    await sync.syncConnection(c, forceSweep: true);
    final items = await tasks.watchTasks().first;
    expect(items.map((i) => i.id), [newest, middle]);
    expect(items.first.task.descriptionHtml, '<p>About newest task.</p>');
  });

  test('a failed sweep page deletes nothing', () async {
    final c = await connect();
    await sync.syncConnection(c);
    serverItems.clear();
    routes['${p(web)}/work-items/'] = (_) => const FakeResponse(500, body: {'detail': 'boom'});
    final outcome = await sync.syncConnection(c, forceSweep: true);
    expect(outcome.ok, isFalse);
    expect(await tasks.watchTasks().first, hasLength(3));
  });

  test('an edit shows at once and is put back when the server refuses', () async {
    final c = await connect();
    await sync.syncConnection(c);
    final item = (await tasks.watchTask(c.id, newest).first)!;
    routes['${p(web)}/work-items/$newest/'] = (_) => const FakeResponse(500, body: {'detail': 'boom'});

    final seen = <TaskPriority>[];
    final sub = tasks.watchTask(c.id, newest).listen((i) => seen.add(i!.priority));
    await expectLater(
      tasks.update(item, const TaskPatch(priority: Change(TaskPriority.urgent), assigneeIds: Change([]))),
      throwsA(isA<ProviderException>()),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await sub.cancel();

    expect(seen, contains(TaskPriority.urgent), reason: 'optimistic value was visible');
    final after = (await tasks.watchTask(c.id, newest).first)!;
    expect(after.priority, TaskPriority.high);
    expect(after.mine, isTrue, reason: 'assignees restored');
  });

  test('a successful edit stores what the server returned', () async {
    final c = await connect();
    await sync.syncConnection(c);
    final item = (await tasks.watchTask(c.id, newest).first)!;
    routes['${p(web)}/work-items/$newest/'] = (r) => FakeResponse(200, body: {
          ...serverItems[0],
          'priority': 'urgent',
          'updated_at': '2026-12-11T07:00:00-05:00',
        });
    await tasks.update(item, const TaskPatch(priority: Change(TaskPriority.urgent)));
    expect((await tasks.watchTask(c.id, newest).first)!.priority, TaskPriority.urgent);
  });

  test('1200 tasks over several pages: delta and sweep page through all, deletions still work', () async {
    final template = serverItems.first;
    serverItems = [
      for (var i = 0; i < 1200; i++)
        {
          ...template,
          'id': 'bulk-$i',
          'name': 'Bulk $i',
          'sequence_id': i + 1,
          'updated_at': DateTime.utc(2026, 12, 10).subtract(Duration(minutes: i)).toIso8601String(),
        },
    ];
    routes['${p(web)}/work-items/'] = (r) {
      final q = r.uri.queryParameters;
      final perPage = int.parse(q['per_page']!);
      final offset = int.parse((q['cursor'] ?? '$perPage:0:0').split(':')[1]) * perPage;
      final slice = serverItems.skip(offset).take(perPage).toList();
      final more = offset + perPage < serverItems.length;
      return FakeResponse(200, body: {
        ...page('work_items_page.json', slice),
        'next_page_results': more,
        'next_cursor': '$perPage:${offset ~/ perPage + 1}:0',
      });
    };
    final c = await connect();
    final first = await sync.syncConnection(c);
    expect(first.tasks, 1200);
    expect(workItemCalls(), 12, reason: '100 per delta page');

    serverItems.removeRange(0, 5);
    final before = workItemCalls();
    await sync.syncConnection(c, forceSweep: true);
    expect(workItemCalls() - before, greaterThanOrEqualTo(2), reason: 'sweep reads two pages of 1000');
    final items = await tasks.watchTasks().first;
    expect(items, hasLength(1195));
    expect(items.any((i) => i.id == 'bulk-0'), isFalse);
  });

  test('pausing a connection hides its tasks and projects and skips it in sync', () async {
    final c = await connect();
    await sync.syncConnection(c);
    await repo.setEnabled(c.id, false);
    expect(await tasks.watchTasks().first, isEmpty);
    expect(await sync.watchProjects().first, isEmpty);
    final before = http.requests.length;
    await sync.syncAll();
    expect(http.requests.length, before);
    await repo.setEnabled(c.id, true);
    expect(await tasks.watchTasks().first, hasLength(3));
  });

  test('a second workspace can be added, and removing one deletes only its data', () async {
    final c = await connect();
    await sync.syncConnection(c);
    routes['/api/v1/workspaces/other/projects/'] = (_) => FakeResponse(200, body: page('projects_page.json', []));
    await repo.addWorkspace(c, 'other');
    final slugs = (await db.select(db.workspaces).get()).map((w) => w.slug).toSet();
    expect(slugs, {'acme', 'other'});

    await repo.removeWorkspace(c.id, 'acme');
    expect(await tasks.watchTasks().first, isEmpty);
    expect(await db.select(db.taskStates).get(), isEmpty);
    expect(await db.select(db.taskAssignees).get(), isEmpty);
    expect((await db.select(db.workspaces).get()).single.slug, 'other');
    expect(() => repo.removeWorkspace(c.id, 'other'), throwsStateError, reason: 'last workspace stays');
  });

  test('a replacement token must belong to the same user', () async {
    final c = await connect();
    routes['/api/v1/users/me/'] = (_) => FakeResponse(200, body: {...fixture('users_me.json') as Map, 'id': 'someone-else'});
    await expectLater(repo.replaceToken(c, 'new-token'), throwsStateError);
    routes['/api/v1/users/me/'] = (_) => FakeResponse(200, body: fixture('users_me.json'));
    await repo.replaceToken(c, 'new-token');
    expect(http.requests.last.headers['X-API-Key'], 'new-token');
  });

  test('sync reports progress per project and clears it at the end', () async {
    final c = await connect();
    final seen = <Map<String, SyncProgress>>[];
    final sub = sync.progress.listen(seen.add);
    await sync.syncConnection(c);
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(seen.where((m) => m.isNotEmpty).map((m) => m[c.id]!.total).toSet(), {2});
    expect(seen.last, isEmpty);
  });
}

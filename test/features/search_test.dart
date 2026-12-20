import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tillpy/core/database/app_database.dart';
import 'package:tillpy/core/network/request_scheduler.dart';
import 'package:tillpy/core/security/credential_store.dart';
import 'package:tillpy/domain/entities/tasks.dart';
import 'package:tillpy/features/connections/connection_repository.dart';
import 'package:tillpy/features/projects/project_sync.dart';
import 'package:tillpy/features/search/search_repository.dart';
import 'package:tillpy/features/tasks/task_repository.dart';
import 'package:tillpy/features/tasks/task_store.dart';
import 'package:tillpy/integrations/demo/demo_adapter.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late AppDatabase db;
  late ConnectionRepository connections;
  late SearchRepository search;
  late TaskStore store;
  final now = DateTime.utc(2026, 12, 20);

  RemoteTask task(String id, String name, {String? html, int seq = 1}) => RemoteTask(
        id: id,
        projectId: 'p1',
        sequenceId: seq,
        name: name,
        descriptionHtml: html,
        createdAt: now,
        updatedAt: now,
      );

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    connections = ConnectionRepository(
      db: db,
      credentials: MemoryCredentialStore(),
      adapterFactory: (type, baseUrl, token, RequestScheduler s) => DemoAdapter(baseUrl),
    );
    final tasks = TaskRepository(db: db, connections: connections);
    search = SearchRepository(db: db, connections: connections, tasks: tasks);
    store = TaskStore(db);
    await db.into(db.connections).insert(ConnectionsCompanion.insert(
          id: 'c1', name: 'Work', providerType: 'plane', baseUrl: 'https://a.test', color: 0,
          remoteUserId: 'me', remoteUserName: 'me', createdAt: now));
    await db.into(db.projects).insert(ProjectsCompanion.insert(
          connectionId: 'c1', externalId: 'p1', workspaceSlug: 'acme', name: 'Website', identifier: 'WEB',
          remoteUpdatedAt: now, localSyncedAt: now));
    await store.upsertTasks('c1', [
      task('t1', 'Починить вход на Android', html: '<p>Ошибка после <b>обновления</b></p>', seq: 1),
      task('t2', 'Fix pricing page', html: '<p>Links are broken</p>', seq: 2),
      task('t3', 'Write changelog', seq: 3),
    ], now);
  });

  tearDown(() => db.close());

  List<String> names(SearchResults r) => r.tasks.map((t) => t.task.name).toList();

  test('Cyrillic prefix and case-insensitive match in names and descriptions', () async {
    expect(names(await search.search('почин')), ['Починить вход на Android']);
    expect(names(await search.search('ОБНОВЛ')), ['Починить вход на Android']);
  });

  test('all words must match, in any order', () async {
    expect(names(await search.search('page fix')), ['Fix pricing page']);
    expect(names(await search.search('fix changelog')), isEmpty);
  });

  test('FTS syntax in the input is treated as text', () async {
    for (final input in ['fix: "page', '-bug', 'a*b', 'NOT AND OR', '(', '"', ':']) {
      await search.search(input); // must not throw
    }
    expect(ftsQuery('fix: "page'), '"fix:"* "page"*');
  });

  test('a comment finds its task', () async {
    await store.saveComments('c1', 't3', [
      RemoteComment(id: 'm1', taskId: 't3', bodyHtml: '<p>Needs a release date</p>', createdAt: now, updatedAt: now),
    ]);
    expect(names(await search.search('release')), ['Write changelog']);
  });

  test('a task key jumps to the task, in any case', () async {
    final r = await search.search('web-2');
    expect(r.keyMatch?.task.name, 'Fix pricing page');
    expect(parseTaskKey('ALLH-92'), (identifier: 'ALLH', sequence: 92));
    expect(parseTaskKey('not a key'), isNull);
  });

  test('projects are found by name and identifier', () async {
    expect((await search.search('webs')).projects.single.$2.name, 'Website');
  });

  test('the index follows edits, sweeps without descriptions, deletions and removal', () async {
    await store.upsertTasks('c1', [task('t2', 'Fix the pricing table').copyWithLight()], now);
    expect(names(await search.search('table')), ['Fix the pricing table']);
    expect(names(await search.search('broken')), ['Fix the pricing table'], reason: 'description kept by a light upsert');

    await (db.update(db.tasks)..where((t) => t.externalId.equals('t3'))).write(const TasksCompanion(deleted: Value(true)));
    expect(names(await search.search('changelog')), isEmpty);

    await connections.remove('c1');
    final left = await db.customSelect('SELECT COUNT(*) AS n FROM search_index').getSingle();
    expect(left.read<int>('n'), 0, reason: 'cascade from connection removal clears the index');
  });

  test('server search finds tasks not in the cache, and fetching stores them', () async {
    await connections.addDemo();
    await ProjectSync(db: db, connections: connections).syncAll();
    // Drop the task from the cache to stand for one that was never synced.
    await (db.delete(db.tasks)..where((t) => t.name.equals('Order tomato seeds'))).go();
    expect(names(await search.search('tomato')), isEmpty);
    final hits = await search.searchServers('tomato');
    expect(hits.map((h) => h.name), contains('Order tomato seeds'));
    final hit = hits.firstWhere((h) => h.name == 'Order tomato seeds');
    await search.fetch(hit);
    expect(names(await search.search('tomato')), contains('Order tomato seeds'));
  });
}

extension on RemoteTask {
  /// As the sweep sends it: no description.
  RemoteTask copyWithLight() => RemoteTask(
        id: id, projectId: projectId, sequenceId: sequenceId, name: name, descriptionLoaded: false,
        createdAt: createdAt, updatedAt: updatedAt);
}

// Write check against a real Plane server, limited to one sandbox project.
// It creates tasks and comments there and leaves them; use a project made for
// testing, never a real one.
//
//   flutter test integration_test/plane_sandbox_test.dart -d <device> \
//     --dart-define=PLANE_URL=http://192.168.1.10:8088/acme \
//     --dart-define=PLANE_TOKEN=... \
//     --dart-define=PLANE_SANDBOX_PROJECT=<project id>
//
// Skipped when the defines are missing.
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tillpy/core/database/app_database.dart';
import 'package:tillpy/core/network/request_scheduler.dart';
import 'package:tillpy/core/network/server_address.dart';
import 'package:tillpy/core/security/credential_store.dart';
import 'package:tillpy/domain/entities/remote.dart';
import 'package:tillpy/domain/entities/tasks.dart';
import 'package:tillpy/features/connections/connection_repository.dart';
import 'package:tillpy/features/projects/project_sync.dart';
import 'package:tillpy/features/tasks/task_repository.dart';
import 'package:tillpy/integrations/plane/plane_adapter.dart';
import 'package:tillpy/integrations/plane/plane_client.dart';

const _url = String.fromEnvironment('PLANE_URL');
const _token = String.fromEnvironment('PLANE_TOKEN');
const _project = String.fromEnvironment('PLANE_SANDBOX_PROJECT');

// ignore: avoid_print
void _log(String s) => print('SANDBOX: $s');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final skip = _url.isEmpty || _token.isEmpty || _project.isEmpty;

  testWidgets('adapter: create, edit, comment in the sandbox project', (tester) async {
    final address = ServerAddress.parse(_url)!;
    final ws = address.workspaceSlug!;
    final scheduler = RequestScheduler();
    addTearDown(scheduler.dispose);
    final a = PlaneAdapter(PlaneClient(baseUrl: address.origin, apiKey: _token, scheduler: scheduler));
    final me = (await a.probe()).user.id;

    final meta = await a.projectMeta(ws, _project);
    expect(meta.states, isNotEmpty);
    expect(meta.members.map((m) => m.id), contains(me));
    _log('meta: ${meta.states.length} states, ${meta.labels.length} labels, ${meta.members.length} members');

    final before = DateTime.now().toUtc().subtract(const Duration(minutes: 5));
    final due = LocalDate.fromDateTime(DateTime.now()).addDays(3);
    final created = await a.createTask(
      ws,
      CreateTaskInput(
        projectId: _project,
        name: 'Sandbox check ${DateTime.now().toIso8601String()}',
        descriptionText: 'Line one\nline two\n\nSecond <paragraph> & more',
        priority: TaskPriority.high,
        dueDate: due,
        assigneeIds: [me],
      ),
    );
    expect(created.dueDate, due, reason: 'date-only round trip');
    expect(created.priority, TaskPriority.high);
    expect(created.assigneeIds, [me]);
    expect(created.descriptionHtml, contains('&lt;paragraph&gt;'));

    final delta = await a.tasksChangedSince(ws, _project, before).expand((p) => p.items).toList();
    expect(delta.map((t) => t.id), contains(created.id));

    // Does an assignee-only edit move updated_at? The delta depends on it.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    final unassigned = await a.updateTask(ws, _project, created.id, const TaskPatch(assigneeIds: Change([])));
    expect(unassigned.assigneeIds, isEmpty);
    expect(unassigned.updatedAt.isAfter(created.updatedAt), isTrue, reason: 'updated_at moves on assignee change');
    expect(unassigned.priority, TaskPriority.high, reason: 'PATCH left other fields alone');

    final cleared = await a.updateTask(ws, _project, created.id, const TaskPatch(dueDate: Change(null)));
    expect(cleared.dueDate, isNull);

    final done = meta.states.firstWhere((s) => s.category == TaskCategory.done);
    final closed = await a.updateTask(ws, _project, created.id, TaskPatch(stateId: Change(done.id)));
    expect(closed.stateId, done.id);
    _log('completed_at after closing: ${closed.completedAt != null}');

    final comment = await a.addComment(ws, _project, created.id, 'Checked from the app & it works');
    expect(comment.bodyHtml, contains('&amp;'));
    final comments = await a.comments(ws, _project, created.id);
    expect(comments.map((c) => c.id), contains(comment.id));
    expect(comments.firstWhere((c) => c.id == comment.id).authorId, me);

    final sweep = await a.taskSweep(ws, _project).expand((p) => p.items).toList();
    expect(sweep.map((t) => t.id), contains(created.id));
    _log('adapter OK: created ${created.id.substring(0, 8)}…, sweep ${sweep.length} tasks');
  }, skip: skip);

  testWidgets('full stack: sync, optimistic edit, comment', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = ConnectionRepository(
      db: db,
      credentials: MemoryCredentialStore(),
      adapterFactory: (type, baseUrl, token, scheduler) =>
          PlaneAdapter(PlaneClient(baseUrl: baseUrl, apiKey: token, scheduler: scheduler)),
    );
    final address = ServerAddress.parse(_url)!;
    final check = await repo.check(
        type: ProviderType.plane, address: address, token: _token, workspaceSlug: address.workspaceSlug!);
    final id = await repo.add(type: ProviderType.plane, name: 'Live', color: 0, token: _token, check: check);
    final connection = (await repo.all()).firstWhere((c) => c.id == id);

    final started = DateTime.now();
    final outcome = await ProjectSync(db: db, connections: repo).syncConnection(connection);
    expect(outcome.ok, isTrue, reason: '${outcome.error}');
    _log('first sync: ${outcome.projects} projects, ${outcome.tasks} tasks, '
        '${outcome.skippedProjects} skipped, ${DateTime.now().difference(started).inSeconds}s');

    final tasks = TaskRepository(db: db, connections: repo);
    final project = (await db.select(db.projects).get()).firstWhere((p) => p.externalId == _project);
    final newId = await tasks.create(
      connection,
      project,
      CreateTaskInput(projectId: _project, name: 'Full stack check', assigneeIds: [connection.remoteUserId]),
    );
    final item = (await tasks.watchTask(connection.id, newId).first)!;
    expect(item.mine, isTrue);
    expect(item.state, isNotNull, reason: 'default state known from metadata');

    await tasks.update(item, const TaskPatch(priority: Change(TaskPriority.urgent)));
    expect((await tasks.watchTask(connection.id, newId).first)!.priority, TaskPriority.urgent);

    await tasks.addComment(item, 'From the full stack test');
    await tasks.refresh(item);
    expect(await tasks.watchComments(connection.id, newId).first, hasLength(1));

    final again = await ProjectSync(db: db, connections: repo).syncConnection(connection, forceSweep: true);
    expect(again.ok, isTrue);
    _log('full stack OK');
    await db.close();
  }, skip: skip);
}

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tillpy/core/database/app_database.dart';
import 'package:tillpy/core/security/credential_store.dart';
import 'package:tillpy/domain/entities/tasks.dart';
import 'package:tillpy/features/connections/connection_repository.dart';
import 'package:tillpy/features/reminders/reminder_planner.dart';
import 'package:tillpy/features/reminders/reminder_service.dart';
import 'package:tillpy/features/tasks/task_repository.dart';
import 'package:tillpy/features/tasks/task_store.dart';
import 'package:tillpy/integrations/demo/demo_adapter.dart';

import '../support/fake_notifications.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late AppDatabase db;
  late FakeNotificationPort port;
  late ReminderService service;
  late TaskStore store;
  final now = DateTime(2026, 12, 20, 12);
  const today = LocalDate(2026, 12, 20);

  RemoteTask task(String id, LocalDate? due, {List<String> assignees = const ['me']}) => RemoteTask(
      id: id, projectId: 'p1', sequenceId: id.hashCode % 100, name: 'Task $id', dueDate: due,
      stateId: 's-todo', assigneeIds: assignees, createdAt: now.toUtc(), updatedAt: now.toUtc());

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final connections = ConnectionRepository(
        db: db, credentials: MemoryCredentialStore(), adapterFactory: (t, b, k, s) => DemoAdapter(b));
    port = FakeNotificationPort();
    service = ReminderService(db: db, tasks: TaskRepository(db: db, connections: connections), port: port, now: () => now);
    store = TaskStore(db);
    await db.into(db.connections).insert(ConnectionsCompanion.insert(
        id: 'c1', name: 'Work', providerType: 'plane', baseUrl: 'https://a.test', color: 0,
        remoteUserId: 'me', remoteUserName: 'me', createdAt: now));
    await db.into(db.projects).insert(ProjectsCompanion.insert(
        connectionId: 'c1', externalId: 'p1', workspaceSlug: 'acme', name: 'Web', identifier: 'WEB',
        remoteUpdatedAt: now, localSyncedAt: now));
    await store.saveMeta('c1', 'p1', const ProjectMeta(states: [
      RemoteState(id: 's-todo', name: 'Todo', category: TaskCategory.todo, rawGroup: 'unstarted'),
      RemoteState(id: 's-done', name: 'Done', category: TaskCategory.done, rawGroup: 'completed'),
    ], labels: [], members: []));
  });

  tearDown(() => db.close());

  test('turning on asks for permission once; refusal keeps reminders off', () async {
    port.allow = false;
    expect(await service.saveSettings(const ReminderSettings(enabled: true)), isFalse);
    expect((await service.settings()).enabled, isFalse);
    port.allow = true;
    expect(await service.saveSettings(const ReminderSettings(enabled: true)), isTrue);
    await service.saveSettings(const ReminderSettings(enabled: true, dueMinutes: 600));
    expect(port.permissionAsks, 2, reason: 'not asked again while already on');
  });

  test('schedules, follows a moved due date, and drops closed tasks', () async {
    await service.saveSettings(const ReminderSettings(enabled: true, digest: false));
    await store.upsertTasks('c1', [task('a', today.addDays(1)), task('b', today.addDays(2))], now);
    await service.reschedule();
    expect(port.scheduled.values.map((n) => n.title).toSet(), {'Task a', 'Task b'});

    final oldId = port.scheduled.values.firstWhere((n) => n.title == 'Task a').id;
    await store.upsertTasks('c1', [task('a', today.addDays(5))], now);
    await service.reschedule();
    expect(port.scheduled.containsKey(oldId), isFalse, reason: 'old reminder cancelled');
    expect(port.scheduled.values.firstWhere((n) => n.title == 'Task a').at, DateTime(2026, 12, 25, 9));

    await (db.update(db.tasks)..where((t) => t.externalId.equals('b'))).write(const TasksCompanion(stateId: Value('s-done')));
    await service.reschedule();
    expect(port.scheduled.values.map((n) => n.title), ['Task a']);
  });

  test('custom reminder, and turning reminders off cancels everything', () async {
    await service.saveSettings(const ReminderSettings(enabled: true, digest: false));
    await store.upsertTasks('c1', [task('a', null)], now);
    await service.setCustomReminder('c1', 'a', DateTime(2026, 12, 20, 18));
    await service.reschedule();
    expect(port.scheduled.values.single.at, DateTime(2026, 12, 20, 18));

    await service.saveSettings(const ReminderSettings(enabled: false));
    await service.reschedule();
    expect(port.scheduled, isEmpty);
  });

  test('an unchanged plan schedules nothing new', () async {
    await service.saveSettings(const ReminderSettings(enabled: true, digest: false));
    await store.upsertTasks('c1', [task('a', today.addDays(1))], now);
    await service.reschedule();
    final cancels = port.cancels;
    await service.reschedule();
    expect(port.cancels, cancels);
  });

  test('removing a connection cancels its reminders', () async {
    await service.saveSettings(const ReminderSettings(enabled: true, digest: false));
    await store.upsertTasks('c1', [task('a', today.addDays(1))], now);
    await service.reschedule();
    await (db.delete(db.connections)..where((c) => c.id.equals('c1'))).go();
    await service.reschedule();
    expect(port.scheduled, isEmpty);
  });
}

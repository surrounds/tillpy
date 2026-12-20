import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:tillpy/core/database/app_database.dart';
import 'package:tillpy/domain/entities/tasks.dart';
import 'package:tillpy/features/reminders/reminder_planner.dart';
import 'package:tillpy/features/tasks/task_repository.dart';

void main() {
  final now = DateTime(2026, 12, 20, 12); // local noon
  const today = LocalDate(2026, 12, 20);
  var seq = 0;
  const on = ReminderSettings(enabled: true, digest: false);

  TaskItem item(String name,
      {LocalDate? due, String category = 'todo', bool mine = true, String provider = 'plane', bool enabled = true}) {
    seq++;
    return TaskItem(
      connection: Connection(id: 'c', name: 'c', providerType: provider, baseUrl: 'x', color: 0,
          remoteUserId: 'me', remoteUserName: 'me', enabled: enabled, createdAt: now),
      project: Project(connectionId: 'c', externalId: 'p', workspaceSlug: 'w', name: 'Web', identifier: 'WEB',
          isMember: true, archived: false, remoteUpdatedAt: now, localSyncedAt: now, deleted: false),
      task: Task(connectionId: 'c', externalId: 't$seq', projectId: 'p', sequenceId: seq, name: name, priority: 'none',
          dueDate: due?.iso, createdAt: now, sortOrder: 0, remoteUpdatedAt: now, localSyncedAt: now, deleted: false),
      state: TaskState(connectionId: 'c', externalId: 's', projectId: 'p', name: category, category: category,
          rawGroup: category, sequence: 0, isDefault: false, deleted: false),
      mine: mine,
    );
  }

  List<PlannedNotification> plan(List<TaskItem> tasks, {ReminderSettings s = on, Map<String, DateTime> custom = const {}}) =>
      planReminders(tasks: tasks, customReminders: custom, settings: s, now: now);

  test('off by default; nothing planned', () {
    expect(planReminders(tasks: [item('a', due: today.addDays(1))], customReminders: {}, settings: const ReminderSettings(), now: now), isEmpty);
  });

  test('due-day reminder at the chosen time, in the future only', () {
    final p = plan([item('tomorrow', due: today.addDays(1)), item('today', due: today)]);
    expect(p.map((n) => n.title), ['tomorrow'], reason: '9:00 today has passed');
    expect(p.single.at, DateTime(2026, 12, 21, 9));
    expect(p.single.body, matches(RegExp(r'^Due today · WEB-\d+ · Web$')));
    expect(p.single.payload, startsWith('task:c/'));
  });

  test('days before add more reminders', () {
    final p = plan([item('x', due: today.addDays(7))], s: on.copyWith(daysBefore: {0, 1, 3}));
    expect(p.map((n) => n.at.day), [24, 26, 27]);
    expect(p.first.body, startsWith('Due in 3 days'));
  });

  test('closed, other people’s, demo and paused tasks get none', () {
    final p = plan([
      item('done', due: today.addDays(1), category: 'done'),
      item('theirs', due: today.addDays(1), mine: false),
      item('demo', due: today.addDays(1), provider: 'demo'),
      item('paused', due: today.addDays(1), enabled: false),
    ]);
    expect(p, isEmpty);
    expect(plan([item('theirs', due: today.addDays(1), mine: false)], s: on.copyWith(allTasks: true)), hasLength(1));
  });

  test('moving the due date changes the id, so the old one is cancelled', () {
    final t = item('x', due: today.addDays(2));
    final before = plan([t]).single.id;
    final moved = TaskItem(connection: t.connection, project: t.project, state: t.state, mine: true,
        task: t.task.copyWith(dueDate: Value(today.addDays(3).iso)));
    expect(plan([moved]).single.id, isNot(before));
    expect(plan([t]).single.id, before, reason: 'stable across runs');
  });

  test('a custom reminder replaces the default ones for that task', () {
    final t = item('x', due: today.addDays(2));
    final p = plan([t], custom: {'c/${t.id}': DateTime(2026, 12, 21, 15, 30)});
    expect(p.single.at, DateTime(2026, 12, 21, 15, 30));
  });

  test('quiet hours move reminders to their end, also across midnight', () {
    final s = on.copyWith(dueMinutes: 23 * 60, quietHours: true, quietStartMinutes: 22 * 60, quietEndMinutes: 7 * 60);
    final p = plan([item('late', due: today.addDays(1))], s: s);
    expect(p.single.at, DateTime(2026, 12, 22, 7));
  });

  test('more than 64 dated tasks: capped, earliest first, room left for digests', () {
    final tasks = [for (var i = 1; i <= 120; i++) item('t$i', due: today.addDays(i))];
    final p = plan(tasks, s: on.copyWith(digest: true));
    expect(p.where((n) => n.payload != 'digest'), hasLength(maxTaskReminders));
    expect(p.length, lessThan(64));
    expect(p.where((n) => n.payload != 'digest').last.title, 't50');
  });

  test('digest counts due and overdue per day', () {
    final p = plan([
      item('late', due: today.addDays(-2)),
      item('tomorrow', due: today.addDays(1)),
    ], s: on.copyWith(digest: true, daysBefore: {}));
    final digests = p.where((n) => n.payload == 'digest').toList();
    expect(digests.first.at, DateTime(2026, 12, 21, 8));
    expect(digests.first.body, '1 due today, 1 overdue');
  });

  test('wall-clock time holds across a daylight saving change', () {
    // Whatever the test machine's zone, a 9:00 reminder is 9:00 local time
    // on the day after the change.
    final march = DateTime(2027, 3, 27, 12);
    final p = planReminders(
      tasks: [item('x', due: const LocalDate(2027, 3, 29))],
      customReminders: {},
      settings: on,
      now: march,
    );
    expect(p.single.at.hour, 9);
    expect(p.single.at.day, 29);
  });

  test('settings survive JSON round trip and bad JSON falls back', () {
    final s = on.copyWith(daysBefore: {1, 3}, quietHours: true);
    final back = ReminderSettings.fromJson(s.toJson());
    expect(back.daysBefore, {1, 3});
    expect(back.quietHours, isTrue);
    expect(ReminderSettings.fromJson('{').enabled, isFalse);
    expect(ReminderSettings.fromJson('{}').daysBefore, {0});
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:tillpy/core/database/app_database.dart';
import 'package:tillpy/domain/entities/tasks.dart';
import 'package:tillpy/features/home/home_sections.dart';
import 'package:tillpy/features/tasks/task_repository.dart';

void main() {
  final now = DateTime(2026, 12, 11, 9);
  const today = LocalDate(2026, 12, 11);
  final connection = Connection(
    id: 'c1',
    name: 'Work',
    providerType: 'plane',
    baseUrl: 'https://a.test',
    color: 0,
    remoteUserId: 'me',
    remoteUserName: 'me',
    enabled: true,
    createdAt: now,
  );
  final project = Project(
    connectionId: 'c1',
    externalId: 'p1',
    workspaceSlug: 'acme',
    name: 'Web',
    identifier: 'WEB',
    isMember: true,
    archived: false,
    remoteUpdatedAt: now,
    localSyncedAt: now,
    deleted: false,
  );
  var seq = 0;

  TaskItem item(String name,
      {LocalDate? due, String category = 'todo', String priority = 'none', bool mine = true, int ageDays = 30}) {
    seq++;
    return TaskItem(
      connection: connection,
      project: project,
      task: Task(
        connectionId: 'c1',
        externalId: 't$seq',
        projectId: 'p1',
        sequenceId: seq,
        name: name,
        priority: priority,
        dueDate: due?.iso,
        createdAt: now,
        sortOrder: 0,
        remoteUpdatedAt: now.subtract(Duration(days: ageDays)),
        localSyncedAt: now,
        deleted: false,
      ),
      state: TaskState(
        connectionId: 'c1',
        externalId: 's-$category',
        projectId: 'p1',
        name: category,
        category: category,
        rawGroup: category,
        sequence: 0,
        isDefault: false,
        deleted: false,
      ),
      mine: mine,
    );
  }

  Map<HomeSectionKind, List<String>> build(List<TaskItem> items, {bool mineOnly = true}) => {
        for (final s in buildHomeSections(items, today: today, now: now, mineOnly: mineOnly))
          s.kind: s.items.map((i) => i.task.name).toList(),
      };

  test('dates go to overdue, today and next 7 days; each task shows once', () {
    final s = build([
      item('late', due: today.addDays(-2), priority: 'urgent'),
      item('now', due: today),
      item('soon', due: today.addDays(3)),
      item('far', due: today.addDays(30)),
      item('week end', due: today.addDays(7)),
      item('urgent no date', priority: 'urgent'),
    ]);
    expect(s[HomeSectionKind.overdue], ['late']);
    expect(s[HomeSectionKind.today], ['now']);
    expect(s[HomeSectionKind.next7Days], ['soon', 'week end']);
    expect(s[HomeSectionKind.highPriority], ['urgent no date']);
    expect(s.values.expand((v) => v).where((n) => n == 'late'), hasLength(1));
  });

  test('closed tasks are never overdue; done ones show as completed this week', () {
    final s = build([
      item('done late', due: today.addDays(-3), category: 'done', ageDays: 1),
      item('cancelled late', due: today.addDays(-3), category: 'cancelled', ageDays: 1),
    ]);
    expect(s.containsKey(HomeSectionKind.overdue), isFalse);
    expect(s[HomeSectionKind.recentlyCompleted], ['done late']);
  });

  test('my tasks hides other people’s work; all tasks shows it', () {
    final items = [item('mine', due: today), item('theirs', due: today, mine: false)];
    expect(build(items)[HomeSectionKind.today], ['mine']);
    expect(build(items, mineOnly: false)[HomeSectionKind.today], ['mine', 'theirs']);
  });

  test('a date-only due date is compared as a day, not a moment', () {
    // 23:30 on the due day is still "today", not overdue.
    final late = buildHomeSections([item('evening', due: today)],
        today: today, now: DateTime(2026, 12, 11, 23, 30), mineOnly: true);
    expect(late.single.kind, HomeSectionKind.today);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:tillpy/core/database/app_database.dart';
import 'package:tillpy/domain/entities/tasks.dart';
import 'package:tillpy/features/calendar/calendar_logic.dart';
import 'package:tillpy/features/tasks/task_repository.dart';

void main() {
  final now = DateTime(2026, 12, 20);
  var seq = 0;
  TaskItem item(String name, {LocalDate? start, LocalDate? due, String category = 'todo'}) {
    seq++;
    return TaskItem(
      connection: Connection(id: 'c', name: 'c', providerType: 'plane', baseUrl: 'x', color: 0xFF000000,
          remoteUserId: 'me', remoteUserName: 'me', enabled: true, createdAt: now),
      project: Project(connectionId: 'c', externalId: 'p', workspaceSlug: 'w', name: 'P', identifier: 'P',
          isMember: true, archived: false, remoteUpdatedAt: now, localSyncedAt: now, deleted: false),
      task: Task(connectionId: 'c', externalId: 't$seq', projectId: 'p', sequenceId: seq, name: name, priority: 'none',
          startDate: start?.iso, dueDate: due?.iso, createdAt: now, sortOrder: 0, remoteUpdatedAt: now,
          localSyncedAt: now, deleted: false),
      state: TaskState(connectionId: 'c', externalId: 's', projectId: 'p', name: category, category: category,
          rawGroup: category, sequence: 0, isDefault: false, deleted: false),
      mine: true,
    );
  }

  test('month grid covers whole weeks from the locale first weekday', () {
    const dec = LocalDate(2026, 12, 1); // a Tuesday
    final sunday = monthGrid(dec, 0);
    expect(sunday.first, const LocalDate(2026, 11, 29));
    expect(sunday.length % 7, 0);
    expect(sunday.last.compareTo(const LocalDate(2026, 12, 31)) >= 0, isTrue);
    final monday = monthGrid(dec, 1);
    expect(monday.first, const LocalDate(2026, 11, 30));
    expect(monday.first.toDateTime().weekday, DateTime.monday);
  });

  test('week start and month steps', () {
    expect(startOfWeek(const LocalDate(2026, 12, 20), 1), const LocalDate(2026, 12, 14)); // Sunday → Monday before
    expect(startOfWeek(const LocalDate(2026, 12, 20), 0), const LocalDate(2026, 12, 20));
    expect(addMonths(const LocalDate(2026, 12, 31), 2), const LocalDate(2027, 2, 1));
  });

  test('a task with start and due covers every day between', () {
    final t = item('trip', start: const LocalDate(2026, 12, 30), due: const LocalDate(2027, 1, 2));
    final idx = CalendarIndex([t]);
    for (final d in [const LocalDate(2026, 12, 30), const LocalDate(2026, 12, 31), const LocalDate(2027, 1, 1), const LocalDate(2027, 1, 2)]) {
      expect(idx.on(d), [t], reason: d.iso);
    }
    expect(idx.on(const LocalDate(2027, 1, 3)), isEmpty);
    expect(spanLabel(t, const LocalDate(2027, 1, 1)), 'Day 3 of 4');
  });

  test('agenda: open overdue first, then dates from today; old closed tasks left out', () {
    const today = LocalDate(2026, 12, 20);
    final groups = agenda([
      item('late', due: const LocalDate(2026, 12, 18)),
      item('done late', due: const LocalDate(2026, 12, 18), category: 'done'),
      item('soon', due: const LocalDate(2026, 12, 22)),
      item('now', due: today),
    ], today: today);
    expect(groups.map((g) => g.label).first, 'Overdue');
    expect(groups.first.items.map((i) => i.task.name), ['late']);
    expect(groups[1].label, startsWith('Today'));
    expect(groups.expand((g) => g.items).map((i) => i.task.name), isNot(contains('done late')));
  });
}

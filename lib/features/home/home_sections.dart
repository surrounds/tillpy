import '../../domain/entities/tasks.dart';
import '../tasks/task_repository.dart';

enum HomeSectionKind { overdue, today, next7Days, highPriority, recentlyUpdated, recentlyCompleted }

class HomeSection {
  const HomeSection(this.kind, this.items);
  final HomeSectionKind kind;
  final List<TaskItem> items;

  String get title => switch (kind) {
        HomeSectionKind.overdue => 'Overdue',
        HomeSectionKind.today => 'Today',
        HomeSectionKind.next7Days => 'Next 7 days',
        HomeSectionKind.highPriority => 'High priority',
        HomeSectionKind.recentlyUpdated => 'Recently updated',
        HomeSectionKind.recentlyCompleted => 'Completed this week',
      };
}

/// Splits tasks into the home screen sections. Pure function, local data
/// only. A task shows in the first section that fits it, never twice.
List<HomeSection> buildHomeSections(
  List<TaskItem> all, {
  required LocalDate today,
  required DateTime now,
  required bool mineOnly,
  bool Function(TaskItem)? include,
}) {
  final items = all.where((i) => (!mineOnly || i.mine) && (include == null || include(i)));
  final open = items.where((i) => !i.category.isClosed).toList();
  final week = today.addDays(7);
  final used = <TaskItem>{};

  List<TaskItem> take(Iterable<TaskItem> source, int Function(TaskItem, TaskItem) compare, {int? limit}) {
    final list = source.where((i) => !used.contains(i)).toList()..sort(compare);
    final result = limit == null ? list : list.take(limit).toList();
    used.addAll(result);
    return result;
  }

  int byDue(TaskItem a, TaskItem b) {
    final d = a.dueDate!.compareTo(b.dueDate!);
    return d != 0 ? d : a.priority.rank.compareTo(b.priority.rank);
  }

  int byPriority(TaskItem a, TaskItem b) {
    final p = a.priority.rank.compareTo(b.priority.rank);
    return p != 0 ? p : b.task.remoteUpdatedAt.compareTo(a.task.remoteUpdatedAt);
  }

  int byUpdated(TaskItem a, TaskItem b) => b.task.remoteUpdatedAt.compareTo(a.task.remoteUpdatedAt);

  final sections = [
    HomeSection(HomeSectionKind.overdue, take(open.where((i) => i.dueDate != null && i.dueDate!.compareTo(today) < 0), byDue)),
    HomeSection(HomeSectionKind.today, take(open.where((i) => i.dueDate == today), byPriority)),
    HomeSection(
      HomeSectionKind.next7Days,
      take(open.where((i) => i.dueDate != null && i.dueDate!.compareTo(today) > 0 && i.dueDate!.compareTo(week) <= 0), byDue),
    ),
    HomeSection(
      HomeSectionKind.highPriority,
      take(open.where((i) => i.priority == TaskPriority.urgent || i.priority == TaskPriority.high), byPriority),
    ),
    HomeSection(
      HomeSectionKind.recentlyUpdated,
      take(open.where((i) => now.difference(i.task.remoteUpdatedAt).inDays < 7), byUpdated, limit: 10),
    ),
    HomeSection(
      HomeSectionKind.recentlyCompleted,
      take(
        items.where((i) =>
            i.category == TaskCategory.done &&
            now.difference(i.task.completedAt ?? i.task.remoteUpdatedAt).inDays < 7),
        byUpdated,
        limit: 20,
      ),
    ),
  ];
  return sections.where((s) => s.items.isNotEmpty).toList();
}

/// Key of a project across connections, as used by the home filter.
String projectKey(String connectionId, String projectId) => '$connectionId/$projectId';

/// Full lists reachable from the home screen.
enum TaskListKind {
  overdue('Overdue'),
  today('Today'),
  upcoming('Upcoming'),
  noDate('No due date'),
  completed('Completed'),
  allOpen('All open');

  const TaskListKind(this.title);
  final String title;

  static TaskListKind? fromName(String? name) => values.where((k) => k.name == name).firstOrNull;
}

/// One full list, filtered and sorted locally.
List<TaskItem> buildTaskList(
  List<TaskItem> all,
  TaskListKind kind, {
  required LocalDate today,
  required bool mineOnly,
  bool Function(TaskItem)? include,
}) {
  final items = all.where((i) => (!mineOnly || i.mine) && (include == null || include(i)));
  int byDue(TaskItem a, TaskItem b) {
    final ad = a.dueDate, bd = b.dueDate;
    if (ad != null && bd != null && ad != bd) return ad.compareTo(bd);
    if (ad != null && bd == null) return -1;
    if (ad == null && bd != null) return 1;
    return a.priority.rank.compareTo(b.priority.rank);
  }

  int byPriority(TaskItem a, TaskItem b) {
    final p = a.priority.rank.compareTo(b.priority.rank);
    return p != 0 ? p : b.task.remoteUpdatedAt.compareTo(a.task.remoteUpdatedAt);
  }

  final open = items.where((i) => !i.category.isClosed);
  return switch (kind) {
    TaskListKind.overdue => open.where((i) => i.dueDate != null && i.dueDate!.compareTo(today) < 0).toList()..sort(byDue),
    TaskListKind.today => open.where((i) => i.dueDate == today).toList()..sort(byPriority),
    TaskListKind.upcoming => open.where((i) => i.dueDate != null && i.dueDate!.compareTo(today) > 0).toList()..sort(byDue),
    TaskListKind.noDate => open.where((i) => i.dueDate == null).toList()..sort(byPriority),
    TaskListKind.completed => items.where((i) => i.category == TaskCategory.done).toList()
      ..sort((a, b) => (b.task.completedAt ?? b.task.remoteUpdatedAt).compareTo(a.task.completedAt ?? a.task.remoteUpdatedAt)),
    TaskListKind.allOpen => open.toList()..sort(byDue),
  };
}

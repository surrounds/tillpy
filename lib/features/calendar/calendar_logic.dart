import 'package:flutter/material.dart';

import '../../domain/entities/tasks.dart';
import '../tasks/task_repository.dart';
import '../tasks/task_widgets.dart';

/// Color of a task in the calendar: its project's, else its connection's.
Color projectColor(TaskItem i) => parseHexColor(i.project.color) ?? Color(i.connection.color);

LocalDate addMonths(LocalDate d, int months) {
  final m = DateTime(d.year, d.month + months, 1);
  return LocalDate(m.year, m.month, 1);
}

/// [firstWeekday]: 0 = Sunday … 6 = Saturday, as MaterialLocalizations gives it.
LocalDate startOfWeek(LocalDate d, int firstWeekday) {
  final weekday = d.toDateTime().weekday % 7; // Sunday = 0
  return d.addDays(-((weekday - firstWeekday) % 7));
}

/// Whole weeks covering the month of [month], starting on [firstWeekday].
List<LocalDate> monthGrid(LocalDate month, int firstWeekday) {
  final first = LocalDate(month.year, month.month, 1);
  final start = startOfWeek(first, firstWeekday);
  final last = LocalDate.fromDateTime(DateTime(month.year, month.month + 1, 0));
  final days = <LocalDate>[];
  for (var d = start; d.compareTo(last) <= 0 || days.length % 7 != 0; d = d.addDays(1)) {
    days.add(d);
  }
  return days;
}

/// Tasks by day. A task with both dates covers every day from start to due;
/// one with a single date sits on that day. Spans longer than 62 days are
/// shown on their start and due days only, to keep the index small.
class CalendarIndex {
  CalendarIndex(List<TaskItem> items) {
    for (final i in items) {
      final start = i.startDate, due = i.dueDate;
      if (start != null && due != null && start.compareTo(due) < 0) {
        final days = due.toDateTime().difference(start.toDateTime()).inDays;
        if (days <= 62) {
          for (var d = 0; d <= days; d++) {
            _add(start.addDays(d), i);
          }
        } else {
          _add(start, i);
          _add(due, i);
        }
      } else {
        _add((due ?? start)!, i);
      }
    }
    for (final list in _byDay.values) {
      list.sort((a, b) {
        final c = a.category.isClosed == b.category.isClosed ? 0 : (a.category.isClosed ? 1 : -1);
        return c != 0 ? c : a.priority.rank.compareTo(b.priority.rank);
      });
    }
  }

  final _byDay = <LocalDate, List<TaskItem>>{};

  void _add(LocalDate d, TaskItem i) => (_byDay[d] ??= []).add(i);

  List<TaskItem> on(LocalDate d) => _byDay[d] ?? const [];
}

/// "Day 2 of 5" for a multi-day task shown under [day].
String? spanLabel(TaskItem i, LocalDate? day) {
  final start = i.startDate, due = i.dueDate;
  if (day == null || start == null || due == null || start.compareTo(due) >= 0) return null;
  final total = due.toDateTime().difference(start.toDateTime()).inDays + 1;
  final n = day.toDateTime().difference(start.toDateTime()).inDays + 1;
  if (n < 1 || n > total) return null;
  return 'Day $n of $total';
}

class AgendaGroup {
  const AgendaGroup(this.label, this.items);
  final String label;
  final List<TaskItem> items;
}

/// List view: open overdue tasks first, then every date from today on.
/// Closed tasks before today are left out.
List<AgendaGroup> agenda(List<TaskItem> dated, {required LocalDate today}) {
  final overdue = dated.where((i) => !i.category.isClosed && i.dueDate != null && i.dueDate!.compareTo(today) < 0).toList()
    ..sort((a, b) => a.dueDate!.compareTo(b.dueDate!));
  final byDay = <LocalDate, List<TaskItem>>{};
  for (final i in dated) {
    final d = i.dueDate ?? i.startDate!;
    if (d.compareTo(today) < 0) continue;
    (byDay[d] ??= []).add(i);
  }
  final days = byDay.keys.toList()..sort();
  return [
    if (overdue.isNotEmpty) AgendaGroup('Overdue', overdue),
    for (final d in days) AgendaGroup(d == today ? 'Today · ${formatFullDate(d)}' : formatFullDate(d), byDay[d]!),
  ];
}

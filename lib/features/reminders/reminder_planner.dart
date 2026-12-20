import 'dart:convert';

import '../../domain/entities/remote.dart';
import '../../domain/entities/tasks.dart';
import '../tasks/task_repository.dart';

/// Reminder preferences, stored as JSON in the settings table.
class ReminderSettings {
  const ReminderSettings({
    this.enabled = false,
    this.dueMinutes = 9 * 60,
    this.daysBefore = const {0},
    this.digest = true,
    this.digestMinutes = 8 * 60,
    this.quietHours = false,
    this.quietStartMinutes = 22 * 60,
    this.quietEndMinutes = 7 * 60,
    this.allTasks = false,
  });

  final bool enabled;

  /// Time of day for due-date reminders, minutes after midnight.
  final int dueMinutes;

  /// 0 = on the due day, 1 = the day before, and so on.
  final Set<int> daysBefore;
  final bool digest;
  final int digestMinutes;
  final bool quietHours;
  final int quietStartMinutes;
  final int quietEndMinutes;

  /// False: only tasks assigned to me.
  final bool allTasks;

  ReminderSettings copyWith({
    bool? enabled,
    int? dueMinutes,
    Set<int>? daysBefore,
    bool? digest,
    int? digestMinutes,
    bool? quietHours,
    int? quietStartMinutes,
    int? quietEndMinutes,
    bool? allTasks,
  }) =>
      ReminderSettings(
        enabled: enabled ?? this.enabled,
        dueMinutes: dueMinutes ?? this.dueMinutes,
        daysBefore: daysBefore ?? this.daysBefore,
        digest: digest ?? this.digest,
        digestMinutes: digestMinutes ?? this.digestMinutes,
        quietHours: quietHours ?? this.quietHours,
        quietStartMinutes: quietStartMinutes ?? this.quietStartMinutes,
        quietEndMinutes: quietEndMinutes ?? this.quietEndMinutes,
        allTasks: allTasks ?? this.allTasks,
      );

  String toJson() => jsonEncode({
        'enabled': enabled,
        'dueMinutes': dueMinutes,
        'daysBefore': daysBefore.toList()..sort(),
        'digest': digest,
        'digestMinutes': digestMinutes,
        'quietHours': quietHours,
        'quietStartMinutes': quietStartMinutes,
        'quietEndMinutes': quietEndMinutes,
        'allTasks': allTasks,
      });

  static ReminderSettings fromJson(String? s) {
    if (s == null) return const ReminderSettings();
    try {
      final j = jsonDecode(s) as Map<String, dynamic>;
      const d = ReminderSettings();
      return ReminderSettings(
        enabled: j['enabled'] as bool? ?? d.enabled,
        dueMinutes: j['dueMinutes'] as int? ?? d.dueMinutes,
        daysBefore: j['daysBefore'] is List ? {...(j['daysBefore'] as List).whereType<int>()} : d.daysBefore,
        digest: j['digest'] as bool? ?? d.digest,
        digestMinutes: j['digestMinutes'] as int? ?? d.digestMinutes,
        quietHours: j['quietHours'] as bool? ?? d.quietHours,
        quietStartMinutes: j['quietStartMinutes'] as int? ?? d.quietStartMinutes,
        quietEndMinutes: j['quietEndMinutes'] as int? ?? d.quietEndMinutes,
        allTasks: j['allTasks'] as bool? ?? d.allTasks,
      );
    } catch (_) {
      return const ReminderSettings();
    }
  }
}

class PlannedNotification {
  const PlannedNotification({required this.id, required this.at, required this.title, required this.body, required this.payload});

  /// Stable for the same task, kind and moment, so a moved or closed task
  /// gets a different id and its old notification is cancelled.
  final int id;

  /// Local wall-clock time.
  final DateTime at;
  final String title;
  final String body;

  /// `task:<connectionId>/<taskId>` or `digest`.
  final String payload;
}

/// iOS keeps at most 64 pending notifications per app. Task reminders are
/// capped below that, leaving room for digests; the rest are scheduled on a
/// later pass as earlier ones fire.
const maxTaskReminders = 50;

/// Days ahead for which morning digests are scheduled.
const digestDays = 2;

/// Pure planning: tasks, settings and the current time in, the next
/// notifications out. Runs again after every sync, edit and app start.
List<PlannedNotification> planReminders({
  required List<TaskItem> tasks,
  required Map<String, DateTime> customReminders,
  required ReminderSettings settings,
  required DateTime now,
  DateTime? syncedAt,
}) {
  if (!settings.enabled) return const [];
  final eligible = tasks.where((i) =>
      !i.category.isClosed &&
      i.connection.enabled &&
      i.connection.providerType != ProviderType.demo.id &&
      (settings.allTasks || i.mine));

  DateTime at(LocalDate d, int minutes) => DateTime(d.year, d.month, d.day, minutes ~/ 60, minutes % 60);

  final taskReminders = <PlannedNotification>[];
  for (final i in eligible) {
    final key = '${i.connectionId}/${i.id}';
    final custom = customReminders[key];
    final moments = <(DateTime, int)>[];
    if (custom != null) {
      moments.add((custom, -1));
    } else if (i.dueDate != null) {
      for (final d in settings.daysBefore) {
        moments.add((at(i.dueDate!.addDays(-d), settings.dueMinutes), d));
      }
    }
    for (final (raw, daysBefore) in moments) {
      final when = _outOfQuietHours(raw, settings);
      if (!when.isAfter(now)) continue;
      taskReminders.add(PlannedNotification(
        id: stableId('task|$key|${when.toIso8601String()}'),
        at: when,
        title: i.task.name,
        body: [
          switch (daysBefore) {
            -1 => i.dueDate == null ? 'Reminder' : 'Due ${_relative(i.dueDate!, LocalDate.fromDateTime(when))}',
            0 => 'Due today',
            1 => 'Due tomorrow',
            _ => 'Due in $daysBefore days',
          },
          i.key,
          i.project.name,
        ].join(' · '),
        payload: 'task:$key',
      ));
    }
  }
  taskReminders.sort((a, b) => a.at.compareTo(b.at));

  final digests = <PlannedNotification>[];
  if (settings.digest) {
    final open = eligible.where((i) => i.dueDate != null).toList();
    final asOf = syncedAt == null
        ? ''
        : ' · as of ${syncedAt.hour.toString().padLeft(2, '0')}:${syncedAt.minute.toString().padLeft(2, '0')}';
    for (var d = 0; d <= digestDays; d++) {
      final day = LocalDate.fromDateTime(now).addDays(d);
      final when = _outOfQuietHours(at(day, settings.digestMinutes), settings);
      if (!when.isAfter(now)) continue;
      final due = open.where((i) => i.dueDate == day).length;
      final overdue = open.where((i) => i.dueDate!.compareTo(day) < 0).length;
      if (due == 0 && overdue == 0) continue;
      digests.add(PlannedNotification(
        id: stableId('digest|${day.iso}'),
        at: when,
        title: 'Your day',
        body: [if (due > 0) '$due due today', if (overdue > 0) '$overdue overdue'].join(', ') + asOf,
        payload: 'digest',
      ));
    }
  }

  return [...taskReminders.take(maxTaskReminders), ...digests]..sort((a, b) => a.at.compareTo(b.at));
}

String _relative(LocalDate due, LocalDate on) {
  final d = due.toDateTime().difference(on.toDateTime()).inDays;
  return switch (d) { 0 => 'today', 1 => 'tomorrow', < 0 => 'was ${due.iso}', _ => 'on ${due.iso}' };
}

/// Moves a moment inside quiet hours to the end of them.
DateTime _outOfQuietHours(DateTime t, ReminderSettings s) {
  if (!s.quietHours || s.quietStartMinutes == s.quietEndMinutes) return t;
  final m = t.hour * 60 + t.minute;
  final start = s.quietStartMinutes, end = s.quietEndMinutes;
  final overnight = start > end;
  final inside = overnight ? (m >= start || m < end) : (m >= start && m < end);
  if (!inside) return t;
  final day = overnight && m >= start ? DateTime(t.year, t.month, t.day + 1) : DateTime(t.year, t.month, t.day);
  return DateTime(day.year, day.month, day.day, end ~/ 60, end % 60);
}

/// FNV-1a, folded to a positive 31-bit int (Android notification ids are
/// 32-bit signed).
int stableId(String s) {
  var h = 0x811c9dc5;
  for (final c in utf8.encode(s)) {
    h ^= c;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h & 0x7FFFFFFF;
}

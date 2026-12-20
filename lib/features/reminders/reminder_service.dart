import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../core/database/app_database.dart';
import '../tasks/task_repository.dart';
import 'reminder_planner.dart';

/// The platform side of notifications, behind an interface so planning and
/// reconciling can be tested without a device.
abstract interface class NotificationPort {
  Future<void> init(void Function(String payload) onTap);
  Future<bool> requestPermission();
  Future<Set<int>> pendingIds();
  Future<void> schedule(PlannedNotification n);
  Future<void> cancel(int id);

  /// Payload of the notification that launched the app, if any.
  Future<String?> launchPayload();
}

class LocalNotificationPort implements NotificationPort {
  final _plugin = FlutterLocalNotificationsPlugin();

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'task_reminders',
      'Task reminders',
      channelDescription: 'Due dates and the morning summary',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
  );

  @override
  Future<void> init(void Function(String payload) onTap) async {
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        // Permission is asked when the user turns reminders on, not at launch.
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (r) {
        final p = r.payload;
        if (p != null) onTap(p);
      },
    );
  }

  @override
  Future<bool> requestPermission() async {
    final ios = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
    if (ios != null) return await ios.requestPermissions(alert: true, sound: true) ?? false;
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) return await android.requestNotificationsPermission() ?? false;
    return false;
  }

  @override
  Future<Set<int>> pendingIds() async => {for (final r in await _plugin.pendingNotificationRequests()) r.id};

  @override
  Future<void> schedule(PlannedNotification n) => _plugin.zonedSchedule(
        id: n.id,
        title: n.title,
        body: n.body,
        payload: n.payload,
        // An absolute moment: the planner already turned local wall time into
        // a DateTime, so no time zone database is needed here.
        scheduledDate: tz.TZDateTime.from(n.at.toUtc(), tz.UTC),
        notificationDetails: _details,
        // Inexact: needs no exact-alarm permission; may arrive a few minutes late.
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );

  @override
  Future<void> cancel(int id) => _plugin.cancel(id: id);

  @override
  Future<String?> launchPayload() async {
    final d = await _plugin.getNotificationAppLaunchDetails();
    return d?.didNotificationLaunchApp == true ? d!.notificationResponse?.payload : null;
  }
}

/// Keeps scheduled notifications in step with the local database.
class ReminderService {
  ReminderService({
    required AppDatabase db,
    required TaskRepository tasks,
    required NotificationPort port,
    DateTime Function()? now,
  })  : _db = db,
        _tasks = tasks,
        _port = port,
        _now = now ?? DateTime.now;

  final AppDatabase _db;
  final TaskRepository _tasks;
  final NotificationPort _port;
  final DateTime Function() _now;

  static const settingsKey = 'reminders';

  Future<void> _running = Future.value();
  StreamSubscription<void>? _sub;
  Timer? _debounce;

  Future<ReminderSettings> settings() async {
    final row = await (_db.select(_db.settings)..where((s) => s.key.equals(settingsKey))).getSingleOrNull();
    return ReminderSettings.fromJson(row?.value);
  }

  Stream<ReminderSettings> watchSettings() => (_db.select(_db.settings)..where((s) => s.key.equals(settingsKey)))
      .watchSingleOrNull()
      .map((row) => ReminderSettings.fromJson(row?.value));

  /// Returns false when turning on and the system refused permission.
  Future<bool> saveSettings(ReminderSettings s) async {
    final current = await settings();
    if (s.enabled && !current.enabled && !await _port.requestPermission()) return false;
    await _db.into(_db.settings).insertOnConflictUpdate(SettingsCompanion.insert(key: settingsKey, value: s.toJson()));
    return true;
  }

  Future<DateTime?> customReminder(String connectionId, String taskId) async => (await (_db.select(_db.taskReminders)
            ..where((r) => r.connectionId.equals(connectionId) & r.taskId.equals(taskId)))
          .getSingleOrNull())
      ?.at;

  Stream<DateTime?> watchCustomReminder(String connectionId, String taskId) => (_db.select(_db.taskReminders)
        ..where((r) => r.connectionId.equals(connectionId) & r.taskId.equals(taskId)))
      .watchSingleOrNull()
      .map((r) => r?.at);

  Future<void> setCustomReminder(String connectionId, String taskId, DateTime? at) async {
    final q = _db.delete(_db.taskReminders)..where((r) => r.connectionId.equals(connectionId) & r.taskId.equals(taskId));
    await q.go();
    if (at != null) {
      await _db.into(_db.taskReminders).insert(TaskRemindersCompanion.insert(connectionId: connectionId, taskId: taskId, at: at));
    }
  }

  /// Watches tasks, connections, custom reminders and settings, and
  /// reschedules shortly after they change (sync writes come in bursts).
  void start() {
    _sub ??= _db
        .tableUpdates(TableUpdateQuery.onAllTables(
            [_db.tasks, _db.taskStates, _db.taskAssignees, _db.connections, _db.taskReminders, _db.settings]))
        .listen((_) => scheduleSoon());
    scheduleSoon();
  }

  void scheduleSoon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 1500), reschedule);
  }

  Future<void> dispose() async {
    _debounce?.cancel();
    await _sub?.cancel();
  }

  /// Plans and reconciles. Calls run one after another, never in parallel.
  Future<void> reschedule() => _running = _running.then((_) => _reschedule()).catchError((Object e) {
        debugPrint('Reminder scheduling failed: ${e.runtimeType}');
      });

  Future<void> _reschedule() async {
    final s = await settings();
    final custom = {
      for (final r in await _db.select(_db.taskReminders).get()) '${r.connectionId}/${r.taskId}': r.at,
    };
    final syncedAt = (await _db.select(_db.connections).get())
        .map((c) => c.lastSyncedAt)
        .whereType<DateTime>()
        .fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
    final planned = planReminders(
      tasks: s.enabled ? await _tasks.allTasks() : const [],
      customReminders: custom,
      settings: s,
      now: _now(),
      syncedAt: syncedAt?.toLocal(),
    );
    final pending = await _port.pendingIds();
    final wanted = {for (final n in planned) n.id: n};
    for (final id in pending.difference(wanted.keys.toSet())) {
      await _port.cancel(id);
    }
    for (final n in planned) {
      // Digests are always replaced so their counts stay current.
      if (n.payload == 'digest' && pending.contains(n.id)) await _port.cancel(n.id);
      if (!pending.contains(n.id) || n.payload == 'digest') await _port.schedule(n);
    }
  }
}

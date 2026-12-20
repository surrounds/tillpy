// On-device check of what the simulator-free tests cannot cover: FTS5 in the
// app's own SQLite, and real notification scheduling. No server needed.
//
//   flutter test integration_test/device_features_test.dart -d <device>
//   add --dart-define=WAIT_FOR_FIRE=true to keep a reminder and wait for it.
//
// Notification permission must be granted first (iOS: allow the prompt;
// Android: adb shell pm grant com.tillpy.app android.permission.POST_NOTIFICATIONS).
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tillpy/core/database/app_database.dart';
import 'package:tillpy/core/security/credential_store.dart';
import 'package:tillpy/domain/entities/tasks.dart';
import 'package:tillpy/features/connections/connection_repository.dart';
import 'package:tillpy/features/reminders/reminder_planner.dart';
import 'package:tillpy/features/reminders/reminder_service.dart';
import 'package:tillpy/features/search/search_repository.dart';
import 'package:tillpy/features/tasks/task_repository.dart';
import 'package:tillpy/features/tasks/task_store.dart';
import 'package:tillpy/integrations/demo/demo_adapter.dart';

const _waitForFire = bool.fromEnvironment('WAIT_FOR_FIRE');

// ignore: avoid_print
void _log(String s) => print('DEVICE: $s');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('FTS5 search and reminder scheduling on this device', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final connections =
        ConnectionRepository(db: db, credentials: MemoryCredentialStore(), adapterFactory: (t, b, k, s) => DemoAdapter(b));
    final tasks = TaskRepository(db: db, connections: connections);
    final now = DateTime.now();
    await db.into(db.connections).insert(ConnectionsCompanion.insert(
        id: 'c1', name: 'Device check', providerType: 'plane', baseUrl: 'https://a.test', color: 0,
        remoteUserId: 'me', remoteUserName: 'me', createdAt: now));
    await db.into(db.projects).insert(ProjectsCompanion.insert(
        connectionId: 'c1', externalId: 'p1', workspaceSlug: 'w', name: 'Device', identifier: 'DEV',
        remoteUpdatedAt: now, localSyncedAt: now));
    await TaskStore(db).upsertTasks('c1', [
      RemoteTask(id: 't1', projectId: 'p1', sequenceId: 1, name: 'Проверить напоминание',
          descriptionHtml: '<p>Reminder check from the device test</p>', assigneeIds: const ['me'],
          createdAt: now.toUtc(), updatedAt: now.toUtc()),
    ], now);

    final found = await SearchRepository(db: db, connections: connections, tasks: tasks).search('напомин');
    expect(found.tasks.single.task.name, 'Проверить напоминание');
    _log('FTS5 OK');

    final port = LocalNotificationPort();
    await port.init((_) {});
    final service = ReminderService(db: db, tasks: tasks, port: port);
    expect(await service.saveSettings(const ReminderSettings(enabled: true, digest: false)), isTrue,
        reason: 'notification permission granted');

    final first = DateTime(now.year, now.month, now.day, now.hour, now.minute).add(const Duration(minutes: 2));
    await service.setCustomReminder('c1', 't1', first);
    await service.reschedule();
    final before = await port.pendingIds();
    expect(before, hasLength(1));
    _log('scheduled 1 at $first');

    // Computed now, not from the start: a permission prompt may have taken time.
    final t = DateTime.now();
    final moved = DateTime(t.year, t.month, t.day, t.hour, t.minute).add(const Duration(minutes: _waitForFire ? 1 : 5));
    await service.setCustomReminder('c1', 't1', moved);
    await service.reschedule();
    final after = await port.pendingIds();
    expect(after, hasLength(1));
    expect(after.intersection(before), isEmpty, reason: 'old notification cancelled');
    _log('moved to $moved: old id gone, new id pending');

    if (_waitForFire) {
      _log('waiting for it to fire at $moved');
      while (DateTime.now().isBefore(moved.add(const Duration(seconds: 20)))) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
      }
      _log('pending after firing: ${(await port.pendingIds()).length}');
    } else {
      await service.saveSettings(const ReminderSettings());
      await service.reschedule();
      expect(await port.pendingIds(), isEmpty);
      _log('turned off: nothing pending');
    }
    await db.close();
  });
}

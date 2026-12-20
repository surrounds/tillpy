import 'package:tillpy/features/reminders/reminder_planner.dart';
import 'package:tillpy/features/reminders/reminder_service.dart';

class FakeNotificationPort implements NotificationPort {
  FakeNotificationPort({this.allow = true});
  bool allow;
  final scheduled = <int, PlannedNotification>{};
  int permissionAsks = 0;
  int cancels = 0;

  @override
  Future<void> init(void Function(String payload) onTap) async {}
  @override
  Future<bool> requestPermission() async {
    permissionAsks++;
    return allow;
  }

  @override
  Future<Set<int>> pendingIds() async => scheduled.keys.toSet();
  @override
  Future<void> schedule(PlannedNotification n) async => scheduled[n.id] = n;
  @override
  Future<void> cancel(int id) async {
    cancels++;
    scheduled.remove(id);
  }

  @override
  Future<String?> launchPayload() async => null;
}

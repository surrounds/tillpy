import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/database/app_database.dart';
import '../core/security/credential_store.dart';
import '../domain/entities/remote.dart';
import '../domain/entities/tasks.dart';
import '../features/connections/connection_repository.dart';
import '../features/projects/favorites.dart';
import '../features/projects/project_sync.dart';
import '../features/reminders/reminder_planner.dart';
import '../features/reminders/reminder_service.dart';
import '../features/search/search_repository.dart';
import '../features/tasks/task_repository.dart';
import '../integrations/demo/demo_adapter.dart';
import '../integrations/plane/plane_adapter.dart';
import '../integrations/plane/plane_client.dart';

/// Overridden in tests with an in-memory database.
final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final credentialStoreProvider = Provider<CredentialStore>((ref) => SecureCredentialStore());

final adapterFactoryProvider = Provider<AdapterFactory>((ref) {
  return (type, baseUrl, token, scheduler) => switch (type) {
        ProviderType.plane => PlaneAdapter(PlaneClient(baseUrl: baseUrl, apiKey: token, scheduler: scheduler)),
        ProviderType.demo => DemoAdapter(baseUrl),
      };
});

final connectionRepositoryProvider = Provider<ConnectionRepository>((ref) => ConnectionRepository(
      db: ref.watch(databaseProvider),
      credentials: ref.watch(credentialStoreProvider),
      adapterFactory: ref.watch(adapterFactoryProvider),
    ));

final projectSyncProvider = Provider<ProjectSync>((ref) => ProjectSync(
      db: ref.watch(databaseProvider),
      connections: ref.watch(connectionRepositoryProvider),
    ));

final connectionsProvider = StreamProvider<List<Connection>>(
  (ref) => ref.watch(connectionRepositoryProvider).watchAll(),
);

final projectsProvider = StreamProvider<List<(Connection, Project)>>(
  (ref) => ref.watch(projectSyncProvider).watchProjects(),
);

final taskRepositoryProvider = Provider<TaskRepository>((ref) => TaskRepository(
      db: ref.watch(databaseProvider),
      connections: ref.watch(connectionRepositoryProvider),
    ));

/// Every visible task; screens filter locally.
final allTasksProvider = StreamProvider<List<TaskItem>>((ref) => ref.watch(taskRepositoryProvider).watchTasks());

final projectTasksProvider = StreamProvider.family<List<TaskItem>, (String, String)>(
  (ref, k) => ref.watch(taskRepositoryProvider).watchTasks(connectionId: k.$1, projectId: k.$2),
);

final subtasksProvider = StreamProvider.family<List<TaskItem>, (String, String)>(
  (ref, k) => ref.watch(taskRepositoryProvider).watchTasks(connectionId: k.$1, parentId: k.$2),
);

final taskProvider = StreamProvider.family<TaskItem?, (String, String)>(
  (ref, k) => ref.watch(taskRepositoryProvider).watchTask(k.$1, k.$2),
);

final taskAssigneesProvider = StreamProvider.family<List<Member>, (String, String)>(
  (ref, k) => ref.watch(taskRepositoryProvider).watchAssignees(k.$1, k.$2),
);

final taskLabelsProvider = StreamProvider.family<List<Label>, (String, String)>(
  (ref, k) => ref.watch(taskRepositoryProvider).watchTaskLabels(k.$1, k.$2),
);

final taskCommentsProvider = StreamProvider.family<List<CommentItem>, (String, String)>(
  (ref, k) => ref.watch(taskRepositoryProvider).watchComments(k.$1, k.$2),
);

final projectStatesProvider = StreamProvider.family<List<TaskState>, (String, String)>(
  (ref, k) => ref.watch(taskRepositoryProvider).watchStates(k.$1, k.$2),
);

final projectLabelsProvider = StreamProvider.family<List<Label>, (String, String)>(
  (ref, k) => ref.watch(taskRepositoryProvider).watchProjectLabels(k.$1, k.$2),
);

final projectMembersProvider = StreamProvider.family<List<Member>, (String, String)>(
  (ref, k) => ref.watch(taskRepositoryProvider).watchProjectMembers(k.$1, k.$2),
);

/// Home shows only the user's own tasks unless switched to everyone's.
class MineOnly extends Notifier<bool> {
  @override
  bool build() => true;
  void toggle() => state = !state;
}

final mineOnlyProvider = NotifierProvider<MineOnly, bool>(MineOnly.new);

/// Today's date; overridden in tests.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Projects shown on home and in task lists, as `connectionId/projectId`.
/// Null shows everything.
class HomeFilter extends Notifier<Set<String>?> {
  @override
  Set<String>? build() => null;
  void set(Set<String>? keys) => state = keys;
}

final homeFilterProvider = NotifierProvider<HomeFilter, Set<String>?>(HomeFilter.new);

final syncProgressProvider = StreamProvider<Map<String, SyncProgress>>(
  (ref) => ref.watch(projectSyncProvider).progress,
);

final projectStatsProvider = StreamProvider<Map<String, Map<TaskCategory, int>>>(
  (ref) => ref.watch(taskRepositoryProvider).watchProjectStats(),
);

final favoritesRepositoryProvider = Provider<FavoritesRepository>((ref) => FavoritesRepository(ref.watch(databaseProvider)));

final favoritesProvider = StreamProvider<Set<String>>((ref) => ref.watch(favoritesRepositoryProvider).watch());

final searchRepositoryProvider = Provider<SearchRepository>((ref) => SearchRepository(
      db: ref.watch(databaseProvider),
      connections: ref.watch(connectionRepositoryProvider),
      tasks: ref.watch(taskRepositoryProvider),
    ));

/// Overridden in tests with a fake.
final notificationPortProvider = Provider<NotificationPort>((ref) => LocalNotificationPort());

final reminderServiceProvider = Provider<ReminderService>((ref) {
  final service = ReminderService(
    db: ref.watch(databaseProvider),
    tasks: ref.watch(taskRepositoryProvider),
    port: ref.watch(notificationPortProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});

final reminderSettingsProvider =
    StreamProvider<ReminderSettings>((ref) => ref.watch(reminderServiceProvider).watchSettings());

final customReminderProvider = StreamProvider.family<DateTime?, (String, String)>(
  (ref, k) => ref.watch(reminderServiceProvider).watchCustomReminder(k.$1, k.$2),
);

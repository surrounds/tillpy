import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'app_database.g.dart';

/// A server the user connected. The credential lives in secure storage under
/// the same [id], never in this database.
class Connections extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get providerType => text()();
  TextColumn get baseUrl => text()();

  /// ARGB, chosen by the user to tell connections apart.
  IntColumn get color => integer()();
  TextColumn get remoteUserId => text()();
  TextColumn get remoteUserName => text()();
  TextColumn get serverVersion => text().nullable()();
  BoolColumn get enabled => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get lastSyncedAt => dateTime().nullable()();

  /// [ProviderErrorKind] name of the last failed sync, cleared on success.
  TextColumn get lastErrorKind => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class Workspaces extends Table {
  TextColumn get connectionId => text().references(Connections, #id, onDelete: KeyAction.cascade)();
  TextColumn get slug => text()();
  TextColumn get name => text()();

  @override
  Set<Column> get primaryKey => {connectionId, slug};
}

/// Imported entities are keyed by (connection, external id): ids are only
/// unique inside one server.
class Projects extends Table {
  TextColumn get connectionId => text().references(Connections, #id, onDelete: KeyAction.cascade)();
  TextColumn get externalId => text()();
  TextColumn get workspaceSlug => text()();
  TextColumn get name => text()();
  TextColumn get identifier => text()();
  TextColumn get description => text().nullable()();
  TextColumn get emoji => text().nullable()();
  TextColumn get color => text().nullable()();
  BoolColumn get isMember => boolean().withDefault(const Constant(true))();
  BoolColumn get archived => boolean().withDefault(const Constant(false))();
  DateTimeColumn get remoteUpdatedAt => dateTime()();
  DateTimeColumn get localSyncedAt => dateTime()();

  /// Set when the server no longer returns the project.
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {connectionId, externalId};
}

/// Statuses of a project. [category] is the normalised [TaskCategory] name;
/// [rawGroup] is the provider's own group.
class TaskStates extends Table {
  TextColumn get connectionId => text().references(Connections, #id, onDelete: KeyAction.cascade)();
  TextColumn get externalId => text()();
  TextColumn get projectId => text()();
  TextColumn get name => text()();
  TextColumn get category => text()();
  TextColumn get rawGroup => text()();
  TextColumn get color => text().nullable()();
  RealColumn get sequence => real().withDefault(const Constant(0))();
  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {connectionId, externalId};
}

class Labels extends Table {
  TextColumn get connectionId => text().references(Connections, #id, onDelete: KeyAction.cascade)();
  TextColumn get externalId => text()();
  TextColumn get projectId => text()();
  TextColumn get name => text()();
  TextColumn get color => text().nullable()();
  TextColumn get parentId => text().nullable()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {connectionId, externalId};
}

/// People on a server. Shared by all projects of the connection.
class Members extends Table {
  TextColumn get connectionId => text().references(Connections, #id, onDelete: KeyAction.cascade)();
  TextColumn get externalId => text()();
  TextColumn get displayName => text()();
  TextColumn get email => text().nullable()();
  TextColumn get avatarUrl => text().nullable()();

  @override
  Set<Column> get primaryKey => {connectionId, externalId};
}

/// Who can be assigned in a project.
class ProjectMembers extends Table {
  TextColumn get connectionId => text().references(Connections, #id, onDelete: KeyAction.cascade)();
  TextColumn get projectId => text()();
  TextColumn get memberId => text()();

  @override
  Set<Column> get primaryKey => {connectionId, projectId, memberId};
}

/// Dates are `yyyy-MM-dd` text: providers store them without a time, and a
/// DateTime would let time zones move them to another day.
@TableIndex(name: 'tasks_project', columns: {#connectionId, #projectId})
@TableIndex(name: 'tasks_due', columns: {#dueDate})
class Tasks extends Table {
  TextColumn get connectionId => text().references(Connections, #id, onDelete: KeyAction.cascade)();
  TextColumn get externalId => text()();
  TextColumn get projectId => text()();
  IntColumn get sequenceId => integer()();
  TextColumn get name => text()();
  TextColumn get descriptionHtml => text().nullable()();
  TextColumn get descriptionText => text().nullable()();
  TextColumn get stateId => text().nullable()();
  TextColumn get priority => text().withDefault(const Constant('none'))();
  TextColumn get parentId => text().nullable()();
  TextColumn get startDate => text().nullable()();
  TextColumn get dueDate => text().nullable()();
  DateTimeColumn get completedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  RealColumn get sortOrder => real().withDefault(const Constant(0))();
  DateTimeColumn get remoteUpdatedAt => dateTime()();
  DateTimeColumn get localSyncedAt => dateTime()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {connectionId, externalId};
}

@TableIndex(name: 'task_assignees_member', columns: {#connectionId, #memberId})
class TaskAssignees extends Table {
  TextColumn get connectionId => text().references(Connections, #id, onDelete: KeyAction.cascade)();
  TextColumn get taskId => text()();
  TextColumn get memberId => text()();

  @override
  Set<Column> get primaryKey => {connectionId, taskId, memberId};
}

class TaskLabels extends Table {
  TextColumn get connectionId => text().references(Connections, #id, onDelete: KeyAction.cascade)();
  TextColumn get taskId => text()();
  TextColumn get labelId => text()();

  @override
  Set<Column> get primaryKey => {connectionId, taskId, labelId};
}

/// Comments are fetched when a task is opened and cached for offline reading.
class Comments extends Table {
  TextColumn get connectionId => text().references(Connections, #id, onDelete: KeyAction.cascade)();
  TextColumn get externalId => text()();
  TextColumn get taskId => text()();
  TextColumn get bodyHtml => text()();
  TextColumn get bodyText => text()();
  TextColumn get authorId => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get remoteUpdatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {connectionId, externalId};
}

/// Sync progress per connection and scope, e.g. `tasks:<projectId>`.
class SyncCursors extends Table {
  TextColumn get connectionId => text().references(Connections, #id, onDelete: KeyAction.cascade)();
  TextColumn get scope => text()();
  DateTimeColumn get value => dateTime()();

  @override
  Set<Column> get primaryKey => {connectionId, scope};
}

/// Offline edit queue. Created now so the schema is ready; used from phase 5.
class PendingMutations extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get connectionId => text().references(Connections, #id, onDelete: KeyAction.cascade)();
  TextColumn get entity => text()();
  TextColumn get entityId => text().nullable()();
  TextColumn get kind => text()();
  TextColumn get payloadJson => text()();
  DateTimeColumn get baseUpdatedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();
}

@DriftDatabase(tables: [
  Connections,
  Workspaces,
  Projects,
  TaskStates,
  Labels,
  Members,
  ProjectMembers,
  Tasks,
  TaskAssignees,
  TaskLabels,
  Comments,
  SyncCursors,
  PendingMutations,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _open());

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            for (final TableInfo<Table, Object?> table in [
              taskStates,
              labels,
              members,
              projectMembers,
              tasks,
              taskAssignees,
              taskLabels,
              comments,
              syncCursors,
              pendingMutations,
            ]) {
              await m.createTable(table);
            }
            await m.createIndex(tasksProject);
            await m.createIndex(tasksDue);
            await m.createIndex(taskAssigneesMember);
          }
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  static QueryExecutor _open() => driftDatabase(name: 'tillpy');
}

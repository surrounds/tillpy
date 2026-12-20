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

/// Starred projects. Local only: sync never writes here.
class Favorites extends Table {
  TextColumn get connectionId => text().references(Connections, #id, onDelete: KeyAction.cascade)();
  TextColumn get projectId => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {connectionId, projectId};
}

/// Device settings as key and JSON-encoded value.
class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// A reminder the user set for one task, at a moment of their choosing.
class TaskReminders extends Table {
  TextColumn get connectionId => text().references(Connections, #id, onDelete: KeyAction.cascade)();
  TextColumn get taskId => text()();
  DateTimeColumn get at => dateTime()();

  @override
  Set<Column> get primaryKey => {connectionId, taskId};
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
  Favorites,
  Settings,
  TaskReminders,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _open());

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await _createSearchIndex();
        },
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
          if (from < 3) {
            await m.createTable(favorites);
            await m.createTable(settings);
            await m.createTable(taskReminders);
            await _createSearchIndex();
            await _rebuildSearchIndex();
          }
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  /// Full-text index over task names and descriptions, comments and
  /// projects. Kept in step by triggers, so every write path (sync upserts,
  /// sweeps, edits, cascades) updates it without extra code.
  Future<void> _createSearchIndex() async {
    await customStatement('''
      CREATE VIRTUAL TABLE IF NOT EXISTS search_index USING fts5(
        kind UNINDEXED, connection_id UNINDEXED, ref_id UNINDEXED, task_id UNINDEXED,
        title, body, tokenize = 'unicode61 remove_diacritics 2')''');
    const taskRow = "'task', NEW.connection_id, NEW.external_id, NEW.external_id, NEW.name, COALESCE(NEW.description_text, '')";
    const commentRow = "'comment', NEW.connection_id, NEW.external_id, NEW.task_id, '', NEW.body_text";
    const projectRow =
        "'project', NEW.connection_id, NEW.external_id, NULL, NEW.name, NEW.identifier || ' ' || COALESCE(NEW.description, '')";
    String del(String kind, String alias) =>
        "DELETE FROM search_index WHERE kind = '$kind' AND connection_id = $alias.connection_id AND ref_id = $alias.external_id;";
    for (final (table, kind, row, live) in [
      ('tasks', 'task', taskRow, 'NEW.deleted = 0'),
      ('comments', 'comment', commentRow, '1'),
      ('projects', 'project', projectRow, 'NEW.deleted = 0'),
    ]) {
      await customStatement('CREATE TRIGGER IF NOT EXISTS ${table}_si_insert AFTER INSERT ON $table WHEN $live '
          'BEGIN INSERT INTO search_index VALUES ($row); END');
      await customStatement('CREATE TRIGGER IF NOT EXISTS ${table}_si_update AFTER UPDATE ON $table '
          'BEGIN ${del(kind, 'OLD')} INSERT INTO search_index SELECT $row WHERE $live; END');
      await customStatement('CREATE TRIGGER IF NOT EXISTS ${table}_si_delete AFTER DELETE ON $table '
          'BEGIN ${del(kind, 'OLD')} END');
    }
  }

  Future<void> _rebuildSearchIndex() async {
    await customStatement('DELETE FROM search_index');
    await customStatement("INSERT INTO search_index SELECT 'task', connection_id, external_id, external_id, name, "
        "COALESCE(description_text, '') FROM tasks WHERE deleted = 0");
    await customStatement("INSERT INTO search_index SELECT 'comment', connection_id, external_id, task_id, '', body_text "
        'FROM comments');
    await customStatement("INSERT INTO search_index SELECT 'project', connection_id, external_id, NULL, name, "
        "identifier || ' ' || COALESCE(description, '') FROM projects WHERE deleted = 0");
  }

  static QueryExecutor _open() => driftDatabase(name: 'tillpy');
}

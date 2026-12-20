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

@DriftDatabase(tables: [Connections, Workspaces, Projects])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _open());

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  static QueryExecutor _open() => driftDatabase(name: 'tillpy');
}

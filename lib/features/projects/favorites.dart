import 'package:drift/drift.dart';

import '../../core/database/app_database.dart';

/// Starred projects, as `connectionId/projectId`. Local only.
class FavoritesRepository {
  FavoritesRepository(this._db);
  final AppDatabase _db;

  Stream<Set<String>> watch() => _db
      .select(_db.favorites)
      .watch()
      .map((rows) => {for (final f in rows) '${f.connectionId}/${f.projectId}'});

  Future<void> toggle(String connectionId, String projectId) async {
    final q = _db.delete(_db.favorites)
      ..where((f) => f.connectionId.equals(connectionId) & f.projectId.equals(projectId));
    if (await q.go() == 0) {
      await _db.into(_db.favorites).insert(
          FavoritesCompanion.insert(connectionId: connectionId, projectId: projectId, createdAt: DateTime.now()));
    }
  }
}

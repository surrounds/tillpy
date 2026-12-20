import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tillpy/core/database/app_database.dart';

void main() {
  test('a phase 1 database (v1) upgrades to v2 and keeps its data', () async {
    final dir = await Directory.systemTemp.createTemp('tillpy_migration');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/db.sqlite');

    final raw = sqlite3.open(file.path);
    raw.execute(File('test/support/schema_v1.sql').readAsStringSync());
    raw.execute("INSERT INTO connections (id, name, provider_type, base_url, color, remote_user_id, remote_user_name, created_at) "
        "VALUES ('c1', 'Work', 'plane', 'https://a.test', 0, 'u1', 'alex', 0)");
    raw.execute("INSERT INTO projects (connection_id, external_id, workspace_slug, name, identifier, remote_updated_at, local_synced_at) "
        "VALUES ('c1', 'p1', 'acme', 'Website', 'WEB', 0, 0)");
    raw.execute('PRAGMA user_version = 1');
    raw.close();

    final db = AppDatabase(NativeDatabase(file));
    addTearDown(db.close);
    expect((await db.select(db.projects).get()).single.name, 'Website');
    expect(await db.select(db.tasks).get(), isEmpty);
    final tables = (await db.customSelect("SELECT name FROM sqlite_master WHERE type = 'table'").get())
        .map((r) => r.read<String>('name'))
        .toSet();
    expect(tables, containsAll(['tasks', 'task_states', 'labels', 'members', 'comments', 'sync_cursors', 'pending_mutations']));
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data.values.single, 2);
  });
}

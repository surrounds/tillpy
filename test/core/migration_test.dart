import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:sqlite3/sqlite3.dart';
import 'package:tillpy/core/database/app_database.dart';

void main() {
  Future<AppDatabase> openOld(String schemaFile, int version, List<String> inserts) async {
    final dir = await Directory.systemTemp.createTemp('tillpy_migration');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/db.sqlite');
    final raw = sqlite3.open(file.path);
    raw.execute(File(schemaFile).readAsStringSync());
    inserts.forEach(raw.execute);
    raw.execute('PRAGMA user_version = $version');
    raw.close();
    final db = AppDatabase(NativeDatabase(file));
    addTearDown(db.close);
    return db;
  }

  const connection = "INSERT INTO connections (id, name, provider_type, base_url, color, remote_user_id, remote_user_name, created_at) "
      "VALUES ('c1', 'Work', 'plane', 'https://a.test', 0, 'u1', 'alex', 0)";
  const project = "INSERT INTO projects (connection_id, external_id, workspace_slug, name, identifier, remote_updated_at, local_synced_at) "
      "VALUES ('c1', 'p1', 'acme', 'Website', 'WEB', 0, 0)";

  Future<int> version(AppDatabase db) async =>
      (await db.customSelect('PRAGMA user_version').getSingle()).data.values.single as int;

  Future<List<String>> searchTitles(AppDatabase db, String q) async =>
      (await db.customSelect('SELECT title FROM search_index WHERE search_index MATCH ?', variables: [Variable.withString(q)]).get())
          .map((r) => r.read<String>('title'))
          .toList();

  test('v1 (phase 1) upgrades to v3 and keeps its data', () async {
    final db = await openOld('test/support/schema_v1.sql', 1, [connection, project]);
    expect((await db.select(db.projects).get()).single.name, 'Website');
    expect(await db.select(db.tasks).get(), isEmpty);
    expect(await db.select(db.favorites).get(), isEmpty);
    expect(await searchTitles(db, '"web"*'), ['Website']);
    expect(await version(db), 3);
  });

  test('v2 (phase 2) upgrades to v3 and indexes existing tasks and comments', () async {
    final db = await openOld('test/support/schema_v2.sql', 2, [
      connection,
      project,
      "INSERT INTO tasks (connection_id, external_id, project_id, sequence_id, name, description_text, created_at, "
          "remote_updated_at, local_synced_at) VALUES ('c1', 't1', 'p1', 1, 'Починить вход', 'Ошибка на Android', 0, 0, 0)",
      "INSERT INTO comments (connection_id, external_id, task_id, body_html, body_text, created_at, remote_updated_at) "
          "VALUES ('c1', 'm1', 't1', '<p>x</p>', 'Проверил на Pixel', 0, 0)",
    ]);
    expect(await version(db), 3);
    expect(await searchTitles(db, '"почин"*'), ['Починить вход']);
    final comment = await db.customSelect("SELECT task_id FROM search_index WHERE search_index MATCH '\"pixel\"*'").get();
    expect(comment.single.read<String>('task_id'), 't1');
  });
}

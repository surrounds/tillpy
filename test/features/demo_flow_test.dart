import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tillpy/app/app.dart';
import 'package:tillpy/app/providers.dart';
import 'package:tillpy/core/database/app_database.dart';
import 'package:tillpy/core/security/credential_store.dart';

import '../support/fake_notifications.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  testWidgets('demo data: home sections, open a task, change its priority', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());

    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        credentialStoreProvider.overrideWithValue(MemoryCredentialStore()),
      ],
      child: const App(),
    ));
    await tester.pumpAndSettle();

    // Database work runs on real async; animations need fake time.
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
    }

    await tester.tap(find.byKey(const Key('tryDemo')));
    await settle();

    expect(find.text('Overdue'), findsOneWidget);
    expect(find.text('Today'), findsWidgets);
    expect(find.byKey(const Key('newTask')), findsOneWidget);

    await tester.tap(find.byKey(const Key('mineToggle')));
    await settle();
    expect(find.text('All tasks'), findsOneWidget);

    final firstTask = find.byWidgetPredicate((w) => w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('task-')).first;
    await tester.tap(firstTask);
    await settle();
    expect(find.byKey(const Key('priorityRow')), findsOneWidget);

    await tester.tap(find.byKey(const Key('priorityRow')));
    await settle();
    await tester.pump(const Duration(milliseconds: 400)); // sheet slides in
    await tester.tap(find.byKey(const Key('priority-urgent')));
    await tester.pump(const Duration(milliseconds: 400)); // sheet slides out
    await settle();
    expect(find.descendant(of: find.byKey(const Key('priorityRow')), matching: find.text('Urgent')), findsOneWidget);

    // Statuses load on first tap, without opening anything else first.
    await tester.tap(find.byKey(const Key('stateRow')));
    await settle();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Statuses are still syncing.'), findsNothing);
    await tester.tap(find.text('Done').last);
    await tester.pump(const Duration(milliseconds: 400));
    await settle();
    expect(find.descendant(of: find.byKey(const Key('stateRow')), matching: find.text('Done')), findsOneWidget);

    // Unmount so stream queries end; the in-memory database is then dropped.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('demo data: create a task, rename it, comment on it', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        credentialStoreProvider.overrideWithValue(MemoryCredentialStore()),
      ],
      child: const App(),
    ));
    await tester.pumpAndSettle();
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
    }

    await tester.tap(find.byKey(const Key('tryDemo')));
    await settle();
    await tester.pump(const Duration(milliseconds: 400)); // the create button scales in

    await tester.tap(find.byKey(const Key('newTask')));
    await settle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byKey(const Key('titleField')), 'Water the plants');
    await tester.pump();
    await tester.tap(find.byKey(const Key('createTask')));
    await settle();
    await tester.pump(const Duration(milliseconds: 400));
    await settle();
    expect(find.text('Water the plants'), findsOneWidget, reason: 'task screen opened');
    expect(find.text('Alex Morgan'), findsOneWidget, reason: 'assigned to me by default');

    await tester.tap(find.byKey(const Key('editTitle')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byKey(const Key('editTextField')), 'Water the plants twice');
    await tester.tap(find.byKey(const Key('editTextSave')));
    await tester.pump(const Duration(milliseconds: 400));
    await settle();
    expect(find.text('Water the plants twice'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('commentField')), 'Done for today');
    await tester.tap(find.byKey(const Key('sendComment')));
    await settle();
    expect(find.text('Done for today'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const Key('commentField'))).controller!.text, isEmpty);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('demo data: filter projects, open a full list', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        credentialStoreProvider.overrideWithValue(MemoryCredentialStore()),
      ],
      child: const App(),
    ));
    await tester.pumpAndSettle();
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
    }

    await tester.tap(find.byKey(const Key('tryDemo')));
    await settle();
    await tester.tap(find.byKey(const Key('mineToggle')));
    await settle();
    expect(find.textContaining('Home lab'), findsWidgets);

    await tester.tap(find.byKey(const Key('homeFilter')));
    await settle();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final homelab = find.byWidgetPredicate(
        (w) => w is CheckboxListTile && (w.title is Text) && (w.title! as Text).data == 'Home lab (demo)');
    await tester.tap(homelab);
    await settle();
    await tester.tap(find.text('Done'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await settle();
    expect(find.textContaining('· Home lab'), findsNothing, reason: 'Home lab tasks hidden');
    expect(find.textContaining('· Garden'), findsNothing);
    expect(find.textContaining('· Website').evaluate().isNotEmpty || find.textContaining('· Marketing').evaluate().isNotEmpty ||
        find.textContaining('· Mobile app').evaluate().isNotEmpty, isTrue);

    await tester.tap(find.byKey(const Key('list-upcoming')));
    await tester.pump(const Duration(milliseconds: 400));
    await settle();
    expect(find.text('Upcoming'), findsOneWidget);
    expect(find.textContaining('Filtered projects'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('demo data: search, calendar views, favorites', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        credentialStoreProvider.overrideWithValue(MemoryCredentialStore()),
        notificationPortProvider.overrideWithValue(FakeNotificationPort()),
      ],
      child: const App(),
    ));
    await tester.pumpAndSettle();
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
    }

    Future<void> go(Finder f) async {
      await tester.tap(f);
      await settle();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await settle();
    }

    await tester.tap(find.byKey(const Key('tryDemo')));
    await settle();

    await go(find.byKey(const Key('openSearch')));
    await tester.enterText(find.byKey(const Key('searchField')), 'tomato');
    await tester.pump(const Duration(milliseconds: 300));
    await settle();
    expect(find.text('Order tomato seeds'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('searchField')), 'gdn-1');
    await tester.pump(const Duration(milliseconds: 300));
    await settle();
    expect(find.text('Task'), findsOneWidget, reason: 'key jump section');
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 500));
    await settle();

    await go(find.byKey(const Key('navCalendar')));
    final today = DateTime.now();
    final iso = '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    expect(find.byKey(Key('day-$iso')), findsOneWidget);
    await tester.tap(find.text('Week'));
    await settle();
    expect(find.textContaining('Today ·'), findsOneWidget);
    await tester.tap(find.text('List'));
    await settle();
    expect(find.text('Overdue'), findsOneWidget);

    await go(find.byKey(const Key('navProjects')));
    final star = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('star-')).first;
    await tester.tap(star);
    await settle();
    expect(find.text('Favorites'), findsOneWidget);
    await go(find.byKey(const Key('navHome')));
    expect(find.text('Favorite projects'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}

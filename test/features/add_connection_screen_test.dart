import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tillpy/app/providers.dart';
import 'package:tillpy/core/database/app_database.dart';
import 'package:tillpy/core/security/credential_store.dart';
import 'package:tillpy/features/connections/add_connection_screen.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  Future<void> pump(WidgetTester tester) async {
    // Phone-sized and tall enough that the lazy list builds the buttons.
    tester.view.physicalSize = const Size(1170, 3200);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        credentialStoreProvider.overrideWithValue(MemoryCredentialStore()),
      ],
      child: const MaterialApp(home: AddConnectionScreen()),
    ));
  }

  testWidgets('a pasted page link fills the workspace and connection name', (tester) async {
    await pump(tester);
    await tester.enterText(find.byKey(const Key('address')), 'https://plane.example.com/acme/projects/1/');
    await tester.pump();
    String text(String key) => tester.widget<TextField>(find.byKey(Key(key))).controller!.text;
    expect(text('workspace'), 'acme');
    expect(text('name'), 'acme');
  });

  testWidgets('http needs explicit consent before the check is enabled', (tester) async {
    await pump(tester);
    ButtonStyleButton check() => tester.widget<ButtonStyleButton>(find.byKey(const Key('checkButton')));

    await tester.enterText(find.byKey(const Key('address')), 'http://192.168.1.10:8088/acme');
    await tester.enterText(find.byKey(const Key('token')), 'test-token');
    await tester.pump();
    expect(find.byKey(const Key('allowHttp')), findsOneWidget);
    expect(check().onPressed, isNull);

    await tester.tap(find.byKey(const Key('allowHttp')));
    await tester.pump();
    expect(check().onPressed, isNotNull);
  });

  testWidgets('typing the token alone enables the check', (tester) async {
    await pump(tester);
    ButtonStyleButton check() => tester.widget<ButtonStyleButton>(find.byKey(const Key('checkButton')));

    await tester.enterText(find.byKey(const Key('address')), 'https://plane.example.com/acme');
    await tester.pump();
    expect(check().onPressed, isNull);

    await tester.enterText(find.byKey(const Key('token')), 'test-token');
    await tester.pump();
    expect(check().onPressed, isNotNull);
  });

  testWidgets('https needs no consent', (tester) async {
    await pump(tester);
    await tester.enterText(find.byKey(const Key('address')), 'plane.example.com/acme');
    await tester.pump();
    expect(find.byKey(const Key('allowHttp')), findsNothing);
  });
}

// Visual check with real data: connects through the repository (no typing
// of the token into the UI), syncs, shows the app and keeps it open for
// PLANE_HOLD_SECONDS so a person or a tool can look at the screens.
// Read-only: nothing is written to the server.
//
//   flutter test integration_test/plane_ui_hold_test.dart -d <device> \
//     --dart-define=PLANE_URL=... --dart-define=PLANE_TOKEN=... --dart-define=PLANE_HOLD_SECONDS=120
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tillpy/app/app.dart';
import 'package:tillpy/app/providers.dart';
import 'package:tillpy/core/database/app_database.dart';
import 'package:tillpy/core/network/server_address.dart';
import 'package:tillpy/core/security/credential_store.dart';
import 'package:tillpy/domain/entities/remote.dart';

const _url = String.fromEnvironment('PLANE_URL');
const _token = String.fromEnvironment('PLANE_TOKEN');
const _hold = int.fromEnvironment('PLANE_HOLD_SECONDS', defaultValue: 60);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Let real taps on the device reach the app while it is held open.
  binding.shouldPropagateDevicePointerEvents = true;

  testWidgets('show the app with real data', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      credentialStoreProvider.overrideWithValue(MemoryCredentialStore()),
    ]);
    final repo = container.read(connectionRepositoryProvider);
    final address = ServerAddress.parse(_url)!;
    final check = await repo.check(
        type: ProviderType.plane, address: address, token: _token, workspaceSlug: address.workspaceSlug!);
    await repo.add(type: ProviderType.plane, name: 'Home server', color: 0xFF1F2A44, token: _token, check: check);
    await container.read(projectSyncProvider).syncAll();

    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const App()));
    final end = DateTime.now().add(const Duration(seconds: _hold));
    while (DateTime.now().isBefore(end)) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
  }, skip: _url.isEmpty || _token.isEmpty, timeout: const Timeout(Duration(minutes: 10)));
}

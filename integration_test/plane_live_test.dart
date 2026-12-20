// Read-only contract check against a real Plane server, run on a device or
// simulator so the platform's own network rules (iOS ATS, Android cleartext,
// local network access) apply.
//
//   flutter test integration_test/plane_live_test.dart -d <device> \
//     --dart-define=PLANE_URL=http://192.168.1.10:8088/acme \
//     --dart-define=PLANE_TOKEN=...
//
// Skipped when the defines are missing, so CI never needs a server.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tillpy/core/network/request_scheduler.dart';
import 'package:tillpy/core/network/server_address.dart';
import 'package:tillpy/integrations/plane/plane_adapter.dart';
import 'package:tillpy/integrations/plane/plane_client.dart';

const _url = String.fromEnvironment('PLANE_URL');
const _token = String.fromEnvironment('PLANE_TOKEN');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('probe, workspace and projects on a live Plane server', (tester) async {
    final address = ServerAddress.parse(_url)!;
    final scheduler = RequestScheduler();
    addTearDown(scheduler.dispose);
    final adapter = PlaneAdapter(PlaneClient(baseUrl: address.origin, apiKey: _token, scheduler: scheduler));

    final probe = await adapter.probe();
    expect(probe.edition, isNotNull);
    expect(probe.user.id, isNotEmpty);

    final ws = await adapter.resolveWorkspace(address.workspaceSlug!);
    final projects = await adapter.projects(ws.slug).expand((p) => p.items).toList();
    expect(projects, isNotEmpty);
    // Print shapes only, never names or the token.
    // ignore: avoid_print
    print('LIVE OK: Plane ${probe.serverVersion} ${probe.edition}, ${projects.length} projects, '
        '${projects.where((p) => p.emoji != null).length} with emoji, ${projects.where((p) => p.color != null).length} with color');
  }, skip: _url.isEmpty || _token.isEmpty);
}

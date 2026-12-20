import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tillpy/core/network/request_scheduler.dart';
import 'package:tillpy/domain/adapters/provider_adapter.dart';
import 'package:tillpy/integrations/plane/plane_adapter.dart';
import 'package:tillpy/integrations/plane/plane_client.dart';

import '../support/fake_http.dart';

void main() {
  late FakeHttpAdapter http;
  late RequestScheduler scheduler;

  PlaneAdapter adapter(Map<String, FakeRoute> routes) {
    http = FakeHttpAdapter(routes);
    scheduler = RequestScheduler(maxAttempts: 1);
    final dio = Dio()..httpClientAdapter = http;
    return PlaneAdapter(PlaneClient(
      baseUrl: Uri.parse('http://plane.test:8088'),
      apiKey: 'secret-token',
      scheduler: scheduler,
      dio: dio,
    ));
  }

  tearDown(() => scheduler.dispose());

  group('probe', () {
    test('reads version and edition, then the user with the token', () async {
      final a = adapter({
        '/api/instances/': (_) => FakeResponse(200, body: fixture('instances.json')),
        '/api/v1/users/me/': (_) => FakeResponse(200, body: fixture('users_me.json')),
      });
      final probe = await a.probe();
      expect(probe.serverVersion, '1.5.1');
      expect(probe.edition, 'PLANE_COMMUNITY');
      expect(probe.user.displayName, 'alex');
      expect(probe.capabilities.pages, isFalse);
      expect(probe.capabilities.serverSideFilters, isFalse);
    });

    test('instance info is fetched without the token; the user call carries it', () async {
      final a = adapter({
        '/api/instances/': (_) => FakeResponse(200, body: fixture('instances.json')),
        '/api/v1/users/me/': (_) => FakeResponse(200, body: fixture('users_me.json')),
      });
      await a.probe();
      expect(http.requests[0].headers['X-API-Key'], isNull);
      expect(http.requests[1].headers['X-API-Key'], 'secret-token');
    });

    test('403 on users/me means the token is wrong', () async {
      final a = adapter({
        '/api/instances/': (_) => FakeResponse(200, body: fixture('instances.json')),
        '/api/v1/users/me/': (_) => FakeResponse(403, body: fixture('forbidden.json')),
      });
      await expectLater(a.probe(), throwsA(isA<ProviderException>().having((e) => e.kind, 'kind', ProviderErrorKind.unauthorized)));
    });

    test('an HTML page at the address is reported as not Plane', () async {
      final a = adapter({'/api/instances/': (_) => const FakeResponse(200, body: '<html>router</html>')});
      await expectLater(a.probe(), throwsA(isA<ProviderException>().having((e) => e.kind, 'kind', ProviderErrorKind.notThisProvider)));
    });

    test('JSON without instance info is reported as not Plane', () async {
      final a = adapter({'/api/instances/': (_) => const FakeResponse(200, body: {'status': 'ok'})});
      await expectLater(a.probe(), throwsA(isA<ProviderException>().having((e) => e.kind, 'kind', ProviderErrorKind.notThisProvider)));
    });
  });

  group('workspace', () {
    test('403 on a workspace means no access, not a bad token', () async {
      final a = adapter({'/api/v1/workspaces/other/projects/': (_) => FakeResponse(403, body: fixture('forbidden.json'))});
      await expectLater(a.resolveWorkspace('other'), throwsA(isA<ProviderException>().having((e) => e.kind, 'kind', ProviderErrorKind.forbidden)));
    });

    test('access is checked with a one-item page', () async {
      final a = adapter({'/api/v1/workspaces/acme/projects/': (_) => FakeResponse(200, body: fixture('projects_page.json'))});
      final ws = await a.resolveWorkspace('acme');
      expect(ws.slug, 'acme');
      expect(http.requests.single.queryParameters['per_page'], 1);
    });
  });

  group('projects', () {
    test('maps emoji and icon colors from logo_props', () async {
      final a = adapter({'/api/v1/workspaces/acme/projects/': (_) => FakeResponse(200, body: fixture('projects_page.json'))});
      final pages = await a.projects('acme').toList();
      final items = pages.expand((p) => p.items).toList();
      expect(items.map((p) => p.identifier), ['WEB', 'MOB']);
      expect(items[0].emoji, '👇');
      expect(items[1].emoji, isNull);
      expect(items[1].color, '#f38e82');
      expect(items.every((p) => p.workspaceSlug == 'acme'), isTrue);
    });

    test('follows cursors until next_page_results is false', () async {
      final base = fixture('projects_page.json') as Map<String, dynamic>;
      final results = base['results'] as List;
      final a = adapter({
        '/api/v1/workspaces/acme/projects/': (req) => req.queryParameters['cursor'] == null
            ? FakeResponse(200, body: {...base, 'results': [results[0]], 'next_cursor': '1:1:0', 'next_page_results': true})
            : FakeResponse(200, body: {...base, 'results': [results[1]], 'next_cursor': '1:2:0', 'next_page_results': false}),
      });
      final pages = await a.projects('acme').toList();
      expect(pages, hasLength(2));
      expect(pages.first.hasMore, isTrue);
      expect(pages.last.hasMore, isFalse);
      expect(http.requests.last.queryParameters['cursor'], '1:1:0');
    });

    test('429 carries Retry-After to the scheduler', () async {
      final a = adapter({
        '/api/v1/workspaces/acme/projects/': (_) =>
            const FakeResponse(429, body: {'detail': 'Request was throttled.'}, headers: {'retry-after': '17'}),
      });
      await expectLater(
        a.projects('acme').toList(),
        throwsA(isA<ProviderException>()
            .having((e) => e.kind, 'kind', ProviderErrorKind.rateLimited)
            .having((e) => e.retryAfter, 'retryAfter', const Duration(seconds: 17))),
      );
    });
  });

  test('web link points at the project issues page', () {
    final a = adapter({});
    expect(a.webUrlForProject('acme', 'p1').toString(), 'http://plane.test:8088/acme/projects/p1/issues/');
  });
}

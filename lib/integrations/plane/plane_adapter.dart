import '../../core/network/request_scheduler.dart';
import '../../domain/adapters/provider_adapter.dart';
import '../../domain/entities/remote.dart';
import 'plane_client.dart';
import 'plane_mappers.dart';

/// Plane Community Edition through the public REST API (`/api/v1/`, personal
/// access token).
class PlaneAdapter implements ProviderAdapter {
  PlaneAdapter(this._client);

  final PlaneClient _client;

  @override
  ProviderType get type => ProviderType.plane;

  @override
  ProviderCapabilities get capabilities => const ProviderCapabilities(
        comments: true,
        subtasks: true,
        attachments: true,
        cycles: true,
        modules: true,
        labels: true,
        taskEditing: true,
        // Pages exist only in Plane's internal web API, not in /api/v1/.
        pages: false,
        // Webhooks exist, but are managed in the web app, not with an API key.
        webhooks: false,
        // CE rejects `filters` and `pql` on the list endpoint.
        serverSideFilters: false,
        // Ordering by -updated_at lets sync stop at the first unchanged item.
        incrementalSync: true,
      );

  @override
  Future<ConnectionProbe> probe() async {
    final instance = await _client.getObject(
      '/api/instances/',
      priority: RequestPriority.userAction,
      anonymous: true,
    );
    final info = instance['instance'];
    if (info is! Map<String, dynamic>) {
      throw const ProviderException(ProviderErrorKind.notThisProvider, 'No Plane instance info');
    }
    final me = await _client.getObject(
      '/api/v1/users/me/',
      priority: RequestPriority.userAction,
      authEndpoint: true,
    );
    return ConnectionProbe(
      baseUrl: _client.baseUrl,
      user: PlaneMappers.user(me),
      capabilities: capabilities,
      serverVersion: info['current_version'] as String?,
      edition: info['edition'] as String?,
    );
  }

  @override
  Future<RemoteWorkspace> resolveWorkspace(String slug) async {
    // /api/v1/ has no workspace detail or list endpoint. A one-item project
    // page proves access; Plane answers 403 for unknown and foreign slugs.
    await _client
        .getPaged('/api/v1/workspaces/${Uri.encodeComponent(slug)}/projects/',
            perPage: 1, priority: RequestPriority.userAction)
        .first;
    return RemoteWorkspace(slug: slug, name: slug);
  }

  @override
  Stream<RemotePage<RemoteProject>> projects(String workspaceSlug) {
    return _client
        .getPaged('/api/v1/workspaces/${Uri.encodeComponent(workspaceSlug)}/projects/')
        .map((page) => RemotePage(
              page.items.map((j) => PlaneMappers.project(j, workspaceSlug)).toList(),
              nextCursor: page.nextCursor,
            ));
  }

  @override
  Uri webUrlForProject(String workspaceSlug, String projectId) =>
      _client.baseUrl.replace(path: '/$workspaceSlug/projects/$projectId/issues/');
}

import '../../core/network/request_scheduler.dart';
import '../../domain/adapters/provider_adapter.dart';
import '../../domain/entities/remote.dart';
import '../../domain/entities/tasks.dart';
import 'plane_client.dart';
import 'plane_mappers.dart';

/// Plane Community Edition through the public REST API (`/api/v1/`, personal
/// access token).
class PlaneAdapter implements ProviderAdapter {
  PlaneAdapter(this._client);

  final PlaneClient _client;

  /// Margin for clock differences between server and sync cursor.
  static const clockSkew = Duration(minutes: 2);

  static const _listFields =
      'id,name,state,priority,assignees,labels,parent,start_date,target_date,completed_at,'
      'created_at,updated_at,sequence_id,sort_order,project';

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
        remoteSearch: true,
      );

  String _ws(String slug) => '/api/v1/workspaces/${Uri.encodeComponent(slug)}';
  String _project(String slug, String projectId) => '${_ws(slug)}/projects/$projectId';
  String _item(String slug, String projectId, String taskId) => '${_project(slug, projectId)}/work-items/$taskId';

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
    await _client.getPaged('${_ws(slug)}/projects/', perPage: 1, priority: RequestPriority.userAction).first;
    return RemoteWorkspace(slug: slug, name: slug);
  }

  @override
  Stream<RemotePage<RemoteProject>> projects(String workspaceSlug) {
    return _client.getPaged('${_ws(workspaceSlug)}/projects/').map((page) => RemotePage(
          page.items.map((j) => PlaneMappers.project(j, workspaceSlug)).toList(),
          nextCursor: page.nextCursor,
        ));
  }

  @override
  Future<ProjectMeta> projectMeta(String workspaceSlug, String projectId) async {
    final base = _project(workspaceSlug, projectId);
    Future<List<Map<String, dynamic>>> all(String path) async =>
        [await for (final p in _client.getPaged(path)) ...p.items];
    final states = await all('$base/states/');
    final labels = await all('$base/labels/');
    final members = await all('$base/project-members/');
    return ProjectMeta(
      states: states.map(PlaneMappers.state).toList(),
      labels: labels.map(PlaneMappers.label).toList(),
      members: members.map(PlaneMappers.member).toList(),
    );
  }

  @override
  Stream<RemotePage<RemoteTask>> tasksChangedSince(String workspaceSlug, String projectId, DateTime? since) async* {
    final threshold = since?.toUtc().subtract(clockSkew);
    await for (final page in _client.getPaged(
      '${_project(workspaceSlug, projectId)}/work-items/',
      query: {'order_by': '-updated_at', 'fields': '$_listFields,description_html'},
      perPage: 100,
    )) {
      final tasks = page.items.map((j) => PlaneMappers.task(j, projectId: projectId)).toList();
      final fresh = threshold == null ? tasks : tasks.where((t) => t.updatedAt.isAfter(threshold)).toList();
      final reachedOld = fresh.length < tasks.length;
      yield RemotePage(fresh, nextCursor: reachedOld ? null : page.nextCursor);
      if (reachedOld) return;
    }
  }

  @override
  Stream<RemotePage<RemoteTask>> taskSweep(String workspaceSlug, String projectId) {
    return _client
        .getPaged(
          '${_project(workspaceSlug, projectId)}/work-items/',
          query: {'order_by': 'created_at', 'fields': _listFields},
          perPage: 1000,
        )
        .map((page) => RemotePage(
              page.items.map((j) => PlaneMappers.task(j, projectId: projectId, descriptionLoaded: false)).toList(),
              nextCursor: page.nextCursor,
            ));
  }

  @override
  Future<RemoteTask> task(String workspaceSlug, String projectId, String taskId) async {
    final j = await _client.getObject('${_item(workspaceSlug, projectId, taskId)}/');
    return PlaneMappers.task(j, projectId: projectId);
  }

  @override
  Future<List<RemoteComment>> comments(String workspaceSlug, String projectId, String taskId) async {
    return [
      await for (final p in _client.getPaged(
        '${_item(workspaceSlug, projectId, taskId)}/comments/',
        priority: RequestPriority.foreground,
      ))
        ...p.items.map((j) => PlaneMappers.comment(j, taskId: taskId)),
    ];
  }

  @override
  Future<RemoteTask> createTask(String workspaceSlug, CreateTaskInput input) async {
    final j = await _client.sendObject(
      'POST',
      '${_project(workspaceSlug, input.projectId)}/work-items/',
      PlaneMappers.createBody(input),
    );
    return PlaneMappers.task(j, projectId: input.projectId);
  }

  @override
  Future<RemoteTask> updateTask(String workspaceSlug, String projectId, String taskId, TaskPatch patch) async {
    final j = await _client.sendObject(
      'PATCH',
      '${_item(workspaceSlug, projectId, taskId)}/',
      PlaneMappers.patchBody(patch),
      // A repeated PATCH with the same fields has the same result.
      idempotent: true,
    );
    return PlaneMappers.task(j, projectId: projectId);
  }

  @override
  Future<RemoteComment> addComment(String workspaceSlug, String projectId, String taskId, String text) async {
    final j = await _client.sendObject(
      'POST',
      '${_item(workspaceSlug, projectId, taskId)}/comments/',
      {'comment_html': PlaneMappers.textToHtml(text)},
    );
    return PlaneMappers.comment(j, taskId: taskId);
  }

  @override
  Future<List<RemoteTaskRef>> searchTasks(String workspaceSlug, String text) async {
    final j = await _client.getObject('${_ws(workspaceSlug)}/work-items/search/', query: {'search': text});
    final list = j['issues'];
    if (list is! List) return const [];
    return [
      for (final i in list.whereType<Map<String, dynamic>>())
        if (i['id'] is String && i['project_id'] is String)
          RemoteTaskRef(
            id: i['id'] as String,
            projectId: i['project_id'] as String,
            sequenceId: (i['sequence_id'] as num?)?.toInt() ?? 0,
            name: (i['name'] as String?) ?? '',
          ),
    ];
  }

  @override
  Uri webUrlForProjectPages(String workspaceSlug, String projectId) =>
      _client.baseUrl.replace(path: '/$workspaceSlug/projects/$projectId/pages/');

  @override
  Uri webUrlForProject(String workspaceSlug, String projectId) =>
      _client.baseUrl.replace(path: '/$workspaceSlug/projects/$projectId/issues/');

  @override
  Uri webUrlForTask(String workspaceSlug, String projectId, String taskId, String key) =>
      _client.baseUrl.replace(path: '/$workspaceSlug/browse/$key/');
}

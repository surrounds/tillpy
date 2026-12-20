import '../entities/remote.dart';
import '../entities/tasks.dart';

/// Why a request to a provider failed, in terms the UI can explain.
enum ProviderErrorKind {
  /// Host unreachable, DNS failure, timeout, connection refused.
  network,

  /// Plain http refused by the platform or by the connection settings.
  insecureTransport,

  /// TLS certificate is not trusted.
  certificate,

  /// The address answered, but it is not the expected kind of server.
  notThisProvider,

  /// Token missing, wrong or revoked.
  unauthorized,

  /// Token works, but this workspace or project is not accessible.
  forbidden,
  notFound,

  /// The server refused the data sent (validation error).
  rejected,
  rateLimited,
  server,
  unexpected,
}

class ProviderException implements Exception {
  const ProviderException(this.kind, this.message, {this.statusCode, this.retryAfter});

  final ProviderErrorKind kind;

  /// Developer-facing detail. Never contains credentials.
  final String message;
  final int? statusCode;
  final Duration? retryAfter;

  @override
  String toString() => 'ProviderException(${kind.name}${statusCode != null ? ' $statusCode' : ''}): $message';
}

/// Contract every integration implements. Adapters fetch and send data; they
/// never filter for the UI. Filtering, sorting and search run on the local
/// database, because most self-hosted APIs (Plane CE included) cannot filter.
abstract interface class ProviderAdapter {
  ProviderType get type;

  /// Checks the server and the credentials. Throws [ProviderException].
  Future<ConnectionProbe> probe();

  ProviderCapabilities get capabilities;

  /// Confirms that the credentials can open this workspace.
  Future<RemoteWorkspace> resolveWorkspace(String slug);

  /// All projects of a workspace the user can see, page by page.
  Stream<RemotePage<RemoteProject>> projects(String workspaceSlug);

  /// States, labels and members of a project.
  Future<ProjectMeta> projectMeta(String workspaceSlug, String projectId);

  /// Tasks changed after [since] (all tasks when null), newest change first.
  /// Includes descriptions. The stream ends once older changes are reached.
  Stream<RemotePage<RemoteTask>> tasksChangedSince(String workspaceSlug, String projectId, DateTime? since);

  /// Every task of the project without descriptions, for the periodic sweep
  /// that finds deletions and edits that did not move `updatedAt`.
  Stream<RemotePage<RemoteTask>> taskSweep(String workspaceSlug, String projectId);

  /// One task with its description.
  Future<RemoteTask> task(String workspaceSlug, String projectId, String taskId);

  Future<List<RemoteComment>> comments(String workspaceSlug, String projectId, String taskId);

  /// Not retried after a network error, so a lost response never creates a
  /// duplicate.
  Future<RemoteTask> createTask(String workspaceSlug, CreateTaskInput input);

  /// Sends only the fields in [patch].
  Future<RemoteTask> updateTask(String workspaceSlug, String projectId, String taskId, TaskPatch patch);

  /// [text] is plain text; the adapter converts it to the provider's format.
  Future<RemoteComment> addComment(String workspaceSlug, String projectId, String taskId, String text);

  /// Server-side search across the workspace. Only when
  /// [ProviderCapabilities.remoteSearch] is set.
  Future<List<RemoteTaskRef>> searchTasks(String workspaceSlug, String text);

  /// Links to open an entity in the provider's own web app.
  Uri webUrlForProject(String workspaceSlug, String projectId);
  Uri webUrlForTask(String workspaceSlug, String projectId, String taskId, String key);
  Uri webUrlForProjectPages(String workspaceSlug, String projectId);
}

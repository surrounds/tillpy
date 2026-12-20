import '../entities/remote.dart';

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
///
/// Phase 1 covers connection checks and projects. Tasks, comments and
/// mutations join in phase 2.
abstract interface class ProviderAdapter {
  ProviderType get type;

  /// Checks the server and the credentials. Throws [ProviderException].
  Future<ConnectionProbe> probe();

  ProviderCapabilities get capabilities;

  /// Confirms that the credentials can open this workspace.
  Future<RemoteWorkspace> resolveWorkspace(String slug);

  /// All projects of a workspace the user can see, page by page.
  Stream<RemotePage<RemoteProject>> projects(String workspaceSlug);

  /// Link to open an entity in the provider's own web app.
  Uri webUrlForProject(String workspaceSlug, String projectId);
}

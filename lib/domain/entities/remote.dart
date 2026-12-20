/// Provider-neutral shapes that adapters return. They carry the provider's own
/// ids; the local database pairs every id with its connection, because ids are
/// only unique inside one server.
library;

enum ProviderType {
  plane('plane', 'Plane'),

  /// Built-in sample data, no server.
  demo('demo', 'Demo');

  const ProviderType(this.id, this.label);
  final String id;
  final String label;

  static ProviderType fromId(String id) =>
      values.firstWhere((t) => t.id == id, orElse: () => throw ArgumentError('Unknown provider: $id'));
}

/// What a provider can do. The UI hides what is not supported.
class ProviderCapabilities {
  const ProviderCapabilities({
    this.pages = false,
    this.comments = false,
    this.subtasks = false,
    this.attachments = false,
    this.cycles = false,
    this.modules = false,
    this.labels = false,
    this.taskEditing = false,
    this.webhooks = false,
    this.serverSideFilters = false,
    this.incrementalSync = false,
    this.remoteSearch = false,
  });

  final bool pages;
  final bool comments;
  final bool subtasks;
  final bool attachments;
  final bool cycles;
  final bool modules;
  final bool labels;
  final bool taskEditing;
  final bool webhooks;
  final bool serverSideFilters;
  final bool incrementalSync;

  /// Full-text search on the server, for tasks not in the cache.
  final bool remoteSearch;
}

class RemoteUser {
  const RemoteUser({required this.id, required this.displayName, this.email, this.avatarUrl});
  final String id;
  final String displayName;
  final String? email;
  final String? avatarUrl;
}

class RemoteWorkspace {
  const RemoteWorkspace({required this.slug, required this.name});

  /// Plane identifies workspaces by slug in every URL, so the slug is the id.
  final String slug;
  final String name;
}

class RemoteProject {
  const RemoteProject({
    required this.id,
    required this.workspaceSlug,
    required this.name,
    required this.identifier,
    required this.updatedAt,
    this.description,
    this.emoji,
    this.color,
    this.isMember = true,
    this.archived = false,
  });

  final String id;
  final String workspaceSlug;
  final String name;

  /// Short key used in task ids, e.g. `WEB` in `WEB-42`.
  final String identifier;
  final DateTime updatedAt;
  final String? description;
  final String? emoji;

  /// `#rrggbb` when the provider defines one.
  final String? color;
  final bool isMember;
  final bool archived;
}

/// Result of checking a server before saving a connection.
class ConnectionProbe {
  const ConnectionProbe({
    required this.baseUrl,
    required this.user,
    required this.capabilities,
    this.serverVersion,
    this.edition,
  });

  final Uri baseUrl;
  final RemoteUser user;
  final ProviderCapabilities capabilities;
  final String? serverVersion;
  final String? edition;
}

/// One page of a paged listing.
class RemotePage<T> {
  const RemotePage(this.items, {this.nextCursor});
  final List<T> items;
  final String? nextCursor;
  bool get hasMore => nextCursor != null;
}

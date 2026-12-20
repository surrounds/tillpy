import '../../domain/entities/remote.dart';

/// Plane JSON → provider-neutral shapes. Tolerant of missing fields, since
/// older and newer Plane versions differ in what they send.
abstract final class PlaneMappers {
  static RemoteUser user(Map<String, dynamic> j) {
    final display = _str(j['display_name']);
    final full = [_str(j['first_name']), _str(j['last_name'])].whereType<String>().join(' ').trim();
    return RemoteUser(
      id: j['id'] as String,
      displayName: display ?? (full.isNotEmpty ? full : (_str(j['email']) ?? 'Unknown user')),
      email: _str(j['email']),
      avatarUrl: _str(j['avatar_url']) ?? _str(j['avatar']),
    );
  }

  static RemoteProject project(Map<String, dynamic> j, String workspaceSlug) {
    return RemoteProject(
      id: j['id'] as String,
      workspaceSlug: workspaceSlug,
      name: _str(j['name']) ?? 'Untitled project',
      identifier: _str(j['identifier']) ?? '',
      updatedAt: DateTime.tryParse(j['updated_at'] as String? ?? '')?.toUtc() ?? DateTime.utc(1970),
      description: _str(j['description']),
      emoji: projectEmoji(j),
      color: projectColor(j),
      isMember: j['is_member'] != false,
      archived: j['archived_at'] != null,
    );
  }

  /// Plane stores emoji as decimal code points, joined by `-` for sequences:
  /// `logo_props: {in_use: emoji, emoji: {value: "128071"}}`. Older projects
  /// use the top-level `emoji` field the same way.
  static String? projectEmoji(Map<String, dynamic> j) {
    final logo = j['logo_props'];
    String? raw;
    if (logo is Map && logo['in_use'] == 'emoji' && logo['emoji'] is Map) {
      raw = _str((logo['emoji'] as Map)['value']);
    }
    raw ??= _str(j['emoji']);
    if (raw == null) return null;
    final codes = raw.split('-').map(int.tryParse).toList();
    if (codes.isEmpty || codes.any((c) => c == null || c <= 0 || c > 0x10FFFF)) return null;
    return String.fromCharCodes(codes.cast<int>());
  }

  /// Color of the project icon when the project uses an icon, as `#rrggbb`.
  static String? projectColor(Map<String, dynamic> j) {
    final logo = j['logo_props'];
    if (logo is Map && logo['icon'] is Map) return _str((logo['icon'] as Map)['color']);
    return null;
  }

  static String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
}

import '../../domain/entities/remote.dart';
import '../../domain/entities/tasks.dart';

/// Plane JSON → provider-neutral shapes. Tolerant of missing fields, since
/// older and newer Plane versions differ in what they send.
abstract final class PlaneMappers {
  static RemoteUser user(Map<String, dynamic> j) {
    final m = member(j);
    return RemoteUser(id: m.id, displayName: m.displayName, email: m.email, avatarUrl: m.avatarUrl);
  }

  static RemoteMember member(Map<String, dynamic> j) {
    // Workspace and project member listings may nest the user under `member`.
    final u = j['member'] is Map<String, dynamic> ? j['member'] as Map<String, dynamic> : j;
    final display = _str(u['display_name']);
    final full = [_str(u['first_name']), _str(u['last_name'])].whereType<String>().join(' ').trim();
    return RemoteMember(
      id: u['id'] as String,
      displayName: display ?? (full.isNotEmpty ? full : (_str(u['email']) ?? 'Unknown user')),
      email: _str(u['email']),
      avatarUrl: _str(u['avatar_url']) ?? _str(u['avatar']),
    );
  }

  static RemoteProject project(Map<String, dynamic> j, String workspaceSlug) {
    return RemoteProject(
      id: j['id'] as String,
      workspaceSlug: workspaceSlug,
      name: _str(j['name']) ?? 'Untitled project',
      identifier: _str(j['identifier']) ?? '',
      updatedAt: _time(j['updated_at']) ?? DateTime.utc(1970),
      description: _str(j['description']),
      emoji: projectEmoji(j),
      color: projectColor(j),
      isMember: j['is_member'] != false,
      archived: j['archived_at'] != null,
    );
  }

  /// Plane groups: backlog, unstarted, started, completed, cancelled, triage.
  static TaskCategory category(String? group) => switch (group) {
        'backlog' || 'triage' => TaskCategory.backlog,
        'unstarted' => TaskCategory.todo,
        'started' => TaskCategory.inProgress,
        'completed' => TaskCategory.done,
        'cancelled' => TaskCategory.cancelled,
        _ => TaskCategory.todo,
      };

  static RemoteState state(Map<String, dynamic> j) {
    final group = _str(j['group']) ?? 'unstarted';
    return RemoteState(
      id: j['id'] as String,
      name: _str(j['name']) ?? group,
      category: category(group),
      rawGroup: group,
      color: _str(j['color']),
      sequence: (j['sequence'] as num?)?.toDouble() ?? 0,
      isDefault: j['default'] == true,
    );
  }

  static RemoteLabel label(Map<String, dynamic> j) => RemoteLabel(
        id: j['id'] as String,
        name: _str(j['name']) ?? 'Label',
        color: _str(j['color']),
        parentId: _str(j['parent']),
      );

  static RemoteTask task(Map<String, dynamic> j, {required String projectId, bool descriptionLoaded = true}) {
    return RemoteTask(
      id: j['id'] as String,
      projectId: _str(j['project']) ?? projectId,
      sequenceId: (j['sequence_id'] as num?)?.toInt() ?? 0,
      name: _str(j['name']) ?? 'Untitled',
      descriptionHtml: descriptionLoaded ? _html(j['description_html']) : null,
      descriptionLoaded: descriptionLoaded,
      stateId: _id(j['state']),
      priority: TaskPriority.fromName(_str(j['priority'])),
      assigneeIds: _ids(j['assignees']),
      labelIds: _ids(j['labels']),
      parentId: _id(j['parent']),
      startDate: LocalDate.tryParse(_str(j['start_date'])),
      dueDate: LocalDate.tryParse(_str(j['target_date'])),
      completedAt: _time(j['completed_at']),
      createdAt: _time(j['created_at']) ?? DateTime.utc(1970),
      updatedAt: _time(j['updated_at']) ?? DateTime.utc(1970),
      sortOrder: (j['sort_order'] as num?)?.toDouble() ?? 0,
    );
  }

  static RemoteComment comment(Map<String, dynamic> j, {required String taskId}) => RemoteComment(
        id: j['id'] as String,
        taskId: _id(j['issue']) ?? taskId,
        bodyHtml: _str(j['comment_html']) ?? '',
        authorId: _id(j['actor']) ?? _id(j['created_by']),
        createdAt: _time(j['created_at']) ?? DateTime.utc(1970),
        updatedAt: _time(j['updated_at']) ?? _time(j['created_at']) ?? DateTime.utc(1970),
      );

  /// JSON body for a partial update: only the fields in [patch].
  static Map<String, dynamic> patchBody(TaskPatch patch) => {
        if (patch.name != null) 'name': patch.name!.value,
        if (patch.stateId != null) 'state': patch.stateId!.value,
        if (patch.priority != null) 'priority': patch.priority!.value.name,
        if (patch.assigneeIds != null) 'assignees': patch.assigneeIds!.value,
        if (patch.labelIds != null) 'labels': patch.labelIds!.value,
        if (patch.parentId != null) 'parent': patch.parentId!.value,
        if (patch.startDate != null) 'start_date': patch.startDate!.value?.iso,
        if (patch.dueDate != null) 'target_date': patch.dueDate!.value?.iso,
      };

  static Map<String, dynamic> createBody(CreateTaskInput i) => {
        'name': i.name.trim(),
        if (i.descriptionText != null && i.descriptionText!.trim().isNotEmpty)
          'description_html': textToHtml(i.descriptionText!),
        'state': ?i.stateId,
        'priority': i.priority.name,
        if (i.assigneeIds.isNotEmpty) 'assignees': i.assigneeIds,
        if (i.labelIds.isNotEmpty) 'labels': i.labelIds,
        'parent': ?i.parentId,
        'start_date': ?i.startDate?.iso,
        'target_date': ?i.dueDate?.iso,
      };

  /// Plain text → HTML paragraphs, escaped. Blank lines split paragraphs,
  /// single line breaks become `<br>`.
  static String textToHtml(String text) {
    final paragraphs = text.trim().split(RegExp(r'\n\s*\n'));
    return paragraphs.map((p) => '<p>${_escape(p.trim()).replaceAll('\n', '<br>')}</p>').join();
  }

  static String _escape(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');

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

  /// Plane sends `<p></p>` for an empty description.
  static String? _html(Object? v) {
    final s = _str(v);
    if (s == null) return null;
    return RegExp(r'^(<p>\s*</p>)+$').hasMatch(s) ? null : s;
  }

  static DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;

  /// A related object arrives as an id, or as an object when expanded.
  static String? _id(Object? v) {
    if (v is String && v.isNotEmpty) return v;
    if (v is Map && v['id'] is String) return v['id'] as String;
    return null;
  }

  static List<String> _ids(Object? v) => v is List ? v.map(_id).whereType<String>().toList() : const [];

  static String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
}

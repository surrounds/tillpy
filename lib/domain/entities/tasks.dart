/// Provider-neutral task shapes. Ids are the provider's own; the database
/// pairs them with the connection id.
library;

/// Normalised status category. Providers keep their own states; the UI
/// filters and colors by category.
enum TaskCategory {
  backlog,
  todo,
  inProgress,
  done,
  cancelled;

  bool get isClosed => this == done || this == cancelled;

  static TaskCategory fromName(String? name) =>
      values.firstWhere((c) => c.name == name, orElse: () => TaskCategory.todo);
}

enum TaskPriority {
  urgent,
  high,
  medium,
  low,
  none;

  /// Lower is more important; used for sorting.
  int get rank => index;

  static TaskPriority fromName(String? name) =>
      values.firstWhere((p) => p.name == name, orElse: () => TaskPriority.none);
}

/// Date without time, as providers store start and due dates. Kept as
/// `yyyy-MM-dd` so no time zone can move it to another day.
class LocalDate implements Comparable<LocalDate> {
  const LocalDate(this.year, this.month, this.day);

  factory LocalDate.fromDateTime(DateTime t) => LocalDate(t.year, t.month, t.day);

  static LocalDate? tryParse(String? s) {
    if (s == null) return null;
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(s);
    if (m == null) return null;
    return LocalDate(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  }

  final int year;
  final int month;
  final int day;

  DateTime toDateTime() => DateTime(year, month, day);
  LocalDate addDays(int days) => LocalDate.fromDateTime(DateTime(year, month, day + days));

  String get iso => '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';

  @override
  int compareTo(LocalDate other) => iso.compareTo(other.iso);

  @override
  bool operator ==(Object other) => other is LocalDate && other.iso == iso;

  @override
  int get hashCode => iso.hashCode;

  @override
  String toString() => iso;
}

class RemoteState {
  const RemoteState({
    required this.id,
    required this.name,
    required this.category,
    required this.rawGroup,
    this.color,
    this.sequence = 0,
    this.isDefault = false,
  });

  final String id;
  final String name;
  final TaskCategory category;

  /// The provider's own group name, kept for display and debugging.
  final String rawGroup;
  final String? color;
  final double sequence;
  final bool isDefault;
}

class RemoteLabel {
  const RemoteLabel({required this.id, required this.name, this.color, this.parentId});
  final String id;
  final String name;
  final String? color;
  final String? parentId;
}

class RemoteMember {
  const RemoteMember({required this.id, required this.displayName, this.email, this.avatarUrl});
  final String id;
  final String displayName;
  final String? email;
  final String? avatarUrl;
}

/// States, labels and members of one project.
class ProjectMeta {
  const ProjectMeta({required this.states, required this.labels, required this.members});
  final List<RemoteState> states;
  final List<RemoteLabel> labels;
  final List<RemoteMember> members;
}

class RemoteTask {
  const RemoteTask({
    required this.id,
    required this.projectId,
    required this.sequenceId,
    required this.name,
    required this.updatedAt,
    required this.createdAt,
    this.descriptionHtml,
    this.descriptionLoaded = true,
    this.stateId,
    this.priority = TaskPriority.none,
    this.assigneeIds = const [],
    this.labelIds = const [],
    this.parentId,
    this.startDate,
    this.dueDate,
    this.completedAt,
    this.sortOrder = 0,
  });

  final String id;
  final String projectId;
  final int sequenceId;
  final String name;
  final String? descriptionHtml;

  /// False when the listing left the description out (light sweep). The
  /// stored description must then be kept, not cleared.
  final bool descriptionLoaded;
  final String? stateId;
  final TaskPriority priority;
  final List<String> assigneeIds;
  final List<String> labelIds;
  final String? parentId;
  final LocalDate? startDate;
  final LocalDate? dueDate;
  final DateTime? completedAt;
  final DateTime createdAt;
  final DateTime updatedAt;
  final double sortOrder;
}

class RemoteComment {
  const RemoteComment({
    required this.id,
    required this.taskId,
    required this.bodyHtml,
    required this.createdAt,
    required this.updatedAt,
    this.authorId,
  });

  final String id;
  final String taskId;
  final String bodyHtml;
  final String? authorId;
  final DateTime createdAt;
  final DateTime updatedAt;
}

/// Wraps a value in a patch so that "set to null" differs from "unchanged".
class Change<T> {
  const Change(this.value);
  final T value;
}

/// Only the fields that changed. Sent as a partial update so edits made by
/// other people to other fields are never overwritten.
class TaskPatch {
  const TaskPatch({
    this.name,
    this.stateId,
    this.priority,
    this.assigneeIds,
    this.labelIds,
    this.parentId,
    this.startDate,
    this.dueDate,
  });

  final Change<String>? name;
  final Change<String>? stateId;
  final Change<TaskPriority>? priority;
  final Change<List<String>>? assigneeIds;
  final Change<List<String>>? labelIds;
  final Change<String?>? parentId;
  final Change<LocalDate?>? startDate;
  final Change<LocalDate?>? dueDate;

  bool get isEmpty =>
      name == null &&
      stateId == null &&
      priority == null &&
      assigneeIds == null &&
      labelIds == null &&
      parentId == null &&
      startDate == null &&
      dueDate == null;
}

class CreateTaskInput {
  const CreateTaskInput({
    required this.projectId,
    required this.name,
    this.descriptionText,
    this.stateId,
    this.priority = TaskPriority.none,
    this.assigneeIds = const [],
    this.labelIds = const [],
    this.parentId,
    this.startDate,
    this.dueDate,
  });

  final String projectId;
  final String name;

  /// Plain text; the adapter turns it into the provider's format.
  final String? descriptionText;
  final String? stateId;
  final TaskPriority priority;
  final List<String> assigneeIds;
  final List<String> labelIds;
  final String? parentId;
  final LocalDate? startDate;
  final LocalDate? dueDate;
}

/// A search hit from the provider: enough to fetch the task.
class RemoteTaskRef {
  const RemoteTaskRef({required this.id, required this.projectId, required this.sequenceId, required this.name});
  final String id;
  final String projectId;
  final int sequenceId;
  final String name;
}

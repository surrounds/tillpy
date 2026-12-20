import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/text/html_text.dart';
import '../../core/text/html_view.dart';
import '../../domain/adapters/provider_adapter.dart';
import '../../domain/entities/tasks.dart';
import '../connections/error_text.dart';
import '../reminders/reminder_planner.dart';
import '../settings/settings_screen.dart';
import 'pickers.dart';
import 'task_repository.dart';
import 'task_widgets.dart';

class TaskDetailScreen extends ConsumerStatefulWidget {
  const TaskDetailScreen({super.key, required this.connectionId, required this.taskId});
  final String connectionId;
  final String taskId;

  @override
  ConsumerState<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends ConsumerState<TaskDetailScreen> {
  bool _refreshing = false;
  bool _refreshed = false;
  final _comment = TextEditingController();
  bool _sendingComment = false;

  (String, String) get _key => (widget.connectionId, widget.taskId);

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _refresh(TaskItem item) async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await ref.read(taskRepositoryProvider).refresh(item);
    } on ProviderException catch (e) {
      if (mounted && e.kind != ProviderErrorKind.network) _showError(e);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  void _showError(Object e) {
    final text = e is ProviderException ? describeEditError(e.kind) : 'Something went wrong.';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _update(TaskItem item, TaskPatch patch) async {
    try {
      await ref.read(taskRepositoryProvider).update(item, patch);
    } catch (e) {
      if (mounted) _showError(e);
    }
  }

  Future<void> _sendComment(TaskItem item) async {
    final text = _comment.text.trim();
    if (text.isEmpty || _sendingComment) return;
    setState(() => _sendingComment = true);
    try {
      await ref.read(taskRepositoryProvider).addComment(item, text);
      _comment.clear();
    } catch (e) {
      if (mounted) _showError(e);
    } finally {
      if (mounted) setState(() => _sendingComment = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final task = ref.watch(taskProvider(_key));
    return switch (task) {
      AsyncData(value: final item?) => _buildTask(context, item),
      AsyncData() => Scaffold(
          appBar: AppBar(),
          body: const EmptyState(
            icon: Icons.search_off,
            title: 'Task not found',
            body: 'It may have been deleted on the server.',
          ),
        ),
      AsyncError(:final error) => Scaffold(appBar: AppBar(), body: Center(child: Text('Error: ${error.runtimeType}'))),
      _ => Scaffold(appBar: AppBar(), body: const Center(child: CircularProgressIndicator())),
    };
  }

  Widget _buildTask(BuildContext context, TaskItem item) {
    if (!_refreshed) {
      _refreshed = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _refresh(item));
    }
    final theme = Theme.of(context);
    final colors = TillpyColors.of(context);
    final projectKey = (item.connectionId, item.project.externalId);
    final today = LocalDate.fromDateTime(ref.watch(clockProvider)());
    final assignees = ref.watch(taskAssigneesProvider(_key)).value ?? const [];
    final labels = ref.watch(taskLabelsProvider(_key)).value ?? const [];
    final subtasks = ref.watch(subtasksProvider(_key)).value ?? const [];
    final comments = ref.watch(taskCommentsProvider(_key)).value ?? const [];
    final parent = item.task.parentId == null
        ? null
        : ref.watch(taskProvider((item.connectionId, item.task.parentId!))).value;
    final description = htmlToPlainText(item.task.descriptionHtml);
    // Watched here so pickers open with data at once; Riverpod pauses
    // providers nobody listens to.
    final projectStates = ref.watch(projectStatesProvider(projectKey)).value ?? const [];
    final projectMembers = ref.watch(projectMembersProvider(projectKey)).value ?? const [];
    final projectLabels = ref.watch(projectLabelsProvider(projectKey)).value ?? const [];
    final projectTasks = ref.watch(projectTasksProvider(projectKey)).value ?? const [];

    return Scaffold(
      appBar: AppBar(
        title: Text(item.key),
        bottom: _refreshing
            ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2))
            : null,
        actions: [
          IconButton(
            tooltip: 'Open in browser',
            icon: const Icon(Icons.open_in_new),
            onPressed: () async {
              final url = await ref.read(taskRepositoryProvider).webUrl(item);
              await launchUrl(url, mode: LaunchMode.externalApplication);
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _refresh(item),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: InkWell(
                key: const Key('editTitle'),
                onTap: () async {
                  final name = await editTextDialog(context, title: 'Task title', initial: item.task.name);
                  if (name != null && name.trim().isNotEmpty && name.trim() != item.task.name) {
                    await _update(item, TaskPatch(name: Change(name.trim())));
                  }
                },
                child: Text(item.task.name, style: theme.textTheme.headlineSmall),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text('${item.project.name} · ${item.connection.name}',
                  style: theme.textTheme.bodySmall?.copyWith(color: colors.textSecondary)),
            ),
            const SizedBox(height: 8),
            _Property(
              key: const Key('stateRow'),
              icon: CategoryIcon(category: item.category, color: item.state?.color, announce: false),
              label: 'Status',
              value: item.state?.name ?? 'Unknown',
              onTap: () async {
                final picked = await pickState(context, projectStates, item.task.stateId);
                if (picked != null && picked != item.task.stateId) {
                  await _update(item, TaskPatch(stateId: Change(picked)));
                }
              },
            ),
            _Property(
              key: const Key('priorityRow'),
              icon: PriorityDot(item.priority, size: 12, announce: false),
              label: 'Priority',
              value: priorityLabel(item.priority),
              onTap: () async {
                final picked = await pickPriority(context, item.priority);
                if (picked != null && picked != item.priority) {
                  await _update(item, TaskPatch(priority: Change(picked)));
                }
              },
            ),
            _Property(
              key: const Key('startRow'),
              icon: const Icon(Icons.play_arrow_outlined, size: 20),
              label: 'Start date',
              value: item.startDate == null ? 'None' : formatFullDate(item.startDate!),
              onTap: () async {
                final r = await pickDate(context, item.startDate, today);
                if (r != null && r.value != item.startDate) await _update(item, TaskPatch(startDate: r));
              },
            ),
            _Property(
              key: const Key('dueRow'),
              icon: const Icon(Icons.event_outlined, size: 20),
              label: 'Due date',
              value: item.dueDate == null ? 'None' : formatFullDate(item.dueDate!),
              trailing: item.dueDate == null
                  ? null
                  : DueChip(due: item.dueDate!, today: today, closed: item.category.isClosed),
              onTap: () async {
                final r = await pickDate(context, item.dueDate, today);
                if (r != null && r.value != item.dueDate) await _update(item, TaskPatch(dueDate: r));
              },
            ),
            _ReminderRow(item: item),
            _Property(
              key: const Key('assigneesRow'),
              icon: const Icon(Icons.person_outline, size: 20),
              label: 'Assignees',
              value: assignees.isEmpty ? 'Nobody' : assignees.map((m) => m.displayName).join(', '),
              onTap: () async {
                final picked = await pickMany(
                  context,
                  title: 'Assignees',
                  options: [for (final m in projectMembers) (m.externalId, m.displayName)],
                  selected: assignees.map((m) => m.externalId).toSet(),
                );
                if (picked != null) await _update(item, TaskPatch(assigneeIds: Change(picked.toList())));
              },
            ),
            _Property(
              key: const Key('labelsRow'),
              icon: const Icon(Icons.label_outline, size: 20),
              label: 'Labels',
              value: labels.isEmpty ? 'None' : labels.map((l) => l.name).join(', '),
              onTap: () async {
                final picked = await pickMany(
                  context,
                  title: 'Labels',
                  options: [for (final l in projectLabels) (l.externalId, l.name)],
                  selected: labels.map((l) => l.externalId).toSet(),
                );
                if (picked != null) await _update(item, TaskPatch(labelIds: Change(picked.toList())));
              },
            ),
            _Property(
              key: const Key('parentRow'),
              icon: const Icon(Icons.account_tree_outlined, size: 20),
              label: 'Parent',
              value: parent == null ? 'None' : '${parent.key} ${parent.task.name}',
              onTap: () async {
                final candidates =
                    projectTasks.where((t) => t.id != item.id && t.task.parentId != item.id).toList();
                final picked = await pickParent(context, candidates, item.task.parentId);
                if (picked != null && picked.value != item.task.parentId) {
                  await _update(item, TaskPatch(parentId: picked));
                }
              },
              onLongPress: parent == null ? null : () => context.push('/tasks/${parent.connectionId}/${parent.id}'),
            ),
            if (subtasks.isNotEmpty) ...[
              SectionHeader('Subtasks', count: subtasks.length),
              for (final s in subtasks) TaskTile(item: s, today: today, showProject: false),
            ],
            const SectionHeader('Description'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: description.isEmpty
                  ? Text('No description', style: TextStyle(color: colors.textSecondary))
                  : HtmlView(item.task.descriptionHtml!, baseUrl: Uri.tryParse(item.connection.baseUrl)),
            ),
            SectionHeader('Comments', count: comments.length),
            for (final c in comments) _CommentTile(c, today: today, baseUrl: Uri.tryParse(item.connection.baseUrl)),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('commentField'),
                      controller: _comment,
                      minLines: 1,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(hintText: 'Add a comment'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    key: const Key('sendComment'),
                    tooltip: 'Send comment',
                    onPressed: _sendingComment ? null : () => _sendComment(item),
                    icon: _sendingComment
                        ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Property extends StatelessWidget {
  const _Property({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
    this.trailing,
    this.onLongPress,
  });

  final Widget icon;
  final String label;
  final String value;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final secondary = TillpyColors.of(context).textSecondary;
    return ListTile(
      dense: true,
      onTap: onTap,
      onLongPress: onLongPress,
      leading: SizedBox(width: 24, child: Center(child: icon)),
      minLeadingWidth: 24,
      title: Row(
        children: [
          SizedBox(width: 96, child: Text(label, style: TextStyle(color: secondary))),
          Expanded(child: Text(value, maxLines: 2, overflow: TextOverflow.ellipsis)),
        ],
      ),
      trailing: trailing,
    );
  }
}

class _CommentTile extends StatelessWidget {
  const _CommentTile(this.item, {required this.today, this.baseUrl});
  final CommentItem item;
  final LocalDate today;
  final Uri? baseUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = TillpyColors.of(context).textSecondary;
    final created = item.comment.createdAt.toLocal();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${item.author?.displayName ?? 'Someone'} · ${formatDue(LocalDate.fromDateTime(created), today)}',
            style: theme.textTheme.labelMedium?.copyWith(color: secondary),
          ),
          const SizedBox(height: 2),
          HtmlView(item.comment.bodyHtml, baseUrl: baseUrl),
        ],
      ),
    );
  }
}

/// Default reminder (from settings) or a custom moment for this task.
class _ReminderRow extends ConsumerWidget {
  const _ReminderRow({required this.item});
  final TaskItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(reminderSettingsProvider).value ?? const ReminderSettings();
    final custom = ref.watch(customReminderProvider((item.connectionId, item.id))).value;
    final l = MaterialLocalizations.of(context);
    String moment(DateTime t) =>
        '${formatFullDate(LocalDate.fromDateTime(t))}, ${l.formatTimeOfDay(TimeOfDay.fromDateTime(t), alwaysUse24HourFormat: MediaQuery.of(context).alwaysUse24HourFormat)}';
    final value = !settings.enabled
        ? 'Off'
        : custom != null
            ? moment(custom)
            : item.dueDate == null
                ? 'None (no due date)'
                : 'Default, ${formatMinutes(context, settings.dueMinutes)}';
    return _Property(
      key: const Key('reminderRow'),
      icon: const Icon(Icons.notifications_none, size: 20),
      label: 'Reminder',
      value: value,
      onTap: () async {
        if (!settings.enabled) {
          context.push('/settings');
          return;
        }
        final service = ref.read(reminderServiceProvider);
        final action = await showModalBottomSheet<String>(
          context: context,
          showDragHandle: true,
          builder: (context) => SizedBox(
            width: double.infinity,
            child: SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    key: const Key('reminderCustom'),
                    leading: const Icon(Icons.edit_notifications_outlined),
                    title: const Text('Pick date and time'),
                    onTap: () => Navigator.pop(context, 'custom'),
                  ),
                  if (custom != null)
                    ListTile(
                      key: const Key('reminderDefault'),
                      leading: const Icon(Icons.restore),
                      title: const Text('Use the default reminder'),
                      onTap: () => Navigator.pop(context, 'default'),
                    ),
                ],
              ),
            ),
          ),
        );
        if (action == 'default') {
          await service.setCustomReminder(item.connectionId, item.id, null);
        } else if (action == 'custom' && context.mounted) {
          final now = DateTime.now();
          final base = custom ?? item.dueDate?.toDateTime().add(Duration(minutes: settings.dueMinutes)) ?? now;
          final date = await showDatePicker(
            context: context,
            initialDate: base.isBefore(now) ? now : base,
            firstDate: DateTime(now.year, now.month, now.day),
            lastDate: DateTime(now.year + 5),
          );
          if (date == null || !context.mounted) return;
          final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(base));
          if (time == null) return;
          await service.setCustomReminder(
              item.connectionId, item.id, DateTime(date.year, date.month, date.day, time.hour, time.minute));
        }
      },
    );
  }
}

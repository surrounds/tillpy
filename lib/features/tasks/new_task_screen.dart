import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../core/database/app_database.dart';
import '../../domain/adapters/provider_adapter.dart';
import '../../domain/entities/tasks.dart';
import '../connections/error_text.dart';
import 'pickers.dart';
import 'task_widgets.dart';

/// Quick task creation: project, title and the few fields people set most.
/// Everything else is edited on the task screen afterwards.
class NewTaskScreen extends ConsumerStatefulWidget {
  const NewTaskScreen({super.key, this.connectionId, this.projectId});
  final String? connectionId;
  final String? projectId;

  @override
  ConsumerState<NewTaskScreen> createState() => _NewTaskScreenState();
}

class _NewTaskScreenState extends ConsumerState<NewTaskScreen> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  /// `connectionId/projectId`: rows are rewritten by sync, ids are stable.
  String? _projectKey;
  String? _stateId;
  TaskPriority _priority = TaskPriority.none;
  LocalDate? _due;
  bool _assignToMe = true;
  bool _saving = false;
  String? _error;

  static String _key((Connection, Project) p) => '${p.$1.id}/${p.$2.externalId}';

  (Connection, Project)? _selected(List<(Connection, Project)> projects) =>
      projects.where((p) => _key(p) == _projectKey).firstOrNull;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final project = _selected(ref.read(projectsProvider).value ?? const []);
    if (project == null || _title.text.trim().isEmpty || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final (connection, p) = project;
      final id = await ref.read(taskRepositoryProvider).create(
            connection,
            p,
            CreateTaskInput(
              projectId: p.externalId,
              name: _title.text.trim(),
              descriptionText: _description.text,
              stateId: _stateId,
              priority: _priority,
              dueDate: _due,
              assigneeIds: _assignToMe ? [connection.remoteUserId] : const [],
            ),
          );
      if (mounted) context.pushReplacement('/tasks/${connection.id}/$id');
    } on ProviderException catch (e) {
      setState(() => _error = describeEditError(e.kind));
    } catch (_) {
      setState(() => _error = 'Could not create the task.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final projects = ref.watch(projectsProvider).value ?? const <(Connection, Project)>[];
    _projectKey ??= widget.projectId != null
        ? '${widget.connectionId}/${widget.projectId}'
        : (projects.isEmpty ? null : _key(projects.first));
    final selected = _selected(projects);
    final states = selected == null
        ? const <TaskState>[]
        : ref.watch(projectStatesProvider((selected.$1.id, selected.$2.externalId))).value ?? const <TaskState>[];
    final state = states.where((s) => s.externalId == _stateId).firstOrNull ??
        states.where((s) => s.isDefault).firstOrNull;
    final today = LocalDate.fromDateTime(ref.watch(clockProvider)());
    final canSave = selected != null && _title.text.trim().isNotEmpty && !_saving;

    return Scaffold(
      appBar: AppBar(
        title: const Text('New task'),
        actions: [
          TextButton(
            key: const Key('createTask'),
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).appBarTheme.foregroundColor),
            onPressed: canSave ? _save : null,
            child: _saving
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Create'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<String>(
            key: const Key('projectField'),
            initialValue: selected == null ? null : _key(selected),
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Project'),
            items: [
              for (final p in projects)
                DropdownMenuItem(
                  value: _key(p),
                  child: Text('${p.$2.name} · ${p.$1.name}', overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (k) => setState(() {
              _projectKey = k;
              _stateId = null;
            }),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('titleField'),
            controller: _title,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Title'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('descriptionField'),
            controller: _description,
            minLines: 3,
            maxLines: 8,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Description (optional)', alignLabelWithHint: true),
          ),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: state == null
                ? const Icon(Icons.circle_outlined)
                : CategoryIcon(category: TaskCategory.fromName(state.category), color: state.color, announce: false),
            title: Text(state?.name ?? 'Default status'),
            onTap: states.isEmpty
                ? null
                : () async {
                    final picked = await pickState(context, states, state?.externalId);
                    if (picked != null) setState(() => _stateId = picked);
                  },
          ),
          ListTile(
            key: const Key('newPriority'),
            contentPadding: EdgeInsets.zero,
            leading: SizedBox(width: 24, child: Center(child: PriorityDot(_priority, size: 12, announce: false))),
            title: Text(priorityLabel(_priority)),
            onTap: () async {
              final picked = await pickPriority(context, _priority);
              if (picked != null) setState(() => _priority = picked);
            },
          ),
          ListTile(
            key: const Key('newDue'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event_outlined),
            title: Text(_due == null ? 'No due date' : 'Due ${formatDue(_due!, today)}'),
            onTap: () async {
              final r = await pickDate(context, _due, today);
              if (r != null) setState(() => _due = r.value);
            },
          ),
          SwitchListTile(
            key: const Key('assignToMe'),
            contentPadding: EdgeInsets.zero,
            value: _assignToMe,
            title: const Text('Assign to me'),
            onChanged: (v) => setState(() => _assignToMe = v),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
        ],
      ),
    );
  }
}

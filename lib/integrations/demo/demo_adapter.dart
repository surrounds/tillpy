import 'dart:math';

import '../../domain/adapters/provider_adapter.dart';
import '../../domain/entities/remote.dart';
import '../../domain/entities/tasks.dart';
import '../plane/plane_mappers.dart';

/// Local sample data for trying the app (and for App Review) without a
/// server. Edits live in memory until the app restarts.
class DemoAdapter implements ProviderAdapter {
  DemoAdapter(this.baseUrl) : _server = DemoServer.forHost(baseUrl.host);

  final Uri baseUrl;
  final DemoServer _server;

  static const workspace = 'demo';

  @override
  ProviderType get type => ProviderType.demo;

  @override
  ProviderCapabilities get capabilities => const ProviderCapabilities(
        comments: true,
        subtasks: true,
        labels: true,
        taskEditing: true,
        incrementalSync: true,
        remoteSearch: true,
      );

  @override
  Future<ConnectionProbe> probe() async => ConnectionProbe(
        baseUrl: baseUrl,
        user: RemoteUser(id: DemoServer.me.id, displayName: DemoServer.me.displayName),
        capabilities: capabilities,
        serverVersion: 'demo',
        edition: 'DEMO',
      );

  @override
  Future<RemoteWorkspace> resolveWorkspace(String slug) async =>
      RemoteWorkspace(slug: workspace, name: _server.workspaceName);

  @override
  Stream<RemotePage<RemoteProject>> projects(String workspaceSlug) async* {
    yield RemotePage(_server.projects);
  }

  @override
  Future<ProjectMeta> projectMeta(String workspaceSlug, String projectId) async => ProjectMeta(
        states: _server.states(projectId),
        labels: _server.labels(projectId),
        members: DemoServer.people,
      );

  @override
  Stream<RemotePage<RemoteTask>> tasksChangedSince(String workspaceSlug, String projectId, DateTime? since) async* {
    yield RemotePage(_server.tasks
        .where((t) => t.projectId == projectId && (since == null || t.updatedAt.isAfter(since)))
        .toList());
  }

  @override
  Stream<RemotePage<RemoteTask>> taskSweep(String workspaceSlug, String projectId) async* {
    yield RemotePage(_server.tasks.where((t) => t.projectId == projectId).toList());
  }

  @override
  Future<RemoteTask> task(String workspaceSlug, String projectId, String taskId) async => _server.task(taskId);

  @override
  Future<List<RemoteComment>> comments(String workspaceSlug, String projectId, String taskId) async =>
      _server.comments.where((c) => c.taskId == taskId).toList();

  @override
  Future<RemoteTask> createTask(String workspaceSlug, CreateTaskInput input) async => _server.create(input);

  @override
  Future<RemoteTask> updateTask(String workspaceSlug, String projectId, String taskId, TaskPatch patch) async =>
      _server.update(taskId, patch);

  @override
  Future<RemoteComment> addComment(String workspaceSlug, String projectId, String taskId, String text) async =>
      _server.addComment(taskId, text);

  @override
  Future<List<RemoteTaskRef>> searchTasks(String workspaceSlug, String text) async {
    final q = text.toLowerCase();
    return [
      for (final t in _server.tasks)
        if (t.name.toLowerCase().contains(q))
          RemoteTaskRef(id: t.id, projectId: t.projectId, sequenceId: t.sequenceId, name: t.name),
    ];
  }

  @override
  Uri webUrlForProjectPages(String workspaceSlug, String projectId) => Uri.parse('https://tillpy.com/demo');

  @override
  Uri webUrlForProject(String workspaceSlug, String projectId) => Uri.parse('https://tillpy.com/demo');

  @override
  Uri webUrlForTask(String workspaceSlug, String projectId, String taskId, String key) =>
      Uri.parse('https://tillpy.com/demo');
}

/// One fake server per demo host. Dates are relative to the day the data is
/// built, so Overdue, Today and Upcoming are never empty.
class DemoServer {
  DemoServer._(this.host, DateTime now) {
    _build(LocalDate.fromDateTime(now), now.toUtc());
  }

  static final _servers = <String, DemoServer>{};
  static DemoServer forHost(String host) => _servers.putIfAbsent(host, () => DemoServer._(host, DateTime.now()));

  /// Hosts of the two demo connections.
  static const hosts = ['acme', 'homelab'];

  static const me = RemoteMember(id: 'u-me', displayName: 'Alex Morgan');
  static const people = [
    me,
    RemoteMember(id: 'u-sam', displayName: 'Sam Lee'),
    RemoteMember(id: 'u-priya', displayName: 'Priya Shah'),
    RemoteMember(id: 'u-jordan', displayName: 'Jordan Kim'),
  ];

  final String host;
  late final String workspaceName;
  final projects = <RemoteProject>[];
  final tasks = <RemoteTask>[];
  final comments = <RemoteComment>[];
  var _seq = <String, int>{};

  static const _stateDefs = [
    ('backlog', 'Backlog', TaskCategory.backlog, '#9AA0A6'),
    ('todo', 'Todo', TaskCategory.todo, '#6B7280'),
    ('doing', 'In Progress', TaskCategory.inProgress, '#E8A33D'),
    ('done', 'Done', TaskCategory.done, '#3E9A6A'),
    ('cancelled', 'Cancelled', TaskCategory.cancelled, '#9AA0A6'),
  ];

  List<RemoteState> states(String projectId) => [
        for (final (i, (id, name, cat, color)) in _stateDefs.indexed)
          RemoteState(
            id: '$projectId-$id',
            name: name,
            category: cat,
            rawGroup: cat.name,
            color: color,
            sequence: i.toDouble(),
            isDefault: id == 'todo',
          ),
      ];

  List<RemoteLabel> labels(String projectId) => [
        for (final (id, name, color) in const [
          ('bug', 'Bug', '#D64545'),
          ('feature', 'Feature', '#3E7BD6'),
          ('design', 'Design', '#8A5CB8'),
          ('docs', 'Docs', '#2E7D6B'),
        ])
          RemoteLabel(id: '$projectId-$id', name: name, color: color),
      ];

  void _build(LocalDate today, DateTime now) {
    final rnd = Random(host.hashCode);
    final defs = host == 'acme'
        ? [
            ('web', 'Website', 'WEB', '🌐', _webTasks),
            ('app', 'Mobile app', 'APP', '📱', _appTasks),
            ('mkt', 'Marketing', 'MKT', '📣', _marketingTasks),
          ]
        : [
            ('lab', 'Home lab', 'LAB', '🖥️', _labTasks),
            ('gdn', 'Garden', 'GDN', '🌱', _gardenTasks),
          ];
    workspaceName = host == 'acme' ? 'Acme' : 'Home';
    _seq = {};
    for (final (id, name, ident, emoji, titles) in defs) {
      final pid = '$host-$id';
      projects.add(RemoteProject(
        id: pid,
        workspaceSlug: DemoAdapter.workspace,
        name: name,
        identifier: ident,
        updatedAt: now,
        emoji: emoji,
      ));
      for (final (i, title) in titles.indexed) {
        final roll = rnd.nextInt(100);
        final state = roll < 15
            ? 'backlog'
            : roll < 55
                ? 'todo'
                : roll < 80
                    ? 'doing'
                    : roll < 96
                        ? 'done'
                        : 'cancelled';
        final dueOffset = switch (i % 6) {
          0 => -rnd.nextInt(5) - 1,
          1 => 0,
          2 => rnd.nextInt(7) + 1,
          3 => rnd.nextInt(20) + 8,
          _ => null,
        };
        final priority = TaskPriority.values[rnd.nextInt(TaskPriority.values.length)];
        final assignee = people[rnd.nextInt(people.length)].id;
        final updated = now.subtract(Duration(hours: rnd.nextInt(24 * 10)));
        final seq = _seq[pid] = (_seq[pid] ?? 0) + 1;
        tasks.add(RemoteTask(
          id: '$pid-$seq',
          projectId: pid,
          sequenceId: seq,
          name: title,
          descriptionHtml: i % 3 == 0
              ? PlaneMappers.textToHtml('Sample description for "$title".\n\n'
                  'Edit fields on this screen to see how changes look. Demo edits are kept until the app restarts.')
              : null,
          stateId: '$pid-$state',
          priority: priority,
          assigneeIds: i % 4 == 3 ? const [] : [assignee],
          labelIds: i % 5 == 0 ? ['$pid-${const ['bug', 'feature', 'design', 'docs'][rnd.nextInt(4)]}'] : const [],
          dueDate: dueOffset == null ? null : today.addDays(dueOffset),
          completedAt: state == 'done' ? updated : null,
          createdAt: updated.subtract(const Duration(days: 14)),
          updatedAt: updated,
        ));
      }
      // A few subtasks and comments so those parts of the UI have content.
      final parent = tasks.firstWhere((t) => t.projectId == pid);
      for (final title in const ['Write the checklist', 'Ask for review']) {
        final seq = _seq[pid] = _seq[pid]! + 1;
        tasks.add(RemoteTask(
          id: '$pid-$seq',
          projectId: pid,
          sequenceId: seq,
          name: title,
          stateId: '$pid-todo',
          parentId: parent.id,
          assigneeIds: const ['u-me'],
          createdAt: now,
          updatedAt: now,
        ));
      }
      comments.addAll([
        RemoteComment(
          id: '$pid-c1',
          taskId: parent.id,
          bodyHtml: '<p>I can take this one tomorrow morning.</p>',
          authorId: 'u-sam',
          createdAt: now.subtract(const Duration(hours: 20)),
          updatedAt: now.subtract(const Duration(hours: 20)),
        ),
        RemoteComment(
          id: '$pid-c2',
          taskId: parent.id,
          bodyHtml: '<p>Sounds good, thanks!</p>',
          authorId: 'u-me',
          createdAt: now.subtract(const Duration(hours: 18)),
          updatedAt: now.subtract(const Duration(hours: 18)),
        ),
      ]);
    }
  }

  RemoteTask task(String id) => tasks.firstWhere(
        (t) => t.id == id,
        orElse: () => throw const ProviderException(ProviderErrorKind.notFound, 'No such demo task'),
      );

  RemoteTask create(CreateTaskInput input) {
    final now = DateTime.now().toUtc();
    final seq = _seq[input.projectId] = (_seq[input.projectId] ?? 0) + 1;
    final t = RemoteTask(
      id: '${input.projectId}-$seq',
      projectId: input.projectId,
      sequenceId: seq,
      name: input.name.trim(),
      descriptionHtml: input.descriptionText == null || input.descriptionText!.trim().isEmpty
          ? null
          : PlaneMappers.textToHtml(input.descriptionText!),
      stateId: input.stateId ?? '${input.projectId}-todo',
      priority: input.priority,
      assigneeIds: input.assigneeIds,
      labelIds: input.labelIds,
      parentId: input.parentId,
      startDate: input.startDate,
      dueDate: input.dueDate,
      createdAt: now,
      updatedAt: now,
    );
    tasks.add(t);
    return t;
  }

  RemoteTask update(String id, TaskPatch p) {
    final old = task(id);
    final stateId = p.stateId?.value ?? old.stateId;
    final done = stateId?.endsWith('-done') ?? false;
    final t = RemoteTask(
      id: old.id,
      projectId: old.projectId,
      sequenceId: old.sequenceId,
      name: p.name?.value ?? old.name,
      descriptionHtml: old.descriptionHtml,
      stateId: stateId,
      priority: p.priority?.value ?? old.priority,
      assigneeIds: p.assigneeIds?.value ?? old.assigneeIds,
      labelIds: p.labelIds?.value ?? old.labelIds,
      parentId: p.parentId == null ? old.parentId : p.parentId!.value,
      startDate: p.startDate == null ? old.startDate : p.startDate!.value,
      dueDate: p.dueDate == null ? old.dueDate : p.dueDate!.value,
      completedAt: done ? (old.completedAt ?? DateTime.now().toUtc()) : null,
      createdAt: old.createdAt,
      updatedAt: DateTime.now().toUtc(),
      sortOrder: old.sortOrder,
    );
    tasks[tasks.indexOf(old)] = t;
    return t;
  }

  RemoteComment addComment(String taskId, String text) {
    final now = DateTime.now().toUtc();
    final c = RemoteComment(
      id: '$taskId-c${comments.length + 1}',
      taskId: taskId,
      bodyHtml: PlaneMappers.textToHtml(text),
      authorId: me.id,
      createdAt: now,
      updatedAt: now,
    );
    comments.add(c);
    return c;
  }

  static const _webTasks = [
    'Fix broken links on the pricing page',
    'Add dark mode to the docs site',
    'Compress hero images',
    'Update cookie banner text',
    'Set up uptime monitoring',
    'Write the changelog for 2.4',
    'Migrate blog to the new CMS',
    'Add search to the help center',
    'Review accessibility report',
    'Renew TLS certificate on staging',
    'Redirect old product URLs',
    'Speed up the contact form',
  ];

  static const _appTasks = [
    'Crash when opening settings offline',
    'Add haptic feedback to the timer',
    'Support Dynamic Type in lists',
    'Prepare screenshots for the store',
    'Upgrade to the latest SDK',
    'Fix push notification badge count',
    'Onboarding: skip button',
    'Localize error messages',
    'Profile the startup time',
    'Tablet layout for the inbox',
    'Remove unused analytics events',
    'Beta feedback triage',
  ];

  static const _marketingTasks = [
    'Plan the spring newsletter',
    'Record a two-minute product demo',
    'Draft the case study with Northwind',
    'Refresh social media banners',
    'Book a booth at DevDays',
    'Write launch blog post',
    'Collect testimonials',
    'Update the media kit',
    'Review ad spend for March',
    'Translate landing page',
  ];

  static const _labTasks = [
    'Replace the failing NAS drive',
    'Move backups to a second location',
    'Update the router firmware',
    'Set up a VPN for travel',
    'Label the cables in the rack',
    'Upgrade the database server',
    'Rotate API tokens',
    'Document the network layout',
    'Test restoring from backup',
    'Add a UPS for the switch',
    'Clean up old containers',
    'Set up alerts for disk space',
  ];

  static const _gardenTasks = [
    'Order tomato seeds',
    'Fix the drip irrigation leak',
    'Prune the apple tree',
    'Build a second compost bin',
    'Plant garlic',
    'Mulch the berry beds',
    'Repaint the shed door',
    'Test the soil pH',
    'Plan the summer beds',
    'Sharpen the tools',
  ];
}

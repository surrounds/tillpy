import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/calendar/calendar_screen.dart';
import '../features/connections/add_connection_screen.dart';
import '../features/connections/connection_detail_screen.dart';
import '../features/connections/connections_screen.dart';
import '../features/home/home_screen.dart';
import '../features/home/home_sections.dart';
import '../features/home/task_list_screen.dart';
import '../features/projects/project_tasks_screen.dart';
import '../features/search/search_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/projects/projects_screen.dart';
import '../features/tasks/new_task_screen.dart';
import '../features/tasks/task_detail_screen.dart';
import 'providers.dart';
import 'theme.dart';

GoRouter buildRouter() => GoRouter(
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) => _Shell(shell: shell),
          branches: [
            StatefulShellBranch(routes: [GoRoute(path: '/', builder: (_, _) => const HomeScreen())]),
            StatefulShellBranch(routes: [GoRoute(path: '/calendar', builder: (_, _) => const CalendarScreen())]),
            StatefulShellBranch(routes: [GoRoute(path: '/projects', builder: (_, _) => const ProjectsScreen())]),
          ],
        ),
        GoRoute(
          path: '/projects/:cid/:pid',
          builder: (_, s) => ProjectTasksScreen(connectionId: s.pathParameters['cid']!, projectId: s.pathParameters['pid']!),
        ),
        GoRoute(path: '/search', builder: (_, _) => const SearchScreen()),
        GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
        GoRoute(
          path: '/list/:kind',
          builder: (_, s) => TaskListScreen(kind: TaskListKind.fromName(s.pathParameters['kind']) ?? TaskListKind.allOpen),
        ),
        GoRoute(
          path: '/tasks/new',
          builder: (_, s) => NewTaskScreen(
            connectionId: s.uri.queryParameters['cid'],
            projectId: s.uri.queryParameters['pid'],
          ),
        ),
        GoRoute(
          path: '/tasks/:cid/:tid',
          builder: (_, s) => TaskDetailScreen(connectionId: s.pathParameters['cid']!, taskId: s.pathParameters['tid']!),
        ),
        GoRoute(
          path: '/connections',
          builder: (_, _) => const ConnectionsScreen(),
          routes: [
            GoRoute(path: 'add', builder: (_, _) => const AddConnectionScreen()),
            GoRoute(path: ':cid', builder: (_, s) => ConnectionDetailScreen(connectionId: s.pathParameters['cid']!)),
          ],
        ),
      ],
    );

class App extends ConsumerStatefulWidget {
  const App({super.key});

  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> with WidgetsBindingObserver {
  final _router = buildRouter();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _sync();
      _startReminders();
    });
  }

  Future<void> _startReminders() async {
    final port = ref.read(notificationPortProvider);
    try {
      await port.init(_openPayload);
      final launch = await port.launchPayload();
      if (launch != null) _openPayload(launch);
    } catch (e) {
      // Without the plugin (tests, unsupported platform) the app still works.
      debugPrint('Notifications unavailable: ${e.runtimeType}');
    }
    ref.read(reminderServiceProvider).start();
  }

  /// `task:<connectionId>/<taskId>` opens the task; a digest opens home.
  void _openPayload(String payload) {
    if (payload.startsWith('task:')) {
      _router.push('/tasks/${payload.substring(5)}');
    } else {
      _router.go('/');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _router.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _sync();
  }

  void _sync() => ref.read(projectSyncProvider).syncAll();

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Tillpy',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      routerConfig: _router,
    );
  }
}

class _Shell extends StatelessWidget {
  const _Shell({required this.shell});
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: shell,
      bottomNavigationBar: NavigationBar(
        selectedIndex: shell.currentIndex,
        onDestinationSelected: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
        destinations: const [
          NavigationDestination(
            key: Key('navHome'),
            icon: Icon(Icons.wb_sunny_outlined),
            selectedIcon: Icon(Icons.wb_sunny),
            label: 'Home',
          ),
          NavigationDestination(
            key: Key('navCalendar'),
            icon: Icon(Icons.calendar_month_outlined),
            selectedIcon: Icon(Icons.calendar_month),
            label: 'Calendar',
          ),
          NavigationDestination(
            key: Key('navProjects'),
            icon: Icon(Icons.folder_outlined),
            selectedIcon: Icon(Icons.folder),
            label: 'Projects',
          ),
        ],
      ),
    );
  }
}

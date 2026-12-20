import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../domain/adapters/provider_adapter.dart';
import '../../domain/entities/tasks.dart';
import '../connections/error_text.dart';
import '../tasks/task_widgets.dart';
import 'search_repository.dart';

/// Searches the local cache as you type; the server on request.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _query = TextEditingController();
  Timer? _debounce;
  SearchResults _results = const SearchResults();
  List<RemoteHit>? _remote;
  bool _searchingRemote = false;
  int _generation = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), () => _run(text));
  }

  Future<void> _run(String text) async {
    final gen = ++_generation;
    final results = await ref.read(searchRepositoryProvider).search(text);
    if (!mounted || gen != _generation) return;
    setState(() {
      _results = results;
      _remote = null;
    });
  }

  Future<void> _searchServer() async {
    setState(() => _searchingRemote = true);
    final repo = ref.read(searchRepositoryProvider);
    final hits = await repo.searchServers(_query.text);
    if (!mounted) return;
    final local = {for (final t in _results.tasks) '${t.connectionId}/${t.id}', if (_results.keyMatch case final k?) '${k.connectionId}/${k.id}'};
    setState(() {
      _remote = hits.where((h) => !local.contains('${h.connection.id}/${h.taskId}')).toList();
      _searchingRemote = false;
    });
  }

  Future<void> _openRemote(RemoteHit hit) async {
    try {
      await ref.read(searchRepositoryProvider).fetch(hit);
      if (mounted) context.push('/tasks/${hit.connection.id}/${hit.taskId}');
    } on ProviderException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e.kind == ProviderErrorKind.notFound
            ? 'This task no longer exists on the server.'
            : describeProviderError(e.kind)),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final today = LocalDate.fromDateTime(ref.watch(clockProvider)());
    final text = _query.text.trim();
    final onBar = Theme.of(context).appBarTheme.foregroundColor;
    final r = _results;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          key: const Key('searchField'),
          controller: _query,
          autofocus: true,
          textInputAction: TextInputAction.search,
          style: TextStyle(color: onBar),
          cursorColor: onBar,
          decoration: InputDecoration(
            hintText: 'Search tasks, comments, projects or WEB-42',
            hintStyle: TextStyle(color: onBar?.withValues(alpha: 0.6)),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
          ),
          onChanged: _onChanged,
          onSubmitted: _run,
        ),
      ),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          if (r.keyMatch case final k?) ...[
            const SectionHeader('Task'),
            TaskTile(item: k, today: today),
          ],
          if (r.tasks.isNotEmpty) ...[
            SectionHeader('Tasks', count: r.tasks.length),
            for (final t in r.tasks) TaskTile(item: t, today: today),
          ],
          if (r.projects.isNotEmpty) ...[
            SectionHeader('Projects', count: r.projects.length),
            for (final (c, p) in r.projects)
              ListTile(
                leading: p.emoji == null ? const Icon(Icons.folder_outlined) : Text(p.emoji!, style: const TextStyle(fontSize: 20)),
                title: Text(p.name),
                subtitle: Text('${p.identifier} · ${c.name}'),
                onTap: () => context.push('/projects/${c.id}/${p.externalId}'),
              ),
          ],
          if (text.length >= 2 && r.isEmpty && _remote == null)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 24, 16, 8),
              child: Text('Nothing in the tasks on this device.'),
            ),
          if (text.length >= 2 && _remote == null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: OutlinedButton.icon(
                key: const Key('searchServer'),
                onPressed: _searchingRemote ? null : _searchServer,
                icon: _searchingRemote
                    ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.cloud_outlined),
                label: const Text('Search on the server'),
              ),
            ),
          if (_remote case final hits?) ...[
            SectionHeader('On the server', count: hits.length),
            if (hits.isEmpty)
              const Padding(padding: EdgeInsets.all(16), child: Text('No other tasks found on the server.')),
            for (final h in hits)
              ListTile(
                key: Key('remote-${h.taskId}'),
                leading: const Icon(Icons.cloud_download_outlined),
                title: Text(h.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text('${h.key} · ${h.project.name}'),
                onTap: () => _openRemote(h),
              ),
          ],
          if (text.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: EmptyState(
                icon: Icons.search,
                title: 'Search your tasks',
                body: 'Searches titles, descriptions and comments on this device, even offline. '
                    'Type a key like WEB-42 to jump to a task.',
              ),
            ),
        ],
      ),
    );
  }
}

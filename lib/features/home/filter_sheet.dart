import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/database/app_database.dart';
import 'home_sections.dart';

/// Choose which connections, workspaces and projects home and task lists show.
Future<void> showProjectFilter(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const SizedBox(width: double.infinity, child: _FilterSheet()),
  );
}

class _FilterSheet extends ConsumerWidget {
  const _FilterSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projects = ref.watch(projectsProvider).value ?? const <(Connection, Project)>[];
    final all = {for (final (c, p) in projects) projectKey(c.id, p.externalId)};
    final chosen = ref.watch(homeFilterProvider) ?? all;

    void set(Set<String> keys) =>
        ref.read(homeFilterProvider.notifier).set(keys.containsAll(all) ? null : keys);

    Widget group({required Key key, required String title, String? subtitle, required Set<String> keys, Widget? leading}) {
      final on = keys.where(chosen.contains).length;
      return CheckboxListTile(
        key: key,
        tristate: true,
        value: on == keys.length ? true : (on == 0 ? false : null),
        secondary: leading,
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: subtitle == null ? null : Text(subtitle),
        onChanged: (_) => set(on == keys.length ? (chosen.difference(keys)) : chosen.union(keys)),
      );
    }

    final rows = <Widget>[];
    final byConnection = <Connection, List<Project>>{};
    for (final (c, p) in projects) {
      (byConnection[c] ??= []).add(p);
    }
    for (final MapEntry(key: c, value: ps) in byConnection.entries) {
      rows.add(group(
        key: Key('filter-c-${c.id}'),
        title: c.name,
        keys: {for (final p in ps) projectKey(c.id, p.externalId)},
        leading: CircleAvatar(radius: 7, backgroundColor: Color(c.color)),
      ));
      final workspaces = ps.map((p) => p.workspaceSlug).toSet();
      for (final ws in workspaces) {
        final inWs = ps.where((p) => p.workspaceSlug == ws).toList();
        if (workspaces.length > 1) {
          rows.add(Padding(
            padding: const EdgeInsets.only(left: 24),
            child: group(
              key: Key('filter-w-${c.id}-$ws'),
              title: ws,
              subtitle: 'Workspace',
              keys: {for (final p in inWs) projectKey(c.id, p.externalId)},
            ),
          ));
        }
        for (final p in inWs) {
          final k = projectKey(c.id, p.externalId);
          rows.add(Padding(
            padding: EdgeInsets.only(left: workspaces.length > 1 ? 48 : 24),
            child: CheckboxListTile(
              key: Key('filter-p-${p.externalId}'),
              value: chosen.contains(k),
              title: Text(p.name),
              subtitle: Text(p.identifier),
              onChanged: (v) => set(v == true ? {...chosen, k} : ({...chosen}..remove(k))),
            ),
          ));
        }
      }
    }

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
              child: Row(
                children: [
                  Expanded(child: Text('Show projects', style: Theme.of(context).textTheme.titleMedium)),
                  TextButton(
                    key: const Key('filterAll'),
                    onPressed: () => ref.read(homeFilterProvider.notifier).set(null),
                    child: const Text('Show all'),
                  ),
                  FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
                ],
              ),
            ),
            Flexible(child: ListView(shrinkWrap: true, children: rows)),
          ],
        ),
      ),
    );
  }
}

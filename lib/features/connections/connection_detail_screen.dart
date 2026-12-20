import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/database/app_database.dart';
import '../../core/network/server_address.dart';
import '../../domain/adapters/provider_adapter.dart';
import '../../domain/entities/remote.dart';
import 'error_text.dart';

final _workspacesProvider = StreamProvider.family<List<Workspace>, String>((ref, connectionId) {
  final db = ref.watch(databaseProvider);
  return (db.select(db.workspaces)
        ..where((w) => w.connectionId.equals(connectionId))
        ..orderBy([(w) => OrderingTerm.asc(w.slug)]))
      .watch();
});

/// Name, color, pause, token and workspaces of one connection.
class ConnectionDetailScreen extends ConsumerStatefulWidget {
  const ConnectionDetailScreen({super.key, required this.connectionId});
  final String connectionId;

  @override
  ConsumerState<ConnectionDetailScreen> createState() => _ConnectionDetailScreenState();
}

class _ConnectionDetailScreenState extends ConsumerState<ConnectionDetailScreen> {
  bool _busy = false;

  void _snack(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    setState(() => _busy = true);
    try {
      await action();
      if (done != null && mounted) _snack(done);
    } on ProviderException catch (e) {
      if (mounted) _snack(describeProviderError(e.kind));
    } on StateError catch (e) {
      if (mounted) {
        _snack(e.message.contains('another user')
            ? 'This token belongs to another user. Add it as a new connection instead.'
            : 'A connection needs at least one workspace. Remove the connection instead.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _ask(String title, {String? hint, bool secret = false, String initial = ''}) {
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: const Key('askField'),
          controller: controller,
          autofocus: true,
          obscureText: secret,
          autocorrect: !secret,
          enableSuggestions: !secret,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            key: const Key('askSave'),
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final connection = ref
        .watch(connectionsProvider)
        .value
        ?.where((c) => c.id == widget.connectionId)
        .firstOrNull;
    if (connection == null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: Text('This connection was removed.')));
    }
    final repo = ref.read(connectionRepositoryProvider);
    final workspaces = ref.watch(_workspacesProvider(connection.id)).value ?? const <Workspace>[];
    final isDemo = connection.providerType == ProviderType.demo.id;
    final secondary = TillpyColors.of(context).textSecondary;

    return Scaffold(
      appBar: AppBar(
        title: Text(connection.name),
        bottom: _busy
            ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2))
            : null,
      ),
      body: ListView(
        children: [
          ListTile(
            key: const Key('renameConnection'),
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Name'),
            subtitle: Text(connection.name),
            onTap: () async {
              final name = await _ask('Connection name', initial: connection.name);
              if (name != null && name.isNotEmpty) await repo.rename(connection.id, name);
            },
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Wrap(
              spacing: 10,
              children: [
                for (final color in AppTheme.connectionColors)
                  InkWell(
                    key: Key('connColor-$color'),
                    customBorder: const CircleBorder(),
                    onTap: () => repo.setColor(connection.id, color),
                    child: CircleAvatar(
                      radius: 16,
                      backgroundColor: Color(color),
                      child: color == connection.color ? const Icon(Icons.check, size: 18, color: Colors.white) : null,
                    ),
                  ),
              ],
            ),
          ),
          SwitchListTile(
            key: const Key('connectionEnabled'),
            secondary: const Icon(Icons.sync),
            title: const Text('Sync this connection'),
            subtitle: const Text('When off, its tasks are hidden and nothing is fetched. The cache stays.'),
            value: connection.enabled,
            onChanged: (v) async {
              await repo.setEnabled(connection.id, v);
              if (v) await ref.read(projectSyncProvider).syncConnection(connection.copyWith(enabled: true));
            },
          ),
          const Divider(),
          ListTile(
            title: Text('Workspaces', style: TextStyle(color: secondary, fontWeight: FontWeight.w600)),
          ),
          for (final w in workspaces)
            ListTile(
              key: Key('workspace-${w.slug}'),
              leading: const Icon(Icons.workspaces_outline),
              title: Text(w.slug),
              trailing: workspaces.length > 1
                  ? IconButton(
                      tooltip: 'Remove workspace',
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () => _run(() => repo.removeWorkspace(connection.id, w.slug), done: 'Workspace removed'),
                    )
                  : null,
            ),
          if (!isDemo)
            ListTile(
              key: const Key('addWorkspace'),
              leading: const Icon(Icons.add),
              title: const Text('Add workspace'),
              subtitle: const Text('Same server and token. Paste its link or type the slug.'),
              onTap: _busy
                  ? null
                  : () async {
                      final input = await _ask('Add workspace', hint: 'acme or a link to any page in it');
                      if (input == null || input.isEmpty) return;
                      final slug = input.contains('/') ? ServerAddress.parse(input)?.workspaceSlug : input;
                      if (slug == null) {
                        _snack('Could not find a workspace in that link.');
                        return;
                      }
                      await _run(() async {
                        await repo.addWorkspace(connection, slug);
                        await ref.read(projectSyncProvider).syncConnection(connection);
                      }, done: 'Workspace added');
                    },
            ),
          const Divider(),
          if (!isDemo)
            ListTile(
              key: const Key('replaceToken'),
              leading: const Icon(Icons.key_outlined),
              title: const Text('Replace token'),
              subtitle: const Text('Use when the old token was revoked or expired.'),
              onTap: _busy
                  ? null
                  : () async {
                      final token = await _ask('New personal access token', secret: true);
                      if (token == null || token.isEmpty) return;
                      await _run(() async {
                        await repo.replaceToken(connection, token);
                        await ref.read(projectSyncProvider).syncConnection(connection);
                      }, done: 'Token replaced');
                    },
            ),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text(isDemo ? 'Demo data' : Uri.parse(connection.baseUrl).authority),
            subtitle: Text([
              'Signed in as ${connection.remoteUserName}',
              if (connection.serverVersion != null && !isDemo) 'Plane ${connection.serverVersion}',
            ].join(' · ')),
          ),
          ListTile(
            key: const Key('removeConnection'),
            leading: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.error),
            title: Text('Remove connection', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text('Remove ${connection.name}?'),
                  content: const Text('The token and everything cached from this server will be deleted from '
                      'this device. Nothing changes on the server.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                    FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
                  ],
                ),
              );
              if (ok == true) {
                await repo.remove(connection.id);
                if (context.mounted) context.pop();
              }
            },
          ),
        ],
      ),
    );
  }
}

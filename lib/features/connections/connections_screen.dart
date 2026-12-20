import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../core/database/app_database.dart';

class ConnectionsScreen extends ConsumerWidget {
  const ConnectionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connections = ref.watch(connectionsProvider).value ?? const <Connection>[];
    return Scaffold(
      appBar: AppBar(title: const Text('Connections')),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('addConnection'),
        onPressed: () => context.push('/connections/add'),
        icon: const Icon(Icons.add),
        label: const Text('Add'),
      ),
      body: ListView(
        children: [
          for (final c in connections)
            ListTile(
              leading: CircleAvatar(backgroundColor: Color(c.color), radius: 8),
              title: Text(c.name),
              subtitle: Text('${Uri.parse(c.baseUrl).authority} · ${c.remoteUserName}'
                  '${c.serverVersion != null ? ' · Plane ${c.serverVersion}' : ''}'),
              trailing: IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _confirmRemove(context, ref, c),
              ),
            ),
          if (connections.isNotEmpty) const Divider(),
          if (connections.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.delete_forever_outlined),
              title: const Text('Delete all local data'),
              subtitle: const Text('Removes every connection, token and cached item from this device.'),
              onTap: () => _confirmRemoveAll(context, ref),
            ),
        ],
      ),
    );
  }

  Future<void> _confirmRemove(BuildContext context, WidgetRef ref, Connection c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${c.name}?'),
        content: const Text('The token and everything cached from this server will be deleted from this device. '
            'Nothing changes on the server.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok == true) await ref.read(connectionRepositoryProvider).remove(c.id);
  }

  Future<void> _confirmRemoveAll(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete all local data?'),
        content: const Text('All connections, tokens and cached data will be removed from this device.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) await ref.read(connectionRepositoryProvider).removeAll();
  }
}

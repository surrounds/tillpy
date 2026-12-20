import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/network/server_address.dart';
import '../../domain/adapters/provider_adapter.dart';
import '../../domain/entities/remote.dart';
import 'connection_repository.dart';
import 'error_text.dart';

class AddConnectionScreen extends ConsumerStatefulWidget {
  const AddConnectionScreen({super.key});

  @override
  ConsumerState<AddConnectionScreen> createState() => _AddConnectionScreenState();
}

class _AddConnectionScreenState extends ConsumerState<AddConnectionScreen> {
  final _address = TextEditingController();
  final _workspace = TextEditingController();
  final _token = TextEditingController();
  final _name = TextEditingController();

  ServerAddress? _parsed;
  bool _workspaceTouched = false;
  bool _nameTouched = false;
  bool _allowHttp = false;
  bool _tokenVisible = false;
  bool _busy = false;
  ConnectionCheck? _check;
  String? _error;
  int _color = AppTheme.connectionColors.first;

  @override
  void initState() {
    super.initState();
    _address.addListener(_onAddressChanged);
    _workspace.addListener(_onWorkspaceChanged);
    for (final c in [_address, _workspace, _token]) {
      c.addListener(_invalidateCheck);
    }
  }

  @override
  void dispose() {
    for (final c in [_address, _workspace, _token, _name]) {
      c.dispose();
    }
    super.dispose();
  }

  void _onAddressChanged() {
    final parsed = ServerAddress.parse(_address.text);
    setState(() => _parsed = parsed);
    final slug = parsed?.workspaceSlug;
    if (slug != null && !_workspaceTouched && _workspace.text != slug) {
      _workspace.text = slug;
    }
  }

  void _onWorkspaceChanged() {
    if (!_nameTouched) _name.text = _workspace.text.trim();
  }

  /// Any edit to address, workspace or token voids an earlier check and may
  /// enable or disable the Check button, so always rebuild.
  void _invalidateCheck() {
    setState(() {
      _check = null;
      _error = null;
    });
  }

  bool get _canCheck =>
      !_busy &&
      _parsed != null &&
      _workspace.text.trim().isNotEmpty &&
      _token.text.trim().isNotEmpty &&
      (!_parsed!.isInsecure || _allowHttp);

  Future<void> _runCheck() async {
    final address = _parsed!;
    setState(() {
      _busy = true;
      _error = null;
      _check = null;
    });
    try {
      final check = await ref.read(connectionRepositoryProvider).check(
            type: ProviderType.plane,
            address: address,
            token: _token.text,
            workspaceSlug: _workspace.text,
          );
      if (mounted) setState(() => _check = check);
    } on ProviderException catch (e) {
      if (mounted) {
        setState(() => _error = describeProviderError(e.kind,
            insecure: address.isInsecure, privateNetwork: address.isPrivateNetwork));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final check = _check!;
    setState(() => _busy = true);
    try {
      final repo = ref.read(connectionRepositoryProvider);
      final id = await repo.add(
        type: ProviderType.plane,
        name: _name.text.trim().isEmpty ? check.workspace.slug : _name.text,
        color: _color,
        token: _token.text,
        check: check,
      );
      final connection = (await repo.all()).firstWhere((c) => c.id == id);
      // Fire and forget: the projects list shows progress from the database.
      ref.read(projectSyncProvider).syncConnection(connection);
      if (mounted) context.pop();
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save the connection.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final parsed = _parsed;
    return Scaffold(
      appBar: AppBar(title: const Text('Connect Plane')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Paste the address of your Plane server, or a link to any page in your workspace.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('address'),
              controller: _address,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Server address',
                hintText: 'https://plane.example.com',
                errorText: _address.text.isNotEmpty && parsed == null ? 'Not a valid address' : null,
              ),
            ),
            if (parsed != null && parsed.isInsecure) ...[
              const SizedBox(height: 8),
              Card(
                color: theme.colorScheme.errorContainer,
                child: SwitchListTile(
                  key: const Key('allowHttp'),
                  value: _allowHttp,
                  onChanged: (v) => setState(() {
                    _allowHttp = v;
                    _invalidateCheck();
                  }),
                  title: const Text('Allow unencrypted http'),
                  subtitle: Text(parsed.isPrivateNetwork
                      ? 'Your token and data will travel without encryption inside your local network.'
                      : 'Your token and data will travel without encryption over the internet. Use https if you can.'),
                ),
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              key: const Key('workspace'),
              controller: _workspace,
              autocorrect: false,
              onChanged: (_) => _workspaceTouched = true,
              decoration: const InputDecoration(
                labelText: 'Workspace slug',
                hintText: 'acme',
                helperText: 'The part of the address after the server, e.g. plane.example.com/acme',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('token'),
              controller: _token,
              obscureText: !_tokenVisible,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Personal access token',
                helperText: 'In Plane: Profile settings → Personal access tokens',
                suffixIcon: IconButton(
                  tooltip: _tokenVisible ? 'Hide token' : 'Show token',
                  icon: Icon(_tokenVisible ? Icons.visibility_off : Icons.visibility),
                  onPressed: () => setState(() => _tokenVisible = !_tokenVisible),
                ),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('name'),
              controller: _name,
              onChanged: (_) => _nameTouched = true,
              decoration: const InputDecoration(labelText: 'Connection name'),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                for (final c in AppTheme.connectionColors)
                  ChoiceChip(
                    label: const SizedBox.shrink(),
                    avatar: CircleAvatar(backgroundColor: Color(c), radius: 10),
                    labelPadding: EdgeInsets.zero,
                    selected: _color == c,
                    onSelected: (_) => setState(() => _color = c),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            if (_error != null)
              Card(
                key: const Key('checkError'),
                color: theme.colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(_error!, style: TextStyle(color: theme.colorScheme.onErrorContainer)),
                ),
              ),
            if (_check != null) _CheckResult(check: _check!),
            const SizedBox(height: 12),
            if (_check == null)
              FilledButton.icon(
                key: const Key('checkButton'),
                onPressed: _canCheck ? _runCheck : null,
                icon: _busy
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.wifi_tethering),
                label: const Text('Check connection'),
              )
            else
              FilledButton.icon(
                key: const Key('saveButton'),
                onPressed: _busy ? null : _save,
                icon: const Icon(Icons.check),
                label: const Text('Save connection'),
              ),
          ],
        ),
      ),
    );
  }
}

class _CheckResult extends StatelessWidget {
  const _CheckResult({required this.check});
  final ConnectionCheck check;

  @override
  Widget build(BuildContext context) {
    final probe = check.probe;
    final edition = switch (probe.edition) {
      'PLANE_COMMUNITY' => 'Community Edition',
      null => null,
      final other => other,
    };
    return Card(
      key: const Key('checkResult'),
      child: ListTile(
        leading: const Icon(Icons.check_circle, color: Colors.green),
        title: Text('Signed in as ${probe.user.displayName}'),
        subtitle: Text([
          'Workspace ${check.workspace.slug}',
          if (probe.serverVersion != null) 'Plane ${probe.serverVersion}',
          ?edition,
        ].join(' · ')),
      ),
    );
  }
}

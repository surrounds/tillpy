import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../reminders/reminder_planner.dart';

String formatMinutes(BuildContext context, int minutes) =>
    MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
        alwaysUse24HourFormat: MediaQuery.of(context).alwaysUse24HourFormat);

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(reminderSettingsProvider).value ?? const ReminderSettings();
    final secondary = TillpyColors.of(context).textSecondary;

    Future<void> save(ReminderSettings next) async {
      final ok = await ref.read(reminderServiceProvider).saveSettings(next);
      if (!ok && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Notifications are turned off for Tillpy. Allow them in system Settings, then try again.'),
        ));
      }
    }

    Future<int?> pickTime(int minutes) async {
      final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60));
      return t == null ? null : t.hour * 60 + t.minute;
    }

    Widget header(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
          child: Text(text, style: TextStyle(color: secondary, fontWeight: FontWeight.w600)),
        );

    const dayOptions = [(0, 'On the day'), (1, '1 day before'), (3, '3 days before'), (7, '1 week before')];

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          header('Reminders'),
          SwitchListTile(
            key: const Key('remindersEnabled'),
            secondary: const Icon(Icons.notifications_outlined),
            title: const Text('Task reminders'),
            subtitle: const Text('Planned on this device from synced due dates. No server or push service involved.'),
            value: s.enabled,
            onChanged: (v) => save(s.copyWith(enabled: v)),
          ),
          if (s.enabled) ...[
            ListTile(
              key: const Key('dueTime'),
              leading: const Icon(Icons.schedule),
              title: const Text('Reminder time'),
              trailing: Text(formatMinutes(context, s.dueMinutes)),
              onTap: () async {
                final m = await pickTime(s.dueMinutes);
                if (m != null) await save(s.copyWith(dueMinutes: m));
              },
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final (days, label) in dayOptions)
                    FilterChip(
                      key: Key('before-$days'),
                      label: Text(label),
                      selected: s.daysBefore.contains(days),
                      onSelected: (on) => save(s.copyWith(
                        daysBefore: on ? {...s.daysBefore, days} : ({...s.daysBefore}..remove(days)),
                      )),
                    ),
                ],
              ),
            ),
            SegmentedButton<bool>(
              key: const Key('remindScope'),
              segments: const [
                ButtonSegment(value: false, label: Text('My tasks')),
                ButtonSegment(value: true, label: Text('All tasks')),
              ],
              selected: {s.allTasks},
              onSelectionChanged: (v) => save(s.copyWith(allTasks: v.first)),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              key: const Key('digest'),
              secondary: const Icon(Icons.wb_sunny_outlined),
              title: const Text('Morning summary'),
              subtitle: Text('Due and overdue count at ${formatMinutes(context, s.digestMinutes)}'),
              value: s.digest,
              onChanged: (v) => save(s.copyWith(digest: v)),
            ),
            if (s.digest)
              ListTile(
                leading: const SizedBox(width: 24),
                title: const Text('Summary time'),
                trailing: Text(formatMinutes(context, s.digestMinutes)),
                onTap: () async {
                  final m = await pickTime(s.digestMinutes);
                  if (m != null) await save(s.copyWith(digestMinutes: m));
                },
              ),
            SwitchListTile(
              key: const Key('quietHours'),
              secondary: const Icon(Icons.bedtime_outlined),
              title: const Text('Quiet hours'),
              subtitle: Text(
                  '${formatMinutes(context, s.quietStartMinutes)} – ${formatMinutes(context, s.quietEndMinutes)}. '
                  'Reminders wait until they end.'),
              value: s.quietHours,
              onChanged: (v) => save(s.copyWith(quietHours: v)),
            ),
            if (s.quietHours)
              Row(
                children: [
                  const SizedBox(width: 72),
                  TextButton(
                    onPressed: () async {
                      final m = await pickTime(s.quietStartMinutes);
                      if (m != null) await save(s.copyWith(quietStartMinutes: m));
                    },
                    child: Text('From ${formatMinutes(context, s.quietStartMinutes)}'),
                  ),
                  TextButton(
                    onPressed: () async {
                      final m = await pickTime(s.quietEndMinutes);
                      if (m != null) await save(s.copyWith(quietEndMinutes: m));
                    },
                    child: Text('Until ${formatMinutes(context, s.quietEndMinutes)}'),
                  ),
                ],
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(
                'Reminders follow the data synced to this device: they update after each sync, and a change made '
                'on the server reaches them once the app syncs again. Demo connections get no reminders.',
                style: TextStyle(color: secondary, fontSize: 12),
              ),
            ),
          ],
          header('Data'),
          ListTile(
            key: const Key('openConnections'),
            leading: const Icon(Icons.dns_outlined),
            title: const Text('Connections'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/connections'),
          ),
          header('About'),
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('Tillpy'),
            subtitle: Text('Open source, Apache License 2.0. Not affiliated with Plane Software, Inc.'),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../domain/adapters/provider_adapter.dart';
import '../../domain/entities/tasks.dart';
import '../connections/error_text.dart';
import '../home/home_screen.dart';
import '../tasks/pickers.dart';
import '../tasks/task_repository.dart';
import '../tasks/task_widgets.dart';
import 'calendar_logic.dart';

enum CalendarMode { month, week, list }

class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key});

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  CalendarMode _mode = CalendarMode.month;
  LocalDate? _selected;
  LocalDate? _anchor;

  Future<void> _reschedule(TaskItem item, LocalDate today) async {
    final picked = await pickDate(context, item.dueDate, today);
    if (picked == null || picked.value == item.dueDate) return;
    try {
      await ref
          .read(taskRepositoryProvider)
          .update(item, TaskPatch(dueDate: picked));
    } on ProviderException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(describeEditError(e.kind))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final today = LocalDate.fromDateTime(ref.watch(clockProvider)());
    final selected = _selected ?? today;
    final anchor = _anchor ?? today;
    final mineOnly = ref.watch(mineOnlyProvider);
    final filter = ref.watch(homeFilterProvider);
    final all = ref.watch(allTasksProvider).value ?? const <TaskItem>[];
    final include = filterOf(filter);
    final dated = all
        .where(
          (i) =>
              (!mineOnly || i.mine) &&
              (include == null || include(i)) &&
              (i.dueDate != null || i.startDate != null),
        )
        .toList();
    final index = CalendarIndex(dated);
    final firstWeekday = MaterialLocalizations.of(context)
        .firstDayOfWeekIndex; // 0 = Sunday

    Widget tile(TaskItem i) => _CalendarTaskTile(
      item: i,
      today: today,
      day: null,
      onMove: () => _reschedule(i, today),
    );

    final body = switch (_mode) {
      CalendarMode.month => ListView(
        children: [
          _MonthHeader(
            title: MaterialLocalizations.of(context)
                .formatMonthYear(anchor.toDateTime()),
            onPrev: () => setState(() => _anchor = addMonths(anchor, -1)),
            onNext: () => setState(() => _anchor = addMonths(anchor, 1)),
            onToday: () => setState(() {
              _anchor = today;
              _selected = today;
            }),
          ),
          _MonthGrid(
            month: anchor,
            firstWeekday: firstWeekday,
            today: today,
            selected: selected,
            index: index,
            onSelect: (d) => setState(() => _selected = d),
          ),
          const Divider(),
          SectionHeader(
            formatFullDate(selected),
            count: index.on(selected).length,
          ),
          if (index.on(selected).isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Nothing due this day.'),
            ),
          for (final i in index.on(selected))
            _CalendarTaskTile(
              item: i,
              today: today,
              day: selected,
              onMove: () => _reschedule(i, today),
            ),
          const SizedBox(height: 24),
        ],
      ),
      CalendarMode.week => () {
        final start = startOfWeek(anchor, firstWeekday);
        return ListView(
          children: [
            _MonthHeader(
              title:
                  '${formatFullDate(start)} – ${formatFullDate(start.addDays(6))}',
              onPrev: () => setState(() => _anchor = anchor.addDays(-7)),
              onNext: () => setState(() => _anchor = anchor.addDays(7)),
              onToday: () => setState(() => _anchor = today),
            ),
            for (var d = 0; d < 7; d++) ...[
              _DayHeader(
                day: start.addDays(d),
                today: today,
                count: index.on(start.addDays(d)).length,
              ),
              for (final i in index.on(start.addDays(d)))
                _CalendarTaskTile(
                  item: i,
                  today: today,
                  day: start.addDays(d),
                  onMove: () => _reschedule(i, today),
                ),
            ],
            const SizedBox(height: 24),
          ],
        );
      }(),
      CalendarMode.list => () {
        final groups = agenda(dated, today: today);
        if (groups.isEmpty) {
          return const EmptyState(
            icon: Icons.event_available_outlined,
            title: 'No dated tasks',
            body: 'Tasks with a start or due date show up here.',
          );
        }
        return ListView.builder(
          itemCount: groups.length,
          itemBuilder: (context, g) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(groups[g].label, count: groups[g].items.length),
              for (final i in groups[g].items) tile(i),
            ],
          ),
        );
      }(),
    };

    return Scaffold(
      appBar: AppBar(
        title: const Text('Calendar'),
        actions: [
          IconButton(
            tooltip: mineOnly ? 'Showing my tasks' : 'Showing all tasks',
            icon: Icon(mineOnly ? Icons.person_outline : Icons.group_outlined),
            onPressed: () => ref.read(mineOnlyProvider.notifier).toggle(),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: SegmentedButton<CalendarMode>(
              key: const Key('calendarMode'),
              style: SegmentedButton.styleFrom(
                foregroundColor: Theme.of(context).appBarTheme.foregroundColor,
                selectedForegroundColor: Palette.ink,
                selectedBackgroundColor: Palette.amber,
              ),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: CalendarMode.month, label: Text('Month')),
                ButtonSegment(value: CalendarMode.week, label: Text('Week')),
                ButtonSegment(value: CalendarMode.list, label: Text('List')),
              ],
              selected: {_mode},
              onSelectionChanged: (s) => setState(() => _mode = s.first),
            ),
          ),
        ),
      ),
      body: body,
    );
  }
}

class _MonthHeader extends StatelessWidget {
  const _MonthHeader({
    required this.title,
    required this.onPrev,
    required this.onNext,
    required this.onToday,
  });
  final String title;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onToday;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Row(
        children: [
          IconButton(
            key: const Key('calPrev'),
            tooltip: 'Previous',
            icon: const Icon(Icons.chevron_left),
            onPressed: onPrev,
          ),
          Expanded(
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          IconButton(
            key: const Key('calNext'),
            tooltip: 'Next',
            icon: const Icon(Icons.chevron_right),
            onPressed: onNext,
          ),
          TextButton(
            key: const Key('calToday'),
            onPressed: onToday,
            child: const Text('Today'),
          ),
        ],
      ),
    );
  }
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.firstWeekday,
    required this.today,
    required this.selected,
    required this.index,
    required this.onSelect,
  });

  final LocalDate month;
  final int firstWeekday;
  final LocalDate today;
  final LocalDate selected;
  final CalendarIndex index;
  final ValueChanged<LocalDate> onSelect;

  @override
  Widget build(BuildContext context) {
    final l = MaterialLocalizations.of(context);
    final colors = TillpyColors.of(context);
    final days = monthGrid(month, firstWeekday);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        children: [
          Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Center(
                    child: Text(
                      l.narrowWeekdays[(firstWeekday + i) % 7],
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          for (var w = 0; w < days.length ~/ 7; w++)
            Row(
              children: [
                for (final d in days.skip(w * 7).take(7))
                  Expanded(
                    child: _DayCell(
                      day: d,
                      inMonth: d.month == month.month,
                      isToday: d == today,
                      isSelected: d == selected,
                      items: index.on(d),
                      onTap: () => onSelect(d),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.inMonth,
    required this.isToday,
    required this.isSelected,
    required this.items,
    required this.onTap,
  });

  final LocalDate day;
  final bool inMonth;
  final bool isToday;
  final bool isSelected;
  final List<TaskItem> items;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = TillpyColors.of(context);
    final open = items.where((i) => !i.category.isClosed).toList();
    return Semantics(
      button: true,
      selected: isSelected,
      label: '${formatFullDate(day)}, ${items.length} ${items.length == 1 ? 'task' : 'tasks'}',
      excludeSemantics: true,
      child: InkWell(
        key: Key('day-${day.iso}'),
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          height: 52,
          margin: const EdgeInsets.all(1),
          decoration: BoxDecoration(
            color: isSelected ? Palette.amber.withValues(alpha: 0.3) : null,
            borderRadius: BorderRadius.circular(10),
            border: isToday
                ? Border.all(color: theme.colorScheme.primary, width: 1.5)
                : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '${day.day}',
                style: TextStyle(
                  color: inMonth
                      ? theme.colorScheme.onSurface
                      : colors.textSecondary.withValues(alpha: 0.5),
                  fontWeight: isToday ? FontWeight.w700 : FontWeight.w400,
                ),
              ),
              const SizedBox(height: 4),
              // Fixed height, so day numbers line up with and without dots.
              SizedBox(
                height: 8,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final i in open.take(3))
                      Container(
                        width: 6,
                        height: 6,
                        margin: const EdgeInsets.symmetric(horizontal: 1),
                        decoration: BoxDecoration(
                          color: projectColor(i),
                          shape: BoxShape.circle,
                        ),
                      ),
                    if (open.length > 3)
                      Text(
                        '+',
                        style: TextStyle(
                          fontSize: 10,
                          height: 0.8,
                          color: colors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({
    required this.day,
    required this.today,
    required this.count,
  });
  final LocalDate day;
  final LocalDate today;
  final int count;

  @override
  Widget build(BuildContext context) {
    final label = day == today
        ? 'Today · ${formatFullDate(day)}'
        : formatFullDate(day);
    return SectionHeader(label, count: count);
  }
}

/// Task row with the project color and a button to move the due date.
class _CalendarTaskTile extends StatelessWidget {
  const _CalendarTaskTile({
    required this.item,
    required this.today,
    required this.day,
    required this.onMove,
  });
  final TaskItem item;
  final LocalDate today;

  /// The day this row is shown under, to label multi-day tasks.
  final LocalDate? day;
  final VoidCallback onMove;

  @override
  Widget build(BuildContext context) {
    final span = spanLabel(item, day);
    return Row(
      children: [
        Container(
          width: 4,
          height: 40,
          margin: const EdgeInsets.only(left: 8),
          color: projectColor(item),
        ),
        // The calendar already places the task on its date.
        Expanded(
          child: TaskTile(item: item, today: today, showDue: day == null),
        ),
        if (span != null)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Text(
              span,
              style: TextStyle(
                fontSize: 12,
                color: TillpyColors.of(context).textSecondary,
              ),
            ),
          ),
        IconButton(
          key: Key('move-${item.id}'),
          tooltip: 'Change due date',
          icon: const Icon(Icons.edit_calendar_outlined, size: 20),
          onPressed: onMove,
        ),
      ],
    );
  }
}

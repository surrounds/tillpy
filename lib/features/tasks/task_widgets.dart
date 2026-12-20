import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../domain/entities/tasks.dart';
import 'task_repository.dart';

Color? parseHexColor(String? hex) {
  if (hex == null || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(hex)) return null;
  return Color(int.parse(hex.substring(1), radix: 16) | 0xFF000000);
}

Color priorityColor(TaskPriority p) => switch (p) {
      TaskPriority.urgent => Palette.urgent,
      TaskPriority.high => Palette.high,
      TaskPriority.medium => Palette.medium,
      TaskPriority.low => Palette.low,
      TaskPriority.none => Palette.none,
    };

String priorityLabel(TaskPriority p) => switch (p) {
      TaskPriority.urgent => 'Urgent',
      TaskPriority.high => 'High',
      TaskPriority.medium => 'Medium',
      TaskPriority.low => 'Low',
      TaskPriority.none => 'No priority',
    };

String categoryLabel(TaskCategory c) => switch (c) {
      TaskCategory.backlog => 'Backlog',
      TaskCategory.todo => 'To do',
      TaskCategory.inProgress => 'In progress',
      TaskCategory.done => 'Done',
      TaskCategory.cancelled => 'Cancelled',
    };

IconData categoryIcon(TaskCategory c) => switch (c) {
      TaskCategory.backlog => Icons.radio_button_unchecked,
      TaskCategory.todo => Icons.circle_outlined,
      TaskCategory.inProgress => Icons.timelapse,
      TaskCategory.done => Icons.check_circle,
      TaskCategory.cancelled => Icons.cancel_outlined,
    };

/// Status icon in the provider's state color, with a category fallback.
class CategoryIcon extends StatelessWidget {
  const CategoryIcon({super.key, required this.category, this.color, this.size = 20, this.announce = true});
  final TaskCategory category;
  final String? color;
  final double size;

  /// False where the status name is already written next to the icon, so
  /// screen readers do not say it twice.
  final bool announce;

  @override
  Widget build(BuildContext context) {
    final fallback = switch (category) {
      TaskCategory.done => Palette.done,
      TaskCategory.inProgress => Palette.amber,
      _ => TillpyColors.of(context).textSecondary,
    };
    final icon = Icon(categoryIcon(category), size: size, color: parseHexColor(color) ?? fallback,
        semanticLabel: announce ? categoryLabel(category) : null);
    return announce ? icon : ExcludeSemantics(child: icon);
  }
}

class PriorityDot extends StatelessWidget {
  const PriorityDot(this.priority, {super.key, this.size = 8, this.announce = true});
  final TaskPriority priority;
  final double size;
  final bool announce;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: announce ? priorityLabel(priority) : null,
      excludeSemantics: !announce,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: priorityColor(priority), shape: BoxShape.circle),
      ),
    );
  }
}

String formatDue(LocalDate due, LocalDate today) {
  final diff = due.toDateTime().difference(today.toDateTime()).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Tomorrow';
  if (diff == -1) return 'Yesterday';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  if (diff > 1 && diff < 7) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return days[due.toDateTime().weekday - 1];
  }
  final sameYear = due.year == today.year;
  return '${months[due.month - 1]} ${due.day}${sameYear ? '' : ', ${due.year}'}';
}

String formatFullDate(LocalDate d) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return '${days[d.toDateTime().weekday - 1]}, ${months[d.month - 1]} ${d.day}, ${d.year}';
}

class DueChip extends StatelessWidget {
  const DueChip({super.key, required this.due, required this.today, this.closed = false});
  final LocalDate due;
  final LocalDate today;
  final bool closed;

  @override
  Widget build(BuildContext context) {
    final c = TillpyColors.of(context);
    final cmp = due.compareTo(today);
    final (bg, fg) = closed
        ? (c.neutralBg, c.neutralFg)
        : cmp < 0
            ? (c.overdueBg, c.overdueFg)
            : cmp == 0
                ? (c.todayBg, c.todayFg)
                : (c.neutralBg, c.neutralFg);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(formatDue(due, today), style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w500)),
    );
  }
}

class TaskTile extends StatelessWidget {
  const TaskTile({super.key, required this.item, required this.today, this.showProject = true, this.showDue = true});
  final TaskItem item;
  final LocalDate today;
  final bool showProject;
  final bool showDue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final closed = item.category.isClosed;
    final secondary = TillpyColors.of(context).textSecondary;
    return ListTile(
      key: Key('task-${item.id}'),
      onTap: () => context.push('/tasks/${item.connectionId}/${item.id}'),
      leading: CategoryIcon(category: item.category, color: item.state?.color),
      minLeadingWidth: 20,
      title: Text(
        item.task.name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: closed
            ? theme.textTheme.bodyLarge?.copyWith(color: secondary, decoration: TextDecoration.lineThrough)
            : theme.textTheme.bodyLarge,
      ),
      // One text with the dot inline: it always ellipsizes instead of
      // overflowing in narrow places such as the calendar.
      subtitle: Text.rich(
        TextSpan(children: [
          if (item.priority != TaskPriority.none) ...[
            WidgetSpan(alignment: PlaceholderAlignment.middle, child: PriorityDot(item.priority)),
            const TextSpan(text: '  '),
          ],
          TextSpan(text: showProject ? '${item.key} · ${item.project.name}' : item.key),
        ]),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(color: secondary),
      ),
      trailing: item.dueDate == null || !showDue ? null : DueChip(due: item.dueDate!, today: today, closed: closed),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.count});
  final String title;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Row(
        children: [
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 8),
            Text('$count', style: theme.textTheme.titleSmall?.copyWith(color: TillpyColors.of(context).textSecondary)),
          ],
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.body, this.action});
  final IconData icon;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: TillpyColors.of(context).textSecondary),
            const SizedBox(height: 16),
            Text(title, style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(body, textAlign: TextAlign.center, style: TextStyle(color: TillpyColors.of(context).textSecondary)),
            if (action != null) ...[const SizedBox(height: 24), action!],
          ],
        ),
      ),
    );
  }
}

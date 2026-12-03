import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/api/dto/slot_dto.dart';
import '../../../core/api/dto/task_dto.dart';
import '../../../core/utils/time_utils.dart';
import '../../../shared/theme/category_palette.dart';
import '../../../shared/widgets/glass_panel.dart';

/// "Today", "Tomorrow", or "Wed 2 Dec".
String agendaDayLabel(DateTime day, DateTime now) {
  if (isSameDate(day, now)) return 'Today';
  if (isSameDate(day, now.add(const Duration(days: 1)))) return 'Tomorrow';
  return DateFormat('EEE d MMM').format(day);
}

/// [slots] grouped by day, in order. Only days with sessions.
List<(DateTime, List<ScheduledSlotDto>)> groupByDay(
  List<ScheduledSlotDto> slots,
) {
  final days = <String, (DateTime, List<ScheduledSlotDto>)>{};
  for (final s in [...slots]..sort((a, b) => a.start.compareTo(b.start))) {
    final key = DateFormat('yyyy-MM-dd').format(s.start);
    (days[key] ??= (
      DateTime(s.start.year, s.start.month, s.start.day),
      [],
    )).$2.add(s);
  }
  return days.values.toList();
}

/// The next two weeks as a list: every session ahead, grouped by day. The
/// day timeline shows one day at a time, which hid where the planner had put
/// things later in the week.
class WeekAgenda extends StatelessWidget {
  const WeekAgenda({
    super.key,
    required this.slots,
    required this.now,
    required this.isLoaded,
    required this.onSlotTap,
    required this.onDayTap,
    required this.onRefresh,
    this.waitingCount = 0,
    this.onWaitingTap,
    this.statusOf,
    this.isProposed,
  });

  /// Proposed and not kept yet.
  final bool Function(String taskId)? isProposed;

  /// Sessions still ahead (`GET /schedule/upcoming?days=14`).
  final List<ScheduledSlotDto> slots;
  final DateTime now;
  final bool isLoaded;
  final void Function(ScheduledSlotDto slot) onSlotTap;

  /// Opens that day on the day timeline.
  final void Function(DateTime day) onDayTap;
  final Future<void> Function() onRefresh;

  /// Tasks with no time yet, shown above the list.
  final int waitingCount;
  final VoidCallback? onWaitingTap;

  /// The task's current status (slots carry the one from when they were
  /// fetched).
  final TaskStatus? Function(String taskId)? statusOf;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final days = groupByDay(slots);
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        key: const ValueKey('week-agenda'),
        // The bottom clears Enzo and the stacked ⋯/✨ buttons.
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 160),
        children: [
          if (waitingCount > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: GestureDetector(
                onTap: onWaitingTap,
                child: GlassPanel(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.inbox_outlined, size: 18, color: muted),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '$waitingCount task${waitingCount == 1 ? ' is' : 's are'} '
                          'waiting for a time',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                      Icon(Icons.chevron_right, color: muted),
                    ],
                  ),
                ),
              ),
            ),
          if (!isLoaded)
            const Padding(
              padding: EdgeInsets.only(top: 48),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (days.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 48),
              child: Center(
                child: Text(
                  'Nothing planned for the next two weeks.',
                  style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                ),
              ),
            ),
          for (final (day, daySlots) in days) ...[
            InkWell(
              onTap: () => onDayTap(day),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
                child: Row(
                  children: [
                    Text(
                      agendaDayLabel(day, now),
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _total(daySlots),
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                    const Spacer(),
                    Text(
                      'Open day',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            GlassPanel(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (var i = 0; i < daySlots.length; i++) ...[
                    if (i > 0) const Divider(height: 1, indent: 16),
                    _SessionRow(
                      slot: daySlots[i],
                      now: now,
                      status:
                          statusOf?.call(daySlots[i].taskId) ??
                          daySlots[i].status,
                      proposed: isProposed?.call(daySlots[i].taskId) ?? false,
                      onTap: () => onSlotTap(daySlots[i]),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _total(List<ScheduledSlotDto> slots) {
    final m = slots.fold<int>(0, (sum, s) => sum + s.durationMinutes);
    if (m < 60) return '${m}m planned';
    return m % 60 == 0
        ? '${m ~/ 60}h planned'
        : '${m ~/ 60}h ${m % 60}m planned';
  }
}

class _SessionRow extends StatelessWidget {
  const _SessionRow({
    required this.slot,
    required this.now,
    required this.status,
    required this.onTap,
    this.proposed = false,
  });

  final bool proposed;

  final ScheduledSlotDto slot;
  final DateTime now;
  final TaskStatus status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final color = CategoryPalette.of(context, slot.category);
    final running = !slot.start.isAfter(now) && slot.end.isAfter(now);
    final time = DateFormat('h:mm a');
    final note = proposed
        ? 'Proposed · tap to keep or change'
        : switch (status) {
            TaskStatus.inProgress => 'In progress',
            TaskStatus.paused => 'On hold',
            TaskStatus.partiallyDone => 'Partly done',
            TaskStatus.completed => 'Done',
            _ => slot.createdBy == 'user' ? 'Your time' : null,
          };
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 4,
              height: 34,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 74,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    time.format(slot.start),
                    style: theme.textTheme.bodySmall,
                  ),
                  Text(
                    time.format(slot.end),
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    slot.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      decoration: status == TaskStatus.completed
                          ? TextDecoration.lineThrough
                          : null,
                    ),
                  ),
                  if (running || note != null)
                    Text(
                      [if (running) 'Now', ?note].join(' · '),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: running ? theme.colorScheme.primary : muted,
                      ),
                    ),
                ],
              ),
            ),
            Icon(CategoryPalette.iconOf(slot.category), size: 16, color: muted),
          ],
        ),
      ),
    );
  }
}

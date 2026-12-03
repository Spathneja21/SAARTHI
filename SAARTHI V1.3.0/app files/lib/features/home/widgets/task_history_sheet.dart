import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/api/dto/task_event_dto.dart';
import '../../../shared/theme/shapes.dart';

/// What actually happened to a task, newest first.
///
/// The task counters say a thing was postponed four times; this says when, and
/// out of which state each move came. It is also the raw material the server's
/// behaviour profile is built from, so showing it makes the app's own
/// reasoning inspectable rather than asking the user to trust a number.
class TaskHistorySheet extends StatelessWidget {
  const TaskHistorySheet({
    super.key,
    required this.title,
    required this.events,
  });

  final String title;
  final List<TaskEventDto> events;

  static Future<void> show(
    BuildContext context, {
    required String title,
    required List<TaskEventDto> events,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      // Without this the sheet is capped near half the screen and its content
      // overflows rather than scrolling — a long-lived task has many events.
      isScrollControlled: true,
      builder: (_) => TaskHistorySheet(title: title, events: events),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.55);

    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.all(12),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7,
        ),
        decoration: AppShapes.decoration(
          radius: 18,
          color: theme.colorScheme.surface,
        ),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: AppShapes.decoration(
                  radius: 2,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.15),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text('History', style: theme.textTheme.titleMedium),
            const SizedBox(height: 2),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: muted),
            ),
            const SizedBox(height: 16),
            if (events.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Text(
                  'Nothing recorded yet. Events appear here as the task is '
                  'started, postponed or finished.',
                  style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  itemCount: events.length,
                  itemBuilder: (context, i) => _EventRow(
                    event: events[i],
                    // The connector is drawn between rows, so the last one
                    // ends the line rather than trailing into nothing.
                    isLast: i == events.length - 1,
                  ),
                ),
              ),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}

class _EventRow extends StatelessWidget {
  const _EventRow({required this.event, required this.isLast});

  final TaskEventDto event;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.55);
    final from = event.fromStatus;
    final to = event.toStatus;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Dot and connector: a spine that makes the rows read as a sequence
          // rather than as an unordered list.
          Column(
            children: [
              Container(
                width: 9,
                height: 9,
                margin: const EdgeInsets.only(top: 5),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary,
                  shape: BoxShape.circle,
                ),
              ),
              if (!isLast)
                Expanded(
                  child: Container(
                    width: 1.5,
                    margin: const EdgeInsets.symmetric(vertical: 3),
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.12),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          event.label,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        DateFormat('EEE d MMM, HH:mm').format(event.occurredAt),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: muted,
                        ),
                      ),
                    ],
                  ),
                  // Only when it says something: the very first event has no
                  // prior state, and a transition to the same state is noise.
                  if (from != null && to != null && from != to) ...[
                    const SizedBox(height: 2),
                    Text(
                      '${from.label} → ${to.label}',
                      style: theme.textTheme.labelSmall?.copyWith(color: muted),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

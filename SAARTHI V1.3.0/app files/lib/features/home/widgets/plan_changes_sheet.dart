import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/api/backend_time.dart';
import '../../../core/data/schedule_diff.dart';
import '../../../core/utils/time_utils.dart';
import '../../../shared/theme/shapes.dart';
import '../../../shared/widgets/glass_panel.dart';

/// "Tue 4:00 PM", or "Today 4:00 PM" / "Tomorrow 9:30 AM" when that reads
/// better. [now] is an IST wall clock (for tests).
String describeWhen(DateTime t, {DateTime? now}) {
  final today = now ?? istNow();
  final time = DateFormat('h:mm a').format(t);
  if (isSameDate(t, today)) return 'Today $time';
  if (isSameDate(t, today.add(const Duration(days: 1)))) {
    return 'Tomorrow $time';
  }
  return '${DateFormat('EEE d MMM').format(t)}, $time';
}

/// One line for one change, e.g. "Moved to Tomorrow 9:30 AM".
String describeChange(ScheduleChange c, {DateTime? now}) {
  String when(DateTime t) => describeWhen(t, now: now);
  switch (c.kind) {
    case ScheduleChangeKind.placed:
      return 'Placed ${when(c.after!.firstStart)}';
    case ScheduleChangeKind.moved:
      return 'Moved from ${when(c.before!.firstStart)} '
          'to ${when(c.after!.firstStart)}';
    case ScheduleChangeKind.extended:
      return 'Got more time: now until '
          '${DateFormat('h:mm a').format(c.after!.lastEnd)} '
          '(was ${DateFormat('h:mm a').format(c.before!.lastEnd)})';
    case ScheduleChangeKind.dropped:
      return 'Lost its time (was ${when(c.before!.firstStart)}). '
          'It needs a new one.';
  }
}

/// The banner's one-line summary of [changes] (which must not be empty).
String summarizeChanges(List<ScheduleChange> changes, {DateTime? now}) {
  if (changes.length == 1) {
    final c = changes.single;
    return switch (c.kind) {
      ScheduleChangeKind.placed =>
        '${c.title} was placed ${describeWhen(c.after!.firstStart, now: now)}',
      ScheduleChangeKind.moved =>
        '${c.title} moved to ${describeWhen(c.after!.firstStart, now: now)}',
      ScheduleChangeKind.extended =>
        '${c.title} now runs until '
            '${DateFormat('h:mm a').format(c.after!.lastEnd)}',
      ScheduleChangeKind.dropped => '${c.title} lost its time',
    };
  }
  final lost = changes
      .where((c) => c.kind == ScheduleChangeKind.dropped)
      .length;
  return '${changes.length} changes to your plan'
      '${lost == 0 ? '' : ' · $lost need${lost == 1 ? 's' : ''} a new time'}';
}

IconData _iconFor(ScheduleChangeKind kind) => switch (kind) {
  ScheduleChangeKind.placed => Icons.add_circle_outline,
  ScheduleChangeKind.moved => Icons.swap_vert,
  ScheduleChangeKind.extended => Icons.more_time,
  ScheduleChangeKind.dropped => Icons.error_outline,
};

/// A slim strip on Home saying the plan changed. Tap opens [PlanChangesSheet];
/// the cross means "seen".
class PlanChangesBanner extends StatelessWidget {
  const PlanChangesBanner({
    super.key,
    required this.changes,
    required this.onOpen,
    required this.onDismiss,
  });

  final List<ScheduleChange> changes;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasLost = changes.any((c) => c.kind == ScheduleChangeKind.dropped);
    final accent = hasLost
        ? theme.colorScheme.error
        : theme.colorScheme.primary;
    return Semantics(
      button: true,
      label: '${summarizeChanges(changes)}. Show what changed.',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onOpen,
        child: GlassPanel(
          padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
          borderColor: accent.withValues(alpha: 0.45),
          child: Row(
            children: [
              Icon(
                hasLost ? Icons.error_outline : Icons.swap_vert,
                size: 18,
                color: accent,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  summarizeChanges(changes),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              TextButton(onPressed: onOpen, child: const Text('See')),
              IconButton(
                onPressed: onDismiss,
                tooltip: 'Dismiss',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.close, size: 18),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Everything that moved since the user last looked, one row per task.
class PlanChangesSheet extends StatelessWidget {
  const PlanChangesSheet({
    super.key,
    required this.changes,
    this.title = 'What changed',
    this.intro,
    this.onTaskTap,
  });

  /// Resolves once the sheet is closed, however it was closed.
  static Future<void> show(
    BuildContext context, {
    required List<ScheduleChange> changes,
    String title = 'What changed',
    String? intro,
    void Function(ScheduleChange change)? onTaskTap,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => PlanChangesSheet(
        changes: changes,
        title: title,
        intro: intro,
        onTaskTap: onTaskTap,
      ),
    );
  }

  final List<ScheduleChange> changes;
  final String title;
  final String? intro;
  final void Function(ScheduleChange change)? onTaskTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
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
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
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
            Text(title, style: theme.textTheme.titleLarge),
            if (intro != null) ...[
              const SizedBox(height: 4),
              Text(
                intro!,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ],
            const SizedBox(height: 12),
            if (changes.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  'Nothing else moved.',
                  style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: changes.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final c = changes[i];
                    final lost = c.kind == ScheduleChangeKind.dropped;
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        _iconFor(c.kind),
                        color: lost
                            ? theme.colorScheme.error
                            : theme.colorScheme.primary,
                      ),
                      title: Text(c.title),
                      subtitle: Text(describeChange(c)),
                      trailing: onTaskTap == null
                          ? null
                          : const Icon(Icons.chevron_right),
                      onTap: onTaskTap == null
                          ? null
                          : () {
                              Navigator.pop(context);
                              onTaskTap!(c);
                            },
                    );
                  },
                ),
              ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Got it'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../../core/api/dto/slot_dto.dart';
import '../../../core/api/dto/task_dto.dart';
import '../../../shared/theme/category_palette.dart';
import '../../../shared/theme/shapes.dart';

/// What the user can do with a task, offered as a bottom sheet.
///
/// **Start** is here for a specific reason. `actualDuration` is only ever
/// recorded when a task genuinely passes through `in_progress` — the server
/// stamps `startedAt` on that transition and derives the duration from it at
/// completion. A done-checkbox on its own always yields a null duration, so
/// without a start action the behaviour profile's estimation-accuracy figures
/// would stay permanently empty and the app could never learn how badly the
/// user estimates.
///
/// **Un-complete is deliberately absent**: `completed` is terminal in the
/// server's state machine, with no transitions out of it.
///
/// **Move** and **Drop** feed the planner's learning: a move asks why (see
/// `MoveTaskSheet`), and dropping a task scores the hour it was planned at.
enum TaskAction {
  start,
  complete,
  move,
  skip,
  postpone,
  abandon,
  remind,
  delete,
  edit,
  history,
}

class TaskActionSheet extends StatelessWidget {
  const TaskActionSheet({
    super.key,
    required this.title,
    required this.category,
    required this.status,
    this.subtitle,
    this.estimatedDuration,
    this.showDelete = true,
    this.slot,
  });

  final String title;
  final TaskCategory category;
  final TaskStatus status;
  final String? subtitle;
  final int? estimatedDuration;
  final bool showDelete;

  /// The session tapped, when the sheet was opened from a timeline block.
  /// Carries the planner's reasoning for the "Why this time" panel.
  final ScheduledSlotDto? slot;

  /// Presents the sheet and resolves to the chosen action, or null if dismissed.
  static Future<TaskAction?> show(
    BuildContext context, {
    required String title,
    required TaskCategory category,
    required TaskStatus status,
    String? subtitle,
    int? estimatedDuration,
    bool showDelete = true,
    ScheduledSlotDto? slot,
  }) {
    return showModalBottomSheet<TaskAction>(
      context: context,
      backgroundColor: Colors.transparent,
      // Without this the sheet is capped near half the screen height, and its
      // content — a Column that refuses to shrink — overflows rather than
      // adapting. Adding a single action was enough to tip it over.
      isScrollControlled: true,
      // ...but never past the status bar, and with a strip of the screen left
      // showing above it to tap: with every action and the "Why this time"
      // panel the content is taller than a phone, and at full height there
      // was nothing to tap and no handle to drag, so no way back (1 Dec).
      useSafeArea: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      builder: (_) => TaskActionSheet(
        title: title,
        category: category,
        status: status,
        subtitle: subtitle,
        estimatedDuration: estimatedDuration,
        showDelete: showDelete,
        slot: slot,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = CategoryPalette.of(context, category);
    final isDone = status == TaskStatus.completed;
    final isRunning = status == TaskStatus.inProgress;

    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.all(12),
        decoration: AppShapes.decoration(
          radius: 18,
          color: theme.colorScheme.surface,
        ),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
        // The handle and title stay put, so the sheet can always be dragged
        // down; only the actions below scroll, and only when they don't fit.
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Grab handle, matching the app's soft iOS feel.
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

            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: AppShapes.decoration(
                    radius: 10,
                    color: accent.withValues(alpha: 0.12),
                  ),
                  child: Icon(
                    CategoryPalette.iconOf(category),
                    size: 18,
                    color: accent,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleMedium,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          category.label,
                          if (estimatedDuration != null)
                            _durationLabel(estimatedDuration!),
                          ?subtitle,
                        ].join(' · '),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.55,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                _StatusPill(status: status, accent: accent),
              ],
            ),
            const SizedBox(height: 18),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!isDone &&
                        slot != null &&
                        slot!.hasPlacementInsight) ...[
                      _PlacementInsight(slot: slot!, accent: accent),
                      const SizedBox(height: 12),
                    ],

                    if (isDone)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          'Completed tasks cannot be reopened.',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.5,
                            ),
                          ),
                        ),
                      )
                    else ...[
                      if (!isRunning)
                        _ActionTile(
                          icon: Icons.play_circle_outline,
                          label: 'Start working',
                          detail: 'Tracks how long this actually takes',
                          color: accent,
                          onTap: () => Navigator.pop(context, TaskAction.start),
                        ),
                      _ActionTile(
                        icon: Icons.check_circle_outline,
                        label: isRunning ? 'Finish' : 'Mark done',
                        detail: isRunning ? null : 'Without timing it',
                        color: accent,
                        onTap: () =>
                            Navigator.pop(context, TaskAction.complete),
                      ),
                      _ActionTile(
                        icon: Icons.swap_horiz,
                        label: 'Move',
                        detail: 'Pick a new time, or let Saarthi re-plan it',
                        onTap: () => Navigator.pop(context, TaskAction.move),
                      ),
                      // Both end in the backend's move route (/reschedule): Later asks
                      // why and lets the planner pick; Not today picks a later day.
                      _ActionTile(
                        icon: Icons.schedule,
                        label: 'Later',
                        detail: 'Tell Saarthi why, and it finds another time',
                        onTap: () =>
                            Navigator.pop(context, TaskAction.postpone),
                      ),
                      _ActionTile(
                        icon: Icons.skip_next_outlined,
                        label: 'Not today',
                        detail: 'Pick a time tomorrow or after',
                        onTap: () => Navigator.pop(context, TaskAction.skip),
                      ),
                      _ActionTile(
                        icon: Icons.do_not_disturb_on_outlined,
                        label: 'Drop it',
                        detail: "Not doing this one after all",
                        onTap: () => Navigator.pop(context, TaskAction.abandon),
                      ),
                    ],

                    if (!isDone)
                      _ActionTile(
                        icon: Icons.alarm_add_outlined,
                        label: 'Remind me…',
                        detail: 'A nudge at a time you pick',
                        onTap: () => Navigator.pop(context, TaskAction.remind),
                      ),
                    const Divider(height: 20),
                    // Also reachable by long-pressing the task itself. This entry is
                    // the discoverable route — nothing on screen advertises the
                    // gesture — and the only one for a task the user reached from
                    // somewhere other than its own block.
                    _ActionTile(
                      icon: Icons.edit_outlined,
                      label: 'Edit task',
                      detail: 'Change the name, length, priority or deadline',
                      onTap: () => Navigator.pop(context, TaskAction.edit),
                    ),
                    _ActionTile(
                      icon: Icons.history,
                      label: 'History',
                      detail: 'Every time this was started, pushed or finished',
                      onTap: () => Navigator.pop(context, TaskAction.history),
                    ),

                    if (showDelete) ...[
                      const Divider(height: 20),
                      _ActionTile(
                        icon: Icons.delete_outline,
                        label: 'Delete task',
                        color: theme.colorScheme.error,
                        onTap: () => Navigator.pop(context, TaskAction.delete),
                      ),
                    ],
                    const SizedBox(height: 4),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _durationLabel(int minutes) {
    if (minutes < 60) return '${minutes}m';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '${h}h' : '${h}h ${m}m';
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.detail,
    this.color,
  });

  final IconData icon;
  final String label;
  final String? detail;
  final Color? color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tint = color ?? theme.colorScheme.onSurface;
    return InkWell(
      customBorder: AppShapes.squircle(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        child: Row(
          children: [
            Icon(icon, size: 20, color: tint),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: tint,
                    ),
                  ),
                  if (detail != null)
                    Text(
                      detail!,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.5,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Why the planner put this session where it is.
///
/// The completion line appears only once the app has trained its own model:
/// before that the backend has a placeholder, not a prediction, and sends null.
class _PlacementInsight extends StatelessWidget {
  const _PlacementInsight({required this.slot, required this.accent});

  final ScheduledSlotDto slot;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final completion = slot.completionProbability;
    final risk = slot.procrastinationRisk;

    return Container(
      key: const ValueKey('placement-insight'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: AppShapes.decoration(
        radius: 14,
        color: accent.withValues(alpha: 0.06),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.insights_outlined, size: 16, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Why this time',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                'Fit ${slot.behavioralScore!.round()}/100',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Weighs your energy at this hour, the deadline and how tasks '
            'like this have gone before.',
            style: theme.textTheme.labelSmall?.copyWith(color: muted),
          ),
          if (completion != null) ...[
            const SizedBox(height: 8),
            _line(
              theme,
              Icons.check_circle_outline,
              '${(completion * 100).round()}% likely to get done in this slot',
            ),
          ],
          if (risk != null) ...[
            const SizedBox(height: 6),
            _line(
              theme,
              slot.isHighRisk
                  ? Icons.warning_amber_rounded
                  : Icons.bolt_outlined,
              slot.isHighRisk
                  ? 'Likely to be put off — starting early helps'
                  : risk >= 0.3
                  ? 'Some risk of being put off'
                  : 'Low risk of being put off',
              color: slot.isHighRisk ? theme.colorScheme.error : null,
            ),
          ],
        ],
      ),
    );
  }

  Widget _line(ThemeData theme, IconData icon, String text, {Color? color}) {
    final tint = color ?? theme.colorScheme.onSurface.withValues(alpha: 0.75);
    return Row(
      children: [
        Icon(icon, size: 15, color: tint),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(color: tint),
          ),
        ),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status, required this.accent});

  final TaskStatus status;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: AppShapes.decoration(
        radius: 6,
        color: accent.withValues(alpha: 0.12),
      ),
      child: Text(
        status.label,
        style: theme.textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.w600,
          color: accent,
        ),
      ),
    );
  }
}

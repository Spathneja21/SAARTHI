import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/api/backend_time.dart';
import '../../core/api/dto/task_dto.dart';
import '../../core/data/attention.dart';
import '../../core/data/schedule_diff.dart';
import '../../core/data/stores/commitment_store.dart';
import '../../core/data/stores/notification_inbox_store.dart';
import '../../core/data/stores/schedule_slot_store.dart';
import '../../core/data/stores/task_store.dart';
import '../../shared/theme/category_palette.dart';
import '../home/widgets/attention_section.dart';
import '../home/widgets/plan_changes_sheet.dart' show describeWhen;

/// The groups on the Tasks screen, as plain data (for tests).
class TaskGroups {
  const TaskGroups({
    required this.attention,
    required this.comingUp,
    required this.notPlaced,
    required this.recentlyDone,
  });

  /// Everything "Needs attention" asks about, except tasks that only need a
  /// time: those are [notPlaced], where several can be planned at once.
  final List<AttentionItem> attention;

  /// Open tasks with a session ahead, soonest first, with that session.
  final List<(TaskDto, SessionSpan)> comingUp;

  /// Waiting for a time.
  final List<TaskDto> notPlaced;

  /// Finished in the last 7 days, newest first.
  final List<TaskDto> recentlyDone;

  static TaskGroups of({
    required List<TaskDto> tasks,
    required List<AttentionItem> attention,
    required ScheduleSnapshot? upcoming,
    required DateTime now,
  }) {
    final asked = {
      for (final i in attention)
        if (i.kind != AttentionKind.unplaced) i.task.id,
    };
    final placed = <(TaskDto, SessionSpan)>[];
    for (final t in tasks) {
      if (asked.contains(t.id) || t.status == TaskStatus.completed) continue;
      if (t.status == TaskStatus.abandoned) continue;
      final next = upcoming?.byTask[t.id]?.after(now).spans.firstOrNull;
      if (next != null) placed.add((t, next));
    }
    placed.sort((a, b) => a.$2.start.compareTo(b.$2.start));
    final weekAgo = now.subtract(const Duration(days: 7));
    return TaskGroups(
      attention: [
        for (final i in attention)
          if (i.kind != AttentionKind.unplaced) i,
      ],
      comingUp: placed,
      notPlaced: [
        for (final i in attention)
          if (i.kind == AttentionKind.unplaced) i.task,
      ],
      recentlyDone:
          tasks
              .where(
                (t) =>
                    t.status == TaskStatus.completed &&
                    (t.completedAt ?? t.updatedAt).isAfter(weekAgo),
              )
              .toList()
            ..sort(
              (a, b) => (b.completedAt ?? b.updatedAt).compareTo(
                a.completedAt ?? a.updatedAt,
              ),
            ),
    );
  }
}

/// Every task in one place: what needs an answer, what's coming up, what's
/// waiting for a time, and what got done this week. It replaces the old
/// Unplanned sheet, which showed only tasks without a time.
///
/// The answers run through Home's handlers ([onAttention], [onPlanThese]), so
/// a button here does exactly what the same button on Today does.
class TasksScreen extends StatefulWidget {
  const TasksScreen({
    super.key,
    required this.onAttention,
    required this.onPlanThese,
    required this.onTaskTap,
    required this.dismissed,
    this.onDismiss,
    this.onTaskLongPress,
  });

  final Future<void> Function(AttentionItem item, AttentionAction action)
  onAttention;
  final Future<void> Function(List<String> taskIds) onPlanThese;
  final void Function(String taskId) onTaskTap;
  final void Function(String taskId)? onTaskLongPress;

  /// Pieces already answered "On track".
  final Set<String> Function() dismissed;

  /// A row's ×: hides it, and returns the Undo.
  final Future<Future<void> Function()> Function(AttentionItem item)? onDismiss;

  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen> {
  String? _busy;

  /// Not-placed tasks left out of "Find times"; everything else is in.
  final Set<String> _unpicked = {};

  Future<void> _answer(AttentionItem item, AttentionAction action) async {
    setState(() => _busy = item.key);
    try {
      await widget.onAttention(item, action);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _dismiss(AttentionItem item) async {
    final undo = await widget.onDismiss!(item);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text("Hidden. It'll come back if anything changes."),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () async {
              await undo();
              if (mounted) setState(() {});
            },
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final tasks = context.watch<TaskStore>();
    final slots = context.watch<ScheduleSlotStore>();
    final inbox = context.watch<NotificationInboxStore>();
    final now = istNow();
    final attention = needsAttention(
      tasks: tasks.tasks,
      due: inbox.due,
      upcoming: slots.latestSnapshot,
      todaySlots: slots.slotsOn(now),
      now: now,
      dropped: {
        for (final c in slots.changes)
          if (c.kind == ScheduleChangeKind.dropped) c.taskId,
      },
      dismissed: widget.dismissed(),
      proposed: slots.proposed,
      sessions: slots.upcomingSlots,
      commitments: context.watch<CommitmentStore>().commitments,
    );
    final groups = TaskGroups.of(
      tasks: tasks.tasks,
      attention: attention,
      upcoming: slots.latestSnapshot,
      now: now,
    );
    final picked = [
      for (final t in groups.notPlaced)
        if (!_unpicked.contains(t.id)) t.id,
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Tasks')),
      body: RefreshIndicator(
        onRefresh: () async {
          await Future.wait([
            tasks.load(),
            inbox.load(),
            slots.checkForChanges(refreshDays: false),
          ]);
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
          children: [
            if (groups.attention.isNotEmpty) ...[
              AttentionSection(
                items: groups.attention,
                busyKey: _busy,
                onAction: _answer,
                onTaskTap: (i) => widget.onTaskTap(i.task.id),
                onDismiss: widget.onDismiss == null ? null : _dismiss,
              ),
              const SizedBox(height: 8),
            ],
            _Header(
              'Not placed',
              count: groups.notPlaced.length,
              trailing: groups.notPlaced.isEmpty
                  ? null
                  : FilledButton.tonal(
                      key: const ValueKey('plan-these'),
                      onPressed: picked.isEmpty || slots.isPlanning
                          ? null
                          : () => widget.onPlanThese(picked),
                      child: Text(
                        slots.isPlanning
                            ? 'Planning…'
                            : 'Find times for ${picked.length}',
                      ),
                    ),
            ),
            if (groups.notPlaced.isEmpty)
              _Empty('Everything you have added has a time.', muted: muted)
            else
              for (final t in groups.notPlaced)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: !_unpicked.contains(t.id),
                  onChanged: (v) => setState(
                    () => v == true
                        ? _unpicked.remove(t.id)
                        : _unpicked.add(t.id),
                  ),
                  title: Text(t.title),
                  subtitle: Text(
                    [
                      _duration(t.estimatedDuration),
                      if (t.deadline != null)
                        'due ${describeWhen(t.deadline!)}',
                    ].join(' · '),
                  ),
                  secondary: IconButton(
                    tooltip: 'Options',
                    icon: const Icon(Icons.more_horiz),
                    onPressed: () => widget.onTaskTap(t.id),
                  ),
                ),
            _Header('Coming up', count: groups.comingUp.length),
            if (groups.comingUp.isEmpty)
              _Empty('Nothing planned yet.', muted: muted)
            else
              for (final (t, next) in groups.comingUp)
                _TaskTile(
                  task: t,
                  subtitle:
                      'Next: ${describeWhen(next.start)}'
                      '${t.status == TaskStatus.inProgress ? ' · in progress' : ''}'
                      '${t.status == TaskStatus.partiallyDone ? ' · partly done' : ''}',
                  onTap: () => widget.onTaskTap(t.id),
                  onLongPress: widget.onTaskLongPress == null
                      ? null
                      : () => widget.onTaskLongPress!(t.id),
                ),
            _Header('Done this week', count: groups.recentlyDone.length),
            if (groups.recentlyDone.isEmpty)
              _Empty('Nothing finished in the last 7 days.', muted: muted)
            else
              for (final t in groups.recentlyDone)
                _TaskTile(
                  task: t,
                  done: true,
                  subtitle: t.completedAt == null
                      ? 'Done'
                      : 'Done ${DateFormat('EEE d MMM, h:mm a').format(t.completedAt!)}',
                  onTap: () => widget.onTaskTap(t.id),
                ),
          ],
        ),
      ),
    );
  }

  static String _duration(int m) => m < 60
      ? '$m min'
      : m % 60 == 0
      ? '${m ~/ 60} h'
      : '${m ~/ 60} h ${m % 60} min';
}

class _Header extends StatelessWidget {
  const _Header(this.text, {required this.count, this.trailing});

  final String text;
  final int count;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 0, 4),
      child: Row(
        children: [
          Text(
            text,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$count',
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
            ),
          ),
          const Spacer(),
          ?trailing,
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text, {required this.muted});

  final String text;
  final Color muted;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: muted),
    ),
  );
}

class _TaskTile extends StatelessWidget {
  const _TaskTile({
    required this.task,
    required this.subtitle,
    required this.onTap,
    this.onLongPress,
    this.done = false,
  });

  final TaskDto task;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final color = CategoryPalette.of(context, task.category);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        done ? Icons.check_circle : CategoryPalette.iconOf(task.category),
        color: color,
      ),
      title: Text(
        task.title,
        style: done
            ? const TextStyle(decoration: TextDecoration.lineThrough)
            : null,
      ),
      subtitle: Text(subtitle),
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }
}

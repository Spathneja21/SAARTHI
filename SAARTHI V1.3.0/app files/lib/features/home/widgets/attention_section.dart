import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/data/attention.dart';
import '../../../shared/widgets/surface_panel.dart';
import 'plan_changes_sheet.dart' show describeWhen;

/// The question a row asks, e.g. "Did you finish?".
String attentionQuestion(AttentionItem item) => switch (item.kind) {
  AttentionKind.proposed => 'Keep this time?',
  AttentionKind.checkIn => 'Did you finish?',
  AttentionKind.clash => 'Clashes with ${item.clash!.title}',
  AttentionKind.onHold => 'On hold',
  AttentionKind.stuck => 'Still working on it?',
  AttentionKind.overdue => 'Past its deadline',
  AttentionKind.late => 'Planned after it\'s due',
  AttentionKind.pieceMissed => 'Missed a session',
  AttentionKind.pieceEnded => 'How did it go?',
  AttentionKind.unplaced => 'No time yet',
};

/// The line under it: what happened, in the user's terms. [now] is an IST
/// wall clock (for tests).
String attentionDetail(AttentionItem item, {DateTime? now}) {
  String when(DateTime t) => describeWhen(t, now: now);
  final task = item.task;
  switch (item.kind) {
    case AttentionKind.proposed:
      return 'Saarthi suggests ${when(item.nextSession!.start)}. '
          'No reminders until you keep it.';
    case AttentionKind.checkIn:
      final check = item.check!;
      final stretched = check.response == 'no answer';
      return 'Its time ended ${when(check.dueAt)}'
          '${stretched ? ' (it got extra time while you were away)' : ''}.';
    case AttentionKind.clash:
      final c = item.clash!;
      final hm = DateFormat('h:mm a');
      return 'Planned ${when(c.session.start)}, during ${c.title} '
          '(${hm.format(c.start)}–${hm.format(c.end)}).'
          '${c.pinned ? ' You set this time, so Saarthi won\'t move it.' : ''}';
    case AttentionKind.onHold:
      return 'No answer for a while, so it stopped getting extra time.';
    case AttentionKind.stuck:
      final since = task.startedAt;
      return since == null
          ? 'Marked in progress, with nothing planned for it now.'
          : 'In progress since ${DateFormat('EEE d MMM').format(since)}, '
                'with nothing planned for it now.';
    case AttentionKind.overdue:
      final next = item.nextSession;
      return 'Was due ${when(task.deadline!)}. '
          '${next == null ? 'No time is planned for it.' : 'Still planned ${when(next.start)}.'}';
    case AttentionKind.late:
      return 'Due ${when(task.deadline!)}, but there wasn\'t room before '
          'then: it runs until ${when(item.lateUntil!)}. '
          'Move it, or give it more time.';
    case AttentionKind.pieceMissed:
      final piece = item.piece!;
      final hm = DateFormat('h:mm a');
      final next = item.nextSession;
      return 'Session ${item.pieceIndex} of ${item.pieceCount} '
          '(${hm.format(piece.start)}–${hm.format(piece.end)}) passed without '
          'being started. Give it a new time'
          '${next == null ? '.' : '; the next session keeps its time '
                    '(${when(next.start)}).'}';
    case AttentionKind.pieceEnded:
      final piece = item.piece!;
      return 'Session ${item.pieceIndex} of ${item.pieceCount} ended '
          '${DateFormat('h:mm a').format(piece.end)}. The rest is still planned.';
    case AttentionKind.unplaced:
      final deadline = task.deadline;
      return deadline == null
          ? 'Saarthi can find it a time.'
          : 'Due ${when(deadline)}. Find it a time, or move the deadline.';
  }
}

String attentionActionLabel(AttentionItem item, AttentionAction action) =>
    switch (action) {
      AttentionAction.keep => 'Keep',
      AttentionAction.changeTime => 'Change time',
      AttentionAction.done =>
        item.kind == AttentionKind.pieceEnded ? 'All done' : 'Done',
      AttentionAction.partlyDone =>
        item.kind == AttentionKind.pieceEnded ? 'Behind' : 'Partly done',
      AttentionAction.moreTime => '+30 min',
      AttentionAction.move => 'Move',
      AttentionAction.newDeadline => 'New deadline',
      AttentionAction.drop => 'Drop',
      AttentionAction.findTime =>
        item.kind == AttentionKind.pieceMissed
            ? 'Find a new time'
            : 'Find a time',
      AttentionAction.onTrack =>
        item.kind == AttentionKind.pieceMissed ? 'I did it' : 'On track',
    };

IconData _iconFor(AttentionKind kind) => switch (kind) {
  AttentionKind.proposed => Icons.auto_awesome,
  AttentionKind.checkIn => Icons.task_alt,
  AttentionKind.clash => Icons.event_busy_outlined,
  AttentionKind.onHold => Icons.pause_circle_outline,
  AttentionKind.stuck => Icons.hourglass_bottom,
  AttentionKind.overdue => Icons.event_busy,
  AttentionKind.late => Icons.running_with_errors,
  AttentionKind.pieceMissed => Icons.history,
  AttentionKind.pieceEnded => Icons.timelapse,
  AttentionKind.unplaced => Icons.event_available,
};

/// "Needs attention" on Today: one row per task with one question and the
/// answers the backend accepts. Shows the first few; the rest fold away.
class AttentionSection extends StatefulWidget {
  const AttentionSection({
    super.key,
    required this.items,
    required this.onAction,
    this.busyKey,
    this.onTaskTap,
    this.onDismiss,
  });

  final List<AttentionItem> items;
  final void Function(AttentionItem item, AttentionAction action) onAction;

  /// The row's ×: hide it ("doesn't matter to me").
  final void Function(AttentionItem item)? onDismiss;

  /// The row whose answer is being sent; its buttons are disabled meanwhile.
  final String? busyKey;
  final void Function(AttentionItem item)? onTaskTap;

  static const folded = 3;

  @override
  State<AttentionSection> createState() => _AttentionSectionState();
}

class _AttentionSectionState extends State<AttentionSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = widget.items;
    final shown = _expanded || items.length <= AttentionSection.folded
        ? items
        : items.take(AttentionSection.folded).toList();
    final accent = theme.colorScheme.error;
    return SurfacePanel(
      key: const ValueKey('attention-section'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      borderColor: accent.withValues(alpha: 0.35),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.flag_outlined, size: 18, color: accent),
              const SizedBox(width: 8),
              Text(
                'Needs attention',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${items.length}',
                style: theme.textTheme.titleSmall?.copyWith(color: accent),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            _Row(
              item: shown[i],
              busy: widget.busyKey == shown[i].key,
              onAction: widget.onAction,
              onTap: widget.onTaskTap,
              onDismiss: widget.onDismiss,
            ),
          ],
          if (items.length > AttentionSection.folded)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Text(
                  _expanded ? 'Show less' : 'Show all ${items.length}',
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.item,
    required this.busy,
    required this.onAction,
    this.onTap,
    this.onDismiss,
  });

  final AttentionItem item;
  final bool busy;
  final void Function(AttentionItem item, AttentionAction action) onAction;
  final void Function(AttentionItem item)? onTap;
  final void Function(AttentionItem item)? onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.65);
    final actions = item.actions;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: onTap == null ? null : () => onTap!(item),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    _iconFor(item.kind),
                    size: 18,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${attentionQuestion(item)} · ${item.task.title}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        attentionDetail(item),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: muted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (busy)
                  const Padding(
                    padding: EdgeInsets.only(left: 8, top: 2),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else if (onDismiss != null && item.canDismiss)
                  // Small, top-right: "this doesn't matter to me".
                  SizedBox(
                    width: 32,
                    height: 32,
                    child: IconButton(
                      key: ValueKey('dismiss-${item.key}'),
                      tooltip: 'Dismiss',
                      padding: EdgeInsets.zero,
                      iconSize: 18,
                      visualDensity: VisualDensity.compact,
                      style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.padded,
                      ),
                      color: muted,
                      icon: const Icon(Icons.close),
                      onPressed: () => onDismiss!(item),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(left: 22),
            child: Wrap(
              spacing: 6,
              runSpacing: 0,
              children: [
                for (var i = 0; i < actions.length; i++)
                  i == 0
                      ? FilledButton.tonal(
                          style: _compact,
                          onPressed: busy
                              ? null
                              : () => onAction(item, actions[i]),
                          child: Text(attentionActionLabel(item, actions[i])),
                        )
                      : TextButton(
                          style: _compact,
                          onPressed: busy
                              ? null
                              : () => onAction(item, actions[i]),
                          child: Text(attentionActionLabel(item, actions[i])),
                        ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static final _compact = ButtonStyle(
    visualDensity: VisualDensity.compact,
    padding: WidgetStateProperty.all(
      const EdgeInsets.symmetric(horizontal: 12),
    ),
  );
}

/// "About how much is left?" for a partly done task. Returns minutes, or null
/// if closed. [wholeTask] asks about all of it (a split task whose earlier
/// session ran behind), not just the session that ended.
Future<int?> askRemainingMinutes(
  BuildContext context, {
  required String title,
  required int estimate,
  bool wholeTask = false,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _RemainingDialog(
      title: title,
      estimate: estimate,
      wholeTask: wholeTask,
    ),
  );
}

class _RemainingDialog extends StatefulWidget {
  const _RemainingDialog({
    required this.title,
    required this.estimate,
    required this.wholeTask,
  });

  final String title;
  final int estimate;
  final bool wholeTask;

  static const choices = [15, 30, 45, 60, 90, 120, 180, 240];

  @override
  State<_RemainingDialog> createState() => _RemainingDialogState();
}

class _RemainingDialogState extends State<_RemainingDialog> {
  late int _minutes = _RemainingDialog.choices.firstWhere(
    (m) => m >= widget.estimate ~/ 2,
    orElse: () => 60,
  );

  static String _label(int m) => m < 60
      ? '$m min'
      : m % 60 == 0
      ? '${m ~/ 60} h'
      : '${m ~/ 60} h ${m % 60} min';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('How much of “${widget.title}” is left?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.wholeTask
                ? 'All of what is still to do, including the sessions '
                      'already planned. Saarthi re-plans the rest to fit.'
                : 'Saarthi finds time for the rest.',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final m in _RemainingDialog.choices)
                ChoiceChip(
                  label: Text(_label(m)),
                  selected: _minutes == m,
                  onSelected: (_) => setState(() => _minutes = m),
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _minutes),
          child: const Text('Plan the rest'),
        ),
      ],
    );
  }
}

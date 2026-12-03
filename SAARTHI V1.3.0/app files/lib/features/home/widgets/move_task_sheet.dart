import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/api/backend_time.dart';
import '../../../core/api/dto/slot_dto.dart';

import '../../../core/data/repositories/task_repository.dart';
import '../../../shared/theme/shapes.dart';

/// What the user chose in [MoveTaskSheet]: a time of their own, or a reason
/// for Saarthi to find one.
sealed class MoveChoice {
  const MoveChoice();
}

/// "Do it at this time." Pinned: the planner will not move it again.
class MoveToTime extends MoveChoice {
  const MoveToTime(this.start);

  /// IST wall clock.
  final DateTime start;
}

/// "Find me a new time." The reason teaches the planner about this hour.
class MoveWithReason extends MoveChoice {
  const MoveWithReason(this.reason);
  final RescheduleReason reason;
}

/// "Not this time, and none for now": for a proposed time the user turns
/// down without picking another. The task goes back to the planner with no
/// penalty.
class LeaveUnplaced extends MoveChoice {
  const LeaveUnplaced();
}

/// Which question the sheet asks. All three end in the backend's one move
/// route, `/tasks/{id}/reschedule` (intents.md /RESCHEDULE).
enum MoveSheetMode {
  /// Suggested times, a time of your own, or a reason.
  move,

  /// "Later": a reason first, so the planner finds the new time and learns.
  later,

  /// "Not today": a time from tomorrow on.
  notToday,

  /// After "Later", when the planner kept the same time: later times only,
  /// and a way to keep it where it is.
  pickLater,

  /// Turning down a proposed time: other suggestions, a time of your own, or
  /// no time for now. No reasons: nothing was put off yet.
  proposal,

  /// A new time for one missed session of a split task: suggestions or a
  /// time of your own. Only that session moves; the others stay put.
  session,
}

/// Moving a task: pick a time, or hand it back to the planner with a reason.
///
/// The reasons are the point of this sheet. "Not feeling it" tells the slot
/// model this hour suits this kind of task less; "something came up" says the
/// hour was fine. Without the question every move looks the same to it.
class MoveTaskSheet extends StatefulWidget {
  const MoveTaskSheet({
    super.key,
    required this.title,
    required this.now,
    this.loadSuggestions,
    this.mode = MoveSheetMode.move,
    this.headline,
  });

  final String title;
  final MoveSheetMode mode;

  /// Replaces the mode's question, e.g. "Saarthi still suggests 8:00 AM".
  final String? headline;

  /// For the time picker's starting point; IST wall clock.
  final DateTime now;

  /// Saarthi's best free times for this task, shown first as one-tap choices.
  final Future<List<SlotSuggestionDto>> Function()? loadSuggestions;

  static Future<MoveChoice?> show(
    BuildContext context, {
    required String title,
    required DateTime now,
    Future<List<SlotSuggestionDto>> Function()? loadSuggestions,
    MoveSheetMode mode = MoveSheetMode.move,
    String? headline,
  }) => showModalBottomSheet<MoveChoice>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => MoveTaskSheet(
      title: title,
      now: now,
      loadSuggestions: loadSuggestions,
      mode: mode,
      headline: headline,
    ),
  );

  @override
  State<MoveTaskSheet> createState() => _MoveTaskSheetState();
}

class _MoveTaskSheetState extends State<MoveTaskSheet> {
  /// Fetched once when the sheet opens, not on every rebuild.
  late final Future<List<SlotSuggestionDto>>? _suggestions = widget
      .loadSuggestions
      ?.call();

  String get title => widget.title;
  DateTime get now => widget.now;
  MoveSheetMode get mode => widget.mode;

  /// The first day a time may be picked on.
  DateTime get _firstDay => mode == MoveSheetMode.notToday
      ? DateTime(now.year, now.month, now.day + 1)
      : DateTime(now.year, now.month, now.day);

  static const _reasons = [
    (
      RescheduleReason.newTask,
      Icons.event_busy_outlined,
      'Something came up',
      'The time was fine, something else needs it',
    ),
    (
      RescheduleReason.notFeeling,
      Icons.battery_2_bar_outlined,
      'Not feeling it',
      'Saarthi will try a time that suits you better',
    ),
    (
      RescheduleReason.unknown,
      Icons.more_horiz,
      'Rather not say',
      'Just find another time',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.55);

    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.all(12),
        decoration: AppShapes.decoration(
          radius: 18,
          color: theme.colorScheme.surface,
        ),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
        child: SingleChildScrollView(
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
              Text(
                widget.headline ??
                    switch (mode) {
                      MoveSheetMode.move => 'Move “$title”',
                      MoveSheetMode.later => 'Later — why not now?',
                      MoveSheetMode.notToday => 'Not today — when instead?',
                      MoveSheetMode.pickLater => 'Pick a later time?',
                      MoveSheetMode.proposal => 'Another time for “$title”',
                      MoveSheetMode.session => 'New time for “$title”',
                    },
                style: theme.textTheme.titleMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (mode != MoveSheetMode.move &&
                  mode != MoveSheetMode.proposal &&
                  mode != MoveSheetMode.session)
                Text(
                  title,
                  style: theme.textTheme.labelLarge?.copyWith(color: muted),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              const SizedBox(height: 14),
              if (mode == MoveSheetMode.later) ...[
                ..._reasonOptions(context),
                const Divider(height: 24),
                _pickOption(context, 'Or pick a time yourself'),
              ] else ...[
                if (_suggestions != null) ...[
                  _SuggestedTimes(
                    future: _suggestions,
                    onPick: (s) => Navigator.pop(context, MoveToTime(s.start)),
                  ),
                  const SizedBox(height: 6),
                ],
                _pickOption(
                  context,
                  mode == MoveSheetMode.notToday
                      ? 'Pick a day and time'
                      : 'Pick another time',
                ),
                if (mode == MoveSheetMode.proposal)
                  _Option(
                    key: const ValueKey('move-leave-unplaced'),
                    icon: Icons.inbox_outlined,
                    label: 'Leave it without a time',
                    detail: 'It waits in Tasks until you want it placed',
                    onTap: () => Navigator.pop(context, const LeaveUnplaced()),
                  ),
                if (mode == MoveSheetMode.pickLater)
                  _Option(
                    key: const ValueKey('move-keep'),
                    icon: Icons.check,
                    label: 'Keep it there',
                    detail: 'Saarthi still noted why you wanted to move it',
                    onTap: () => Navigator.pop(context),
                  ),
                if (mode == MoveSheetMode.move) ...[
                  const Divider(height: 24),
                  Text(
                    'Or let Saarthi find a new time. Why move it?',
                    style: theme.textTheme.labelLarge?.copyWith(color: muted),
                  ),
                  const SizedBox(height: 4),
                  ..._reasonOptions(context),
                ],
              ],
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _reasonOptions(BuildContext context) => [
    for (final (reason, icon, label, detail) in _reasons)
      _Option(
        key: ValueKey('move-reason-${reason.wire}'),
        icon: icon,
        label: label,
        detail: detail,
        onTap: () => Navigator.pop(context, MoveWithReason(reason)),
      ),
  ];

  Widget _pickOption(BuildContext context, String label) => _Option(
    key: const ValueKey('move-pick-time'),
    icon: Icons.schedule,
    label: label,
    detail: 'It stays exactly where you put it',
    onTap: () => _pickTime(context),
  );

  Future<void> _pickTime(BuildContext context) async {
    final navigator = Navigator.of(context);
    final day = await showDatePicker(
      context: context,
      initialDate: _firstDay,
      firstDate: _firstDay,
      lastDate: now.add(const Duration(days: 60)),
    );
    if (day == null || !context.mounted) return;
    final nextHour = TimeOfDay(hour: (now.hour + 1) % 24, minute: 0);
    final time = await showTimePicker(context: context, initialTime: nextHour);
    if (time == null) return;
    navigator.pop(
      MoveToTime(
        DateTime(day.year, day.month, day.day, time.hour, time.minute),
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    super.key,
    required this.icon,
    required this.label,
    required this.detail,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      customBorder: AppShapes.squircle(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
        child: Row(
          children: [
            Icon(icon, size: 20, color: theme.colorScheme.primary),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    detail,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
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

/// Up to three one-tap times from the server, with why each was picked.
class _SuggestedTimes extends StatelessWidget {
  const _SuggestedTimes({required this.future, required this.onPick});

  final Future<List<SlotSuggestionDto>> future;
  final ValueChanged<SlotSuggestionDto> onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.55);
    return FutureBuilder<List<SlotSuggestionDto>>(
      future: future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        final items = snap.data ?? const [];
        if (items.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Suggested times',
              style: theme.textTheme.labelLarge?.copyWith(color: muted),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (i, s) in items.indexed)
                  ActionChip(
                    key: ValueKey('suggestion-$i'),
                    avatar: Icon(
                      i == 0 ? Icons.auto_awesome : Icons.schedule,
                      size: 16,
                    ),
                    label: Text(_label(s.start)),
                    tooltip: s.reasoning,
                    onPressed: () => onPick(s),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }

  static String _label(DateTime t) {
    final today = istNow();
    final d = DateTime(t.year, t.month, t.day);
    final diff = d
        .difference(DateTime(today.year, today.month, today.day))
        .inDays;
    final day = switch (diff) {
      0 => 'Today',
      1 => 'Tomorrow',
      _ => DateFormat('EEE').format(t),
    };
    return '$day ${DateFormat('h:mm a').format(t)}';
  }
}

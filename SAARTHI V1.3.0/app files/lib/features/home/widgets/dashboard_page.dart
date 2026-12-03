import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/api/dto/slot_dto.dart';
import '../../../core/api/dto/task_dto.dart';
import '../../../shared/theme/typography.dart';
import '../../../shared/theme/accents.dart';
import '../../../shared/theme/category_palette.dart';
import '../../../shared/widgets/glass_panel.dart' show kPanelRadius;
import '../../../shared/widgets/live_beam.dart';
import '../../../shared/widgets/surface_panel.dart';

// Flip-clock style is on hold for revisiting later; see FlipClock widget.
// import '../../../shared/widgets/flip_clock.dart';

/// The home/overview page shown alongside the Timeline: a live clock as the
/// hero element, plus a quick read on today's work.
///
/// The counters now come from **scheduled slots**, not from a local task list
/// filtered by date. Tasks no longer carry a day — the scheduler decides that —
/// so "what is on today" is a question only the day's slots can answer.
class DashboardPage extends StatefulWidget {
  const DashboardPage({
    super.key,
    required this.todaySlots,
    required this.tasks,
    required this.unplannedCount,
    this.isLoading = false,
    this.attention,
  });

  /// "Needs attention", under the clock: the first thing to answer today.
  final Widget? attention;

  /// Sessions placed on today. Empty when the timeline is showing another day,
  /// so the numbers never quietly describe a day the user only browsed to.
  final List<ScheduledSlotDto> todaySlots;

  /// Every task, used to resolve the status behind each slot.
  final List<TaskDto> tasks;

  final int unplannedCount;
  final bool isLoading;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  late DateTime _now;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {
          _now = DateTime.now();
        });
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  /// The session worth surfacing under the counters: whatever is running right
  /// now, else the next one still ahead.
  ///
  /// Completed work is skipped rather than shown as "up next" — a finished
  /// session is not something the user still has to do, and offering it as the
  /// next thing would send them back to work they already closed out.
  _Highlight? _highlight(Map<String, TaskStatus> statusById) {
    final pending =
        widget.todaySlots
            .where((s) => statusById[s.taskId] != TaskStatus.completed)
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));

    for (final slot in pending) {
      // Sorted by start, so the first slot straddling `now` is the live one and
      // the first slot starting after `now` is the soonest — either way the
      // first match wins and the scan can stop.
      if (!slot.start.isAfter(_now) && slot.end.isAfter(_now)) {
        return _Highlight(slot, isNow: true);
      }
      if (slot.start.isAfter(_now)) {
        return _Highlight(slot, isNow: false);
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // Count distinct tasks, not slots: a long task split into three sessions is
    // still one thing to do, and reporting "3 tasks today" for it would be
    // misleading.
    final taskIdsToday = widget.todaySlots.map((s) => s.taskId).toSet();
    final total = taskIdsToday.length;

    final statusById = {for (final t in widget.tasks) t.id: t.status};
    final completed = taskIdsToday
        .where((id) => statusById[id] == TaskStatus.completed)
        .length;

    final minutesPlanned = widget.todaySlots.fold<int>(
      0,
      (sum, s) => sum + s.durationMinutes,
    );

    final highlight = _highlight(statusById);

    return SingleChildScrollView(
      // The bottom clears Enzo and the stacked ⋯/✨ buttons in the corners.
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 160),
      child: Column(
        children: [
          Text(
            DateFormat('EEEE, MMMM d').format(_now),
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 20),
          // Flip-clock style is on hold for revisiting later; reverted to a
          // plain live digital clock in the meantime.
          // FlipClock(
          //   hourText: DateFormat('hh').format(_now),
          //   minuteText: DateFormat('mm').format(_now),
          //   periodText: DateFormat('a').format(_now).toUpperCase(),
          // ),
          // 84 since 1 Dec (was 64). Scales down rather than wrap on a narrow
          // phone or at a large text size.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: RichText(
              text: TextSpan(
                children: [
                  TextSpan(
                    text: DateFormat('h:mm').format(_now),
                    style: AppType.clock(
                      size: 84,
                      height: 1.0,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  TextSpan(
                    text: ' ${DateFormat('a').format(_now)}',
                    style: AppType.hero(
                      size: 28,
                      weight: FontWeight.w500,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (widget.attention != null) ...[
            const SizedBox(height: 24),
            widget.attention!,
            const SizedBox(height: 12),
          ] else
            const SizedBox(height: 32),
          // Only on a day with sessions. An empty day used to show three zero
          // tiles, an empty ring and "Nothing scheduled today": the same
          // nothing, three times. The day-state card below says it once.
          if (total > 0) ...[
            _TodayCard(
              total: total,
              completed: completed,
              minutesPlanned: minutesPlanned,
            ),
            const SizedBox(height: 12),
          ],
          // Always one card in this position, whatever the day looks like, so
          // a quiet day never reads as a page that failed to load.
          if (highlight != null)
            _UpNextCard(highlight: highlight, now: _now)
          else
            _DayStateCard(
              hasSlots: widget.todaySlots.isNotEmpty,
              unplannedCount: widget.unplannedCount,
            ),
          // Only alongside a live session: the empty-day card already carries
          // the unplanned count, and showing both would state it twice.
          if (highlight != null && widget.unplannedCount > 0) ...[
            const SizedBox(height: 12),
            _UnplannedHint(count: widget.unplannedCount),
          ],
        ],
      ),
    );
  }
}

String _durationLabel(int minutes) {
  if (minutes == 0) return '—';
  if (minutes < 60) return '${minutes}m';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '${h}h' : '${h}h ${m}m';
}

const _tabular = [FontFeature.tabularFigures()];

/// A card's own title, as on Insights.
TextStyle? _cardTitle(ThemeData theme) => theme.textTheme.titleMedium?.copyWith(
  fontSize: AppSize.body,
  fontWeight: FontWeight.w600,
);

/// A slot plus the framing it earned — running now, or still ahead.
///
/// Bundled together because the two cases differ only in wording and accent;
/// handing the card a bare slot would force it to re-derive against the clock
/// what the lookup already worked out.
class _Highlight {
  const _Highlight(this.slot, {required this.isNow});

  final ScheduledSlotDto slot;
  final bool isNow;
}

/// The day in one card: how much is done, as a lead figure over a true-ratio
/// bar, with the planned time and what's left under it. Built like Insights'
/// Finishing card, so the two pages read as one app.
///
/// Replaces three icon tiles (Tasks today / Completed / Planned) and a
/// progress ring that repeated the same two numbers as a percentage.
class _TodayCard extends StatelessWidget {
  const _TodayCard({
    required this.total,
    required this.completed,
    required this.minutesPlanned,
  });

  final int total;
  final int completed;
  final int minutesPlanned;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ratio = total == 0 ? 0.0 : completed / total;
    final left = total - completed;
    return SurfacePanel(
      key: const ValueKey('today-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Today', style: _cardTitle(theme)),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '$completed of $total',
                key: const ValueKey('today-figure'),
                style: AppType.hero(
                  size: 30,
                  color: scheme.onSurface,
                  features: _tabular,
                ).copyWith(height: 1),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text(
                    total == 1 ? 'task done' : 'tasks done',
                    style: mutedStyle(theme),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Animated toward the new value: finishing a task is the one event
          // on this page worth marking.
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: ratio),
            duration: const Duration(milliseconds: 600),
            curve: Curves.easeOutCubic,
            builder: (context, v, _) => ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: v,
                minHeight: 10,
                backgroundColor: scheme.onSurface.withValues(alpha: 0.08),
                valueColor: AlwaysStoppedAnimation(scheme.primary),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(
                '${_durationLabel(minutesPlanned)} planned',
                style: mutedStyle(theme, size: 12),
              ),
              const Spacer(),
              Text(
                left == 0 ? 'All done' : '$left to go',
                style: mutedStyle(theme, size: 12),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Nudge toward planning, shown only when tasks are sitting without a slot.
///
/// Necessary because the user no longer picks a day for a task: without this
/// the dashboard would read "0 tasks today" while several tasks waited
/// invisibly to be placed.
class _UnplannedHint extends StatelessWidget {
  const _UnplannedHint({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SurfacePanel(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Row(
        children: [
          Icon(Icons.auto_awesome, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              count == 1
                  ? '1 task is waiting for a time slot.'
                  : '$count tasks are waiting for a time slot.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

/// What the user should have in hand right now.
///
/// The Today card answers "how much is there"; this answers "what next",
/// which on a scheduling app is the question the home screen exists to settle.
class _UpNextCard extends StatelessWidget {
  const _UpNextCard({required this.highlight, required this.now});

  final _Highlight highlight;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final slot = highlight.slot;
    final accent = CategoryPalette.of(context, slot.category);

    // The category colour runs down the left edge, as on the timeline's
    // cards. A live session also carries it on its border, with the beam
    // running along that edge ending in Enzo's orange; an upcoming one keeps
    // the faint edge and stays quieter than work actually in progress.
    return LiveBeam(
      radius: kPanelRadius,
      active: highlight.isNow,
      colorFrom: kNowAccent,
      colorTo: accent,
      child: SurfacePanel(
        padding: const EdgeInsets.fromLTRB(16, 16, 18, 16),
        borderColor: highlight.isNow ? accent.withValues(alpha: 0.55) : null,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 4,
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      highlight.isNow ? 'Happening now' : 'Up next',
                      style: mutedStyle(
                        theme,
                        size: AppSize.footnote,
                      )?.copyWith(fontWeight: FontWeight.w500),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      slot.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.cardTitle(
                        size: AppSize.title,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${DateFormat('h:mm').format(slot.start)} – '
                      '${DateFormat('h:mm a').format(slot.end)}'
                      '  ·  ${_durationLabel(slot.durationMinutes)}',
                      style: mutedStyle(theme),
                    ),
                  ],
                ),
              ),
              // Only a running session has a meaningful countdown; for a future
              // one the start time already says everything.
              if (highlight.isNow) ...[
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _remainingLabel(slot.end.difference(now)),
                      style: AppType.hero(
                        size: AppSize.headline,
                        color: theme.colorScheme.onSurface,
                        features: _tabular,
                      ),
                    ),
                    Text('left', style: mutedStyle(theme, size: 12)),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "left on the clock" for the running session, floored at zero so an overrun
/// reads as `0m` rather than a negative count.
String _remainingLabel(Duration remaining) {
  final minutes = remaining.inMinutes;
  if (minutes <= 0) return '0m';
  return _durationLabel(minutes);
}

/// What stands in for the "up next" card when there is no next session: either
/// the day was never filled, or everything on it is already closed out.
///
/// The two cases are deliberately worded apart. "Nothing scheduled" is a prompt
/// to go and plan something; "all wrapped up" is a result. Collapsing them into
/// one neutral empty state would tell a user who just finished their last task
/// the same thing it tells a user who has not started.
class _DayStateCard extends StatelessWidget {
  const _DayStateCard({required this.hasSlots, required this.unplannedCount});

  /// Whether today had any sessions at all, which is what separates a finished
  /// day from an unplanned one.
  final bool hasSlots;

  final int unplannedCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final headline = hasSlots
        ? "Today's work is done"
        : 'Nothing scheduled today';

    final String detail;
    if (unplannedCount > 0) {
      detail = unplannedCount == 1
          ? '1 task is waiting for a time slot.'
          : '$unplannedCount tasks are waiting for a time slot.';
    } else if (hasSlots) {
      detail = 'Nothing left on the schedule.';
    } else {
      detail = 'Add a task and the scheduler will place it for you.';
    }

    return SurfacePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            headline,
            style: AppType.cardTitle(
              size: AppSize.title,
              color: theme.colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 6),
          Text(detail, style: mutedStyle(theme, size: AppSize.body)),
        ],
      ),
    );
  }
}

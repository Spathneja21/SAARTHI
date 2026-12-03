import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/api/backend_time.dart';
import '../../../core/api/dto/behavior_profile_dto.dart';
import '../../../core/api/dto/energy_curve_dto.dart';
import '../../../core/api/dto/ml_status_dto.dart';
import '../../../core/api/dto/task_dto.dart';
import '../../../shared/theme/typography.dart';
import '../../../shared/theme/accents.dart';
import '../../../shared/theme/category_palette.dart';
import '../../../shared/widgets/surface_panel.dart';
import 'energy_curve_card.dart';

/// What the server has worked out about how the user works, plus this week's
/// finished tasks from the app's own list.
///
/// The screen answers one question, "how do I work?", in its first sentence
/// (the finding under the title), and every card under it is the evidence
/// for one part of that sentence: how much gets finished, when, this week,
/// what gets in the way, how good the estimates are, and how far the planner
/// is from learning the user.
///
/// The profile (`UserBehaviorProfile`) is a nightly aggregate whose averages
/// start at zero, so a naive rendering tells a new user that their estimates
/// are perfect. Each card states what it would take to earn a number instead
/// of showing a made-up one, and a figure that is clearly broken (an average
/// skewed by one task left running for weeks) is said to be so.
class InsightsPage extends StatelessWidget {
  const InsightsPage({
    super.key,
    required this.profile,
    required this.measuredTaskCount,
    required this.isLoading,
    required this.error,
    required this.onRefresh,
    required this.onRetry,
    this.tasks = const [],
    this.modelStatus,
    this.energyCurve,
    this.now,
  });

  /// The planner's energy-by-hour curve; its card is omitted when absent.
  final EnergyCurveDto? energyCurve;

  final BehaviorProfileDto? profile;

  /// The user's tasks (`TaskStore`), for this week's finished ones.
  final List<TaskDto> tasks;

  /// Which prediction source the backend is using; the card is omitted when
  /// this could not be fetched.
  final MlStatusDto? modelStatus;

  /// Completed tasks that actually have a measured duration, from `TaskStore`.
  /// The profile's mean estimation error is `0.0` when that set is empty, so
  /// this is the denominator the backend used, recounted client-side.
  final int measuredTaskCount;

  final bool isLoading;
  final String? error;
  final Future<void> Function() onRefresh;
  final VoidCallback onRetry;

  /// IST wall clock; for tests.
  final DateTime? now;

  /// Below this many measured tasks, the estimation figure is an anecdote.
  static const int minMeasuredTasks = 3;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final at = now ?? istNow();
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        // Pull to refresh works even when the content is short (the empty
        // state), and the last card scrolls clear of Enzo's button.
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 140),
        children: [
          _TitleRow(updated: p?.lastUpdated, finding: _finding(p)),
          const SizedBox(height: 20),
          ..._body(context, p, at),
        ],
      ),
    );
  }

  /// The one sentence the screen leads with, built from the same figures the
  /// cards show (never typed separately), or null when there is nothing yet.
  static String? _finding(BehaviorProfileDto? p) {
    if (p == null || p.isEmpty) return null;
    final done = p.totalTasksCompleted;
    final added = p.totalTasksCreated;
    final peak = p.hasPeakFocus && p.peakFocusEndHour != null
        ? '${_hour(p.peakFocusHourStart!)} and ${_hour(p.peakFocusEndHour!)}'
        : null;
    final head = done == 0
        ? 'None of the $added tasks you\'ve added is finished yet'
        : 'You\'ve finished $done of the $added tasks you added';
    return peak == null || done == 0
        ? '$head.'
        : '$head, most of them between $peak.';
  }

  List<Widget> _body(BuildContext context, BehaviorProfileDto? p, DateTime at) {
    if (error != null && p == null) {
      return [
        _Message(
          title: 'Couldn\'t load your insights',
          detail: error!,
          action: TextButton(
            onPressed: onRetry,
            child: const Text('Try again'),
          ),
        ),
      ];
    }
    if (p == null) {
      return [
        _Message(
          title: isLoading ? 'Working it out…' : 'Nothing to show yet',
          detail: isLoading
              ? 'Reading your history.'
              : 'Pull down to try again.',
        ),
      ];
    }
    final week = _ThisWeekCard(tasks: tasks, now: at);
    // With no tasks at all every figure is a seeded default: one honest
    // sentence, and this week's (empty) chart so the frame is in place.
    if (p.isEmpty) {
      return [
        const _Message(
          title: 'Nothing to learn from yet',
          detail:
              'Finish a few tasks and Saarthi starts spotting your '
              'patterns here: when you work best, what you put off, how long '
              'things really take.',
        ),
        const SizedBox(height: 18),
        week,
      ];
    }
    return [
      _FinishingCard(profile: p),
      const SizedBox(height: 18),
      week,
      if (energyCurve != null) ...[
        const SizedBox(height: 18),
        EnergyCurveCard(
          curve: energyCurve!,
          now: at,
          focusStart: p.hasPeakFocus ? p.peakFocusHourStart : null,
          focusEnd: p.hasPeakFocus ? p.peakFocusEndHour : null,
        ),
      ],
      const SizedBox(height: 18),
      _InTheWayCard(profile: p),
      const SizedBox(height: 18),
      _EstimatesCard(
        profile: p,
        measured: measuredTaskCount,
        minMeasured: minMeasuredTasks,
      ),
      if (modelStatus != null) ...[
        const SizedBox(height: 18),
        _ModelCard(status: modelStatus!),
      ],
    ];
  }
}

/// 12-hour label for an hour of day ("4 PM").
String _hour(int hour) =>
    DateFormat('h a').format(DateTime(2000, 1, 1, hour % 24));

TextStyle? _cardTitle(ThemeData theme) => theme.textTheme.titleMedium?.copyWith(
  fontSize: 15,
  fontWeight: FontWeight.w600,
);

const _tabular = [FontFeature.tabularFigures()];

/// "Insights", when the profile was computed, and the finding.
///
/// The time is absolute, never "x hours ago": backend times are IST wall
/// clock flagged as local, so subtracting them from `DateTime.now()` is only
/// right on a device set to IST.
class _TitleRow extends StatelessWidget {
  const _TitleRow({required this.updated, required this.finding});

  final DateTime? updated;
  final String? finding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  'Insights',
                  style: AppType.hero(
                    size: 22,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ),
            if (updated != null)
              Text(
                'Updated ${DateFormat('d MMM, h:mm a').format(updated!)}',
                style: mutedStyle(theme, size: 12),
              ),
          ],
        ),
        if (finding != null) ...[
          const SizedBox(height: 6),
          Text(
            finding!,
            key: const ValueKey('insights-finding'),
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 14,
              height: 1.4,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.82),
            ),
          ),
        ],
      ],
    );
  }
}

/// How much of what gets added is finished: the screen's lead figure.
class _FinishingCard extends StatelessWidget {
  const _FinishingCard({required this.profile});

  final BehaviorProfileDto profile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final added = profile.totalTasksCreated;
    final done = profile.totalTasksCompleted;
    final dropped = profile.totalTasksAbandoned;
    // Computed from the parts shown, so the three figures always add up.
    final open = (added - done - dropped).clamp(0, added);
    final ratio = added == 0 ? 0.0 : done / added;
    return SurfacePanel(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Finishing', style: _cardTitle(theme)),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${(ratio * 100).round()}%',
                key: const ValueKey('completion-figure'),
                style: AppType.hero(
                  size: 30,
                  color: theme.colorScheme.onSurface,
                  features: _tabular,
                ).copyWith(height: 1),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text(
                    'of the tasks you add get finished',
                    style: mutedStyle(theme, size: 13),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // The true ratio, both ends labelled.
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
              Text('$done finished', style: mutedStyle(theme, size: 12)),
              const Spacer(),
              Text('$added added', style: mutedStyle(theme, size: 12)),
            ],
          ),
          const SizedBox(height: 14),
          Divider(height: 1, color: scheme.onSurface.withValues(alpha: 0.08)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _Figure(label: 'Still open', value: open),
              ),
              Expanded(
                child: _Figure(label: 'Dropped', value: dropped),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.value});

  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: mutedStyle(theme, size: 12)),
        const SizedBox(height: 2),
        Text(
          '$value',
          style: theme.textTheme.titleLarge?.copyWith(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            fontFeatures: _tabular,
          ),
        ),
      ],
    );
  }
}

/// Tasks finished on each day of this week (Monday to Sunday, the same week
/// the timeline's strip shows), from the app's task list. Tap a day to see
/// what was finished.
class _ThisWeekCard extends StatefulWidget {
  const _ThisWeekCard({required this.tasks, required this.now});

  final List<TaskDto> tasks;
  final DateTime now;

  @override
  State<_ThisWeekCard> createState() => _ThisWeekCardState();
}

class _ThisWeekCardState extends State<_ThisWeekCard> {
  /// 0 = Monday. Starts on today.
  late int _day = widget.now.weekday - 1;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final today = DateTime(widget.now.year, widget.now.month, widget.now.day);
    final monday = today.subtract(Duration(days: today.weekday - 1));
    final byDay = List.generate(7, (_) => <TaskDto>[]);
    for (final t in widget.tasks) {
      final at = t.completedAt;
      if (t.status != TaskStatus.completed || at == null) continue;
      final d = DateTime(at.year, at.month, at.day).difference(monday).inDays;
      if (d >= 0 && d < 7) byDay[d].add(t);
    }
    // The total is the sum of the bars, so the two never disagree.
    final total = byDay.fold<int>(0, (n, l) => n + l.length);
    final todayIndex = today.weekday - 1;
    final picked = byDay[_day];
    final pickedDate = monday.add(Duration(days: _day));

    return SurfacePanel(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(child: Text('This week', style: _cardTitle(theme))),
              Text(
                total == 0 ? 'Nothing finished yet' : '$total finished',
                key: const ValueKey('week-total'),
                style: mutedStyle(
                  theme,
                  size: 13,
                )?.copyWith(fontFeatures: _tabular),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 200,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: _DayColumn(
                      date: monday.add(Duration(days: i)),
                      count: byDay[i].length,
                      top: byDay
                          .map((l) => l.length)
                          .fold<int>(3, (a, b) => a > b ? a : b),
                      selected: i == _day,
                      isToday: i == todayIndex,
                      isFuture: i > todayIndex,
                      onTap: () => setState(() => _day = i),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: scheme.onSurface.withValues(alpha: 0.08)),
          const SizedBox(height: 10),
          // What was finished on the picked day.
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: Column(
              key: ValueKey('week-day-$_day'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _day == todayIndex
                      ? 'Today'
                      : DateFormat('EEEE d MMM').format(pickedDate),
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                if (picked.isEmpty)
                  Text(
                    _day > todayIndex ? 'Still to come.' : 'Nothing finished.',
                    style: mutedStyle(theme, size: 13),
                  )
                else
                  for (final t in picked.take(5))
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Row(
                        children: [
                          Icon(
                            Icons.check_rounded,
                            size: 16,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              t.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                          Text(
                            DateFormat('h:mm a').format(t.completedAt!),
                            style: mutedStyle(
                              theme,
                              size: 12,
                            )?.copyWith(fontFeatures: _tabular),
                          ),
                        ],
                      ),
                    ),
                if (picked.length > 5)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'and ${picked.length - 5} more',
                      style: mutedStyle(theme, size: 12),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One day: its count over a bar scaled to the week's top, the weekday under.
class _DayColumn extends StatelessWidget {
  const _DayColumn({
    required this.date,
    required this.count,
    required this.top,
    required this.selected,
    required this.isToday,
    required this.isFuture,
    required this.onTap,
  });

  final DateTime date;
  final int count;

  /// The scale's top: the week's largest count, at least 3 so one task
  /// doesn't fill the chart.
  final int top;
  final bool selected;
  final bool isToday;
  final bool isFuture;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = scheme.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      label:
          '${DateFormat('EEEE').format(date)}, $count finished'
          '${isToday ? ', today' : ''}',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  // Room above the bar for its count.
                  final full = box.maxHeight - 26;
                  final h = count == 0 ? 0.0 : full * count / top;
                  return Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (count > 0)
                        Text(
                          '$count',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            fontFeatures: _tabular,
                            color: selected ? ink : ink.withValues(alpha: 0.7),
                          ),
                        ),
                      const SizedBox(height: 4),
                      TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: h),
                        duration: const Duration(milliseconds: 500),
                        curve: Curves.easeOutCubic,
                        builder: (context, v, _) => Container(
                          width: 26,
                          // A zero is a flat mark on the baseline, not a bar.
                          height: count == 0 ? 2 : v.clamp(4, full),
                          decoration: BoxDecoration(
                            color: count == 0
                                ? ink.withValues(alpha: isFuture ? 0.08 : 0.16)
                                : scheme.primary.withValues(
                                    alpha: selected ? 1 : 0.42,
                                  ),
                            borderRadius: BorderRadius.vertical(
                              top: Radius.circular(count == 0 ? 1 : 4),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Text(
              DateFormat('EEE').format(date),
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: selected || isToday
                    ? FontWeight.w600
                    : FontWeight.w500,
                color: isFuture
                    ? ink.withValues(alpha: 0.45)
                    : selected
                    ? ink
                    : ink.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: 3),
            // Today's mark, Enzo's orange: the app's "now" colour, as in the
            // timeline's week strip.
            Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(
                color: isToday ? kNowAccent : Colors.transparent,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Friction (pushed back, rescheduled, skipped, per task) with the category
/// put off most as its headline.
class _InTheWayCard extends StatelessWidget {
  const _InTheWayCard({required this.profile});

  final BehaviorProfileDto profile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final category = profile.hasProcrastinationSignal
        ? profile.mostProcrastinatedCategory
        : null;

    if (profile.hasNoFriction) {
      return SurfacePanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('What gets in the way', style: _cardTitle(theme)),
            const SizedBox(height: 6),
            Text(
              'Nothing so far: you\'ve never pushed back, rescheduled or '
              'skipped a task.',
              style: mutedStyle(theme, size: 13),
            ),
          ],
        ),
      );
    }

    final rows = [
      ('Pushed back', profile.avgProcrastinationCount),
      ('Rescheduled', profile.avgRescheduleCount),
      ('Skipped', profile.avgSkipCount),
    ];
    // One scale for the three: once per task, or the largest if higher.
    final top = rows.map((r) => r.$2).fold<double>(1, (a, b) => a > b ? a : b);
    final worst = rows.reduce((a, b) => b.$2 > a.$2 ? b : a).$1;

    return SurfacePanel(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('What gets in the way', style: _cardTitle(theme)),
          if (category != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: CategoryPalette.of(context, category),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${category.label} is what you put off most.',
                    style: theme.textTheme.bodyMedium?.copyWith(fontSize: 14),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          for (final (label, value) in rows) ...[
            Row(
              children: [
                Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
                Text(
                  '${value.toStringAsFixed(1)}× per task',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: label == worst
                        ? FontWeight.w600
                        : FontWeight.w500,
                    fontFeatures: _tabular,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            // Thin and grey; the largest in ink.
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: value / top,
                minHeight: 3,
                backgroundColor: scheme.onSurface.withValues(alpha: 0.06),
                valueColor: AlwaysStoppedAnimation(
                  label == worst
                      ? scheme.onSurface.withValues(alpha: 0.85)
                      : scheme.onSurface.withValues(alpha: 0.35),
                ),
              ),
            ),
            if (label != rows.last.$1) const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}

/// How long tasks really take against the estimate.
class _EstimatesCard extends StatelessWidget {
  const _EstimatesCard({
    required this.profile,
    required this.measured,
    required this.minMeasured,
  });

  final BehaviorProfileDto profile;
  final int measured;
  final int minMeasured;

  /// Past this, the average is skewed by a task left "in progress" for days
  /// (one marked done weeks after it was started) rather than describing how
  /// long work takes.
  static const _plausibleMinutes = 8 * 60;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = profile.avgEstimationErrorMinutes;
    final m = error.abs().round();

    final String? figure;
    final String detail;
    if (measured < minMeasured) {
      figure = null;
      // The instruction that produces the data: only a task that went
      // through "in progress" (the Start action) gets a measured duration.
      detail =
          'Start a task when you begin it, and Saarthi can compare your '
          'estimate with the real time. $measured of $minMeasured timed so far.';
    } else if (m > _plausibleMinutes) {
      figure = null;
      detail =
          'Not reliable yet: a task marked done long after it was '
          'started throws the average off. It settles as you time more tasks.';
    } else if (error >= 0.5) {
      figure = '+$m min';
      detail =
          'Tasks run about $m min longer than you plan, across '
          '$measured timed tasks.';
    } else if (error <= -0.5) {
      figure = '−$m min';
      detail =
          'Tasks finish about $m min sooner than you plan, across '
          '$measured timed tasks.';
    } else {
      figure = 'On time';
      detail =
          'Your estimates land within a minute on average, across '
          '$measured timed tasks.';
    }

    return SurfacePanel(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(child: Text('Your estimates', style: _cardTitle(theme))),
              Text(
                figure ?? '—',
                key: const ValueKey('estimate-figure'),
                style: theme.textTheme.titleLarge?.copyWith(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  fontFeatures: _tabular,
                  color: figure == null
                      ? theme.colorScheme.onSurface.withValues(alpha: 0.4)
                      : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(detail, style: mutedStyle(theme, size: 13)),
        ],
      ),
    );
  }
}

/// How far the planner is from a model trained on this user.
class _ModelCard extends StatelessWidget {
  const _ModelCard({required this.status});

  final MlStatusDto status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (status.isPersonal) {
      final n = status.trainedOnSamples;
      return SurfacePanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Planning', style: _cardTitle(theme)),
            const SizedBox(height: 6),
            Text(
              // The sample count is the model's, which can be more than
              // this account's tasks, so it isn't called "yours".
              n == null
                  ? 'Saarthi predicts with a model trained on finished, '
                        'skipped and dropped tasks. It retrains every week.'
                  : 'Saarthi predicts with a model trained on $n finished, '
                        'skipped and dropped tasks. It retrains every week.',
              style: mutedStyle(theme, size: 13),
            ),
          ],
        ),
      );
    }
    final need = status.minSamples;
    final have = status.resolvedTasks.clamp(0, need);
    return SurfacePanel(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(child: Text('Planning', style: _cardTitle(theme))),
              Text(
                'Learning',
                style: mutedStyle(
                  theme,
                  size: 13,
                )?.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'After $need finished, skipped or dropped tasks, Saarthi starts '
            'predicting which of your sessions will get done.',
            style: mutedStyle(theme, size: 13),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: need == 0 ? 0 : have / need,
              minHeight: 6,
              backgroundColor: scheme.onSurface.withValues(alpha: 0.08),
              valueColor: AlwaysStoppedAnimation(
                scheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(
                '$have so far',
                style: mutedStyle(
                  theme,
                  size: 12,
                )?.copyWith(fontFeatures: _tabular),
              ),
              const Spacer(),
              Text(
                '$need',
                style: mutedStyle(
                  theme,
                  size: 12,
                )?.copyWith(fontFeatures: _tabular),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One statement in a card, for the empty, loading and error states.
class _Message extends StatelessWidget {
  const _Message({required this.title, required this.detail, this.action});

  final String title;
  final String detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SurfacePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: _cardTitle(theme)),
          const SizedBox(height: 6),
          Text(detail, style: mutedStyle(theme, size: 13)),
          ?action,
        ],
      ),
    );
  }
}

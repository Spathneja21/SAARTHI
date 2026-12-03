import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../../core/api/dto/commitment_dto.dart';
import '../../../core/api/dto/slot_dto.dart';
import '../../../core/api/dto/task_dto.dart' show PriorityLevel, TaskStatus;
import '../../../core/data/models/sleep_pattern.dart';
import '../../../core/utils/time_utils.dart';
import '../../../shared/theme/typography.dart';
import '../../../shared/theme/palette.dart';
import '../../../shared/theme/accents.dart';
import '../../../shared/theme/category_palette.dart';
import '../../../shared/theme/shapes.dart';

/// The day, drawn as a 24-hour column.
///
/// Three layers sit on the hour grid:
///
///   1. **Fixed commitments** — solid blue blocks. Immovable; the scheduler
///      works around them.
///   2. **Scheduled task sessions** — surface cards with a category accent.
///      These are what CP-SAT placed, and they are the reason this view now
///      shows real blocks: tasks used to be drawn as zero-height markers at
///      their deadline, so duration and placement were invisible.
///   3. **The now line**, when viewing today.
///
/// A single task can own several blocks. CP-SAT splits anything longer than its
/// focus limit into multiple sessions sharing a `taskId`, which is why blocks
/// are keyed by `slotId` and labelled "session n of m".
class TimelineView extends StatefulWidget {
  const TimelineView({
    super.key,
    required this.selectedDate,
    required this.scrollRequest,
    required this.commitmentsForDate,
    required this.slotsForDate,
    required this.isDayLoaded,
    required this.onDayNeeded,
    required this.onVisibleDateChanged,
    required this.onSlotTap,
    required this.onSlotLongPress,
    this.onSlotMoved,
    this.isProposed,
    this.deadlinesForDate,
  });

  /// Tasks due on a day, drawn as red lines at their deadline.
  final List<TimelineDeadline> Function(DateTime)? deadlinesForDate;

  /// Pixels per hour. Raised from 76 to 110 (30 Nov 2026) so a one-hour
  /// session is a full card: time, a bold title, pills and its deadline.
  static const hourHeight = 110.0;

  /// Sessions the planner proposed and the user hasn't kept yet: drawn
  /// lighter, labelled "Proposed".
  final bool Function(String taskId)? isProposed;

  /// The day the rest of the screen is talking about — the week strip's
  /// selection. Changing it scrolls the timeline there; scrolling the timeline
  /// reports back through [onVisibleDateChanged].
  final DateTime selectedDate;

  /// Bumped by the parent every time the user asks to go somewhere.
  ///
  /// A date alone cannot express the request: `selectedDate` also changes as a
  /// *result* of scrolling, so reacting to it would have the timeline chasing
  /// the user's own drag — and tapping the day already in view, which is how
  /// you get back to now after scrolling around inside today, would look like
  /// no change at all.
  final int scrollRequest;

  /// Per-day lookups rather than plain lists. The timeline draws several dates
  /// at once now, so it cannot be handed the contents of a single one.
  final List<FixedCommitmentDto> Function(DateTime) commitmentsForDate;
  final List<ScheduledSlotDto> Function(DateTime) slotsForDate;

  /// Whether an empty result from [slotsForDate] means "nothing scheduled" or
  /// "not fetched yet".
  final bool Function(DateTime) isDayLoaded;

  /// Asked for any date drawn without data. Must be cheap and idempotent — it
  /// is called for every unloaded day the viewport touches, on every build.
  final void Function(DateTime) onDayNeeded;

  /// Fired when scrolling brings a different day under the top of the viewport.
  final void Function(DateTime) onVisibleDateChanged;

  /// Opens the actions for a session — start, done, skip.
  final void Function(ScheduledSlotDto slot) onSlotTap;

  /// Long-press goes straight to editing the task behind this block.
  ///
  /// Direct rather than via an intermediate pencil affordance: the gesture is
  /// already deliberate, so making the user aim at a second target afterwards
  /// only adds a step.
  final void Function(ScheduledSlotDto slot) onSlotLongPress;

  /// Long-press and drag: the session was dropped at [newStart] (an IST wall
  /// clock, snapped to [TimelineView.dragSnapMinutes]). A long-press that does
  /// not move still goes to [onSlotLongPress], so editing is unchanged.
  final void Function(ScheduledSlotDto slot, DateTime newStart)? onSlotMoved;

  static const dragSnapMinutes = 15;

  @override
  State<TimelineView> createState() => _TimelineViewState();
}

class _TimelineViewState extends State<TimelineView> {
  Timer? _minuteTicker;
  late ScrollController _scrollController;

  /// The date sitting at scroll offset zero.
  ///
  /// Fixed for the life of the widget, so an offset always denotes the same
  /// instant: earlier days live in the reverse sliver at negative offsets,
  /// later days in the centre sliver at positive ones.
  late DateTime _anchor;

  /// Marks the sliver owning offset zero. Everything before it is laid out
  /// upward, which is what lets the scroll run in both directions at once.
  final GlobalKey _centerKey = GlobalKey();

  /// The day currently under the top of the viewport.
  late DateTime _visibleDate;

  /// The session being dragged, and how far (in pixels) it has moved.
  String? _draggingSlotId;
  double _dragDy = 0;

  /// The drag so far, in whole snapped minutes.
  int get _dragMinutes {
    final raw = _dragDy / _hourHeight * 60;
    const snap = TimelineView.dragSnapMinutes;
    return (raw / snap).round() * snap;
  }

  static const int _timelineStartHour = 0;
  static const int _timelineEndHour = 23;
  static const double _labelWidth = 50;
  static const double _gapWidth = 14;
  static const double _hourHeight = TimelineView.hourHeight;

  /// The category rail beside each session, and the cards' corners.
  static const double _railWidth = 4;
  static const double _cardRadius = 20;

  /// How close (in minutes) a card's start or a marker line may come to an
  /// hour or half-hour label before that label is hidden to avoid a clash.
  static const int _labelClearance = 20;

  static const int _hoursPerDay = _timelineEndHour + 1 - _timelineStartHour;
  static const double _dayHeight = _hoursPerDay * _hourHeight;

  /// How far the timeline runs either side of the anchor.
  ///
  /// Bounded rather than genuinely endless: a year in each direction is beyond
  /// any real use, and a finite extent keeps the scroll position meaningful
  /// instead of leaving the bar permanently at nothing.
  static const int _daysEitherSide = 365;

  /// Fixed height of an hour / half-hour marker row.
  ///
  /// Fixed, rather than left to the label's text metrics, because the rule
  /// inside the row is centred vertically: only a known row height lets the
  /// line land on the exact minute offset. Previously the row took its height
  /// from the label, so every rule was drawn roughly 8px below the time it
  /// named and no block could line up with it.
  static const double _markerRowHeight = 18;

  /// Vertical space between two blocks that meet in time.
  ///
  /// Split evenly above and below each block, so a session ending at 18:00 and
  /// one starting at 18:00 both stop 1px short of the 18:00 rule. Small enough
  /// that each edge still reads as sitting on its line, wide enough that the
  /// two cards never look like one merged block.
  static const double _blockGap = 2;

  @override
  void initState() {
    super.initState();
    _anchor = _dateOnly(widget.selectedDate);
    _visibleDate = _anchor;
    _scrollController = ScrollController()..addListener(_onScroll);
    _minuteTicker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToCurrentTime();
    });
  }

  @override
  void didUpdateWidget(TimelineView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.scrollRequest != oldWidget.scrollRequest) {
      _scrollToDate(_dateOnly(widget.selectedDate));
    }
  }

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Days from the anchor to [date].
  ///
  /// Computed in UTC deliberately: a local-time difference spanning a
  /// daylight-saving change is 23 or 25 hours, and `inDays` would truncate that
  /// to the wrong day.
  int _indexOf(DateTime date) => DateTime.utc(
    date.year,
    date.month,
    date.day,
  ).difference(DateTime.utc(_anchor.year, _anchor.month, _anchor.day)).inDays;

  DateTime _dateAt(int index) =>
      DateTime(_anchor.year, _anchor.month, _anchor.day + index);

  double _offsetForDate(DateTime date) => _indexOf(date) * _dayHeight;

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    // Floor rather than truncate: offsets above the anchor are negative, and
    // truncation rounds those toward zero, which would report the whole day
    // before the anchor as the anchor itself.
    final index = (_scrollController.position.pixels / _dayHeight).floor();
    final date = _dateAt(index);
    if (isSameDate(date, _visibleDate)) return;
    setState(() => _visibleDate = date);
    widget.onVisibleDateChanged(date);
  }

  void _jumpClamped(double target) {
    final position = _scrollController.position;
    _scrollController.jumpTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  void _scrollToCurrentTime() {
    if (!_scrollController.hasClients) return;
    final now = DateTime.now();
    final minutesIn = (now.hour * 60 + now.minute) - _timelineStartHour * 60;
    // Jumped, not animated: the anchor is wherever the day happens to start, so
    // animating would fly the user through hours of empty grid to get here.
    _jumpClamped(
      _offsetForDate(_dateOnly(now)) + (minutesIn / 60) * _hourHeight - 200,
    );
  }

  void _scrollToDate(DateTime date) {
    if (!_scrollController.hasClients) return;
    final now = DateTime.now();
    // Today lands on the current hour, not on its 00:00. Tapping today is a
    // "take me back" gesture, and dropping the user at midnight would leave
    // them scrolling forward through the hours they had just left.
    final target = isSameDate(date, _dateOnly(now))
        ? _offsetForDate(date) +
              (((now.hour * 60 + now.minute) - _timelineStartHour * 60) / 60) *
                  _hourHeight -
              200
        : _offsetForDate(date);
    final position = _scrollController.position;
    _scrollController.animateTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _minuteTicker?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // Two lists sharing one viewport, split at `_centerKey`: the first is laid
    // out upward from offset zero and holds the days before the anchor, the
    // second downward from it. This is what makes the timeline continuous
    // across midnight without any jump-back trickery — there is no seam to
    // hide, because the scroll genuinely extends in both directions.
    return CustomScrollView(
      controller: _scrollController,
      center: _centerKey,
      slivers: [
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) => _dayColumn(theme, _dateAt(-(index + 1))),
            childCount: _daysEitherSide,
          ),
        ),
        SliverList(
          key: _centerKey,
          delegate: SliverChildBuilderDelegate(
            (context, index) => _dayColumn(theme, _dateAt(index)),
            childCount: _daysEitherSide,
          ),
        ),
      ],
    );
  }

  /// One day, drawn in its own coordinate space from 00:00 at the top.
  ///
  /// Every block positions itself by minutes-from-midnight, so giving each day
  /// its own fixed-height box leaves that arithmetic untouched no matter how
  /// far the user has scrolled.
  Widget _dayColumn(ThemeData theme, DateTime date) {
    final isDark = theme.brightness == Brightness.dark;
    final slots = widget.slotsForDate(date);
    final commitments = widget.commitmentsForDate(date);

    if (!widget.isDayLoaded(date)) {
      // Deferred to after the frame: asking during build would mutate the store
      // mid-layout. The store's own gate makes the repeat calls free.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onDayNeeded(date);
      });
    }

    final rangeStartMinute = _timelineStartHour * 60;
    final rangeEndMinute = (_timelineEndHour + 1) * 60;
    final now = DateTime.now();
    final isToday = isSameDate(date, _dateOnly(now));

    // Group sessions by task so a split task can say "1 of 3".
    final sessionsPerTask = <String, int>{};
    for (final s in slots) {
      sessionsPerTask[s.taskId] = (sessionsPerTask[s.taskId] ?? 0) + 1;
    }
    final orderedByTask = <String, List<String>>{};
    for (final s in [...slots]..sort((a, b) => a.start.compareTo(b.start))) {
      orderedByTask.putIfAbsent(s.taskId, () => []).add(s.slotId);
    }

    // Outlined in orange: what's running now, else the next session today.
    String? featured;
    if (isToday) {
      final open = [
        for (final s in slots)
          if (s.status != TaskStatus.completed && s.end.isAfter(now)) s,
      ]..sort((a, b) => a.start.compareTo(b.start));
      featured = open.firstOrNull?.slotId;
    }

    final deadlines = [
      for (final d
          in widget.deadlinesForDate?.call(date) ?? const <TimelineDeadline>[])
        if (isSameDate(d.at, date)) d,
    ];

    // The left column carries one time per thing: a session's own start
    // time stands beside its card, so hour labels anywhere along a card are
    // hidden, as are those a marker line's label would touch.
    final marks = <int>[
      for (final d in deadlines) d.at.hour * 60 + d.at.minute,
      if (isToday) now.hour * 60 + now.minute,
    ];
    bool labelHidden(int minute) =>
        slots.any(
          (s) =>
              minute >= s.startMinutes - _labelClearance &&
              minute <= s.endMinutes,
        ) ||
        marks.any((t) => (t - minute).abs() <= _labelClearance);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SizedBox(
        height: _dayHeight,
        child: Stack(
          // The midnight marker is centred on this box's very first row, so
          // half of it falls outside these bounds — and a Stack clips to its
          // bounds by default, which would slice the day label in two.
          clipBehavior: Clip.none,
          children: [
            for (
              int hour = _timelineStartHour;
              hour <= _timelineEndHour;
              hour++
            )
              _hourMarker(
                theme,
                isDark,
                hour,
                rangeStartMinute,
                date,
                hideLabel: hour != _timelineStartHour && labelHidden(hour * 60),
              ),
            for (final commitment in commitments)
              _buildCommitmentBlock(
                context,
                theme,
                commitment,
                rangeStartMinute,
                rangeEndMinute,
              ),
            for (final d in deadlines)
              _buildDeadlineLine(theme, d, rangeStartMinute),
            // Under the cards, so it never cuts through a title; it shows in
            // the gaps and beside them.
            if (isToday)
              _buildNowLine(
                theme,
                now.hour * 60 + now.minute,
                rangeStartMinute,
                rangeEndMinute,
              ),
            for (final slot in slots)
              _buildSessionBlock(
                context,
                theme,
                slot,
                rangeStartMinute,
                rangeEndMinute,
                sessionIndex:
                    (orderedByTask[slot.taskId]?.indexOf(slot.slotId) ?? 0) + 1,
                sessionCount: sessionsPerTask[slot.taskId] ?? 1,
                featured: slot.slotId == featured,
                hideStart:
                    isToday &&
                    (slot.startMinutes - (now.hour * 60 + now.minute)).abs() <=
                        _labelClearance,
              ),
          ],
        ),
      ),
    );
  }

  /// An hour rule — and at midnight, the day divider.
  ///
  /// There is no "24:00" any more: the next day's 00:00 occupies exactly that
  /// line. Midnight is therefore the only place a day boundary can announce
  /// itself, so it names the date rather than the hour. Without that a
  /// continuous scroll gives no clue which day is on screen.
  Widget _hourMarker(
    ThemeData theme,
    bool isDark,
    int hour,
    int rangeStartMinute,
    DateTime date, {
    bool hideLabel = false,
  }) {
    final isMidnight = hour == _timelineStartHour;
    final onSurface = theme.colorScheme.onSurface;
    return Positioned(
      top:
          _offsetForMinute((hour * 60) - rangeStartMinute) -
          _markerRowHeight / 2,
      left: 0,
      right: 0,
      height: _markerRowHeight,
      child: Row(
        children: [
          SizedBox(
            width: _labelWidth,
            child: Text(
              hideLabel
                  ? ''
                  : isMidnight
                  ? DateFormat('EEE d').format(date).toUpperCase()
                  : '${hour.toString().padLeft(2, '0')}:00',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: isMidnight ? FontWeight.w600 : null,
                color: onSurface.withValues(
                  alpha: isMidnight
                      ? (isDark ? 0.82 : 0.85)
                      : (isDark ? 0.5 : 0.6),
                ),
              ),
            ),
          ),
          const SizedBox(width: _gapWidth),
          Expanded(
            child: Container(
              height: isMidnight ? 1.5 : 1,
              color: onSurface.withValues(
                alpha: isMidnight
                    ? (isDark ? 0.22 : 0.26)
                    : (isDark ? 0.06 : 0.07),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Geometry shared by both block types, so a commitment and a session of the
  /// same length always line up exactly.
  ({double top, double height})? _blockGeometry(
    int startMinute,
    int endMinute,
    int rangeStartMinute,
    int rangeEndMinute,
  ) {
    final clampedStart = startMinute.clamp(rangeStartMinute, rangeEndMinute);
    final clampedEnd = endMinute.clamp(rangeStartMinute, rangeEndMinute);
    if (clampedEnd <= clampedStart) return null;

    // A block spans exactly its own minutes, less `_blockGap` shared evenly
    // between its two edges. The previous geometry inset each block by 4 top
    // and bottom, which opened an 8px trough between two sessions that touch in
    // time and left neither edge anywhere near the rule it was meant to meet.
    final top =
        _offsetForMinute(clampedStart - rangeStartMinute) + _blockGap / 2;
    final height =
        ((_offsetForMinute(clampedEnd - rangeStartMinute) -
                    _offsetForMinute(clampedStart - rangeStartMinute)) -
                _blockGap)
            .clamp(26.0, double.infinity);
    return (top: top, height: height);
  }

  /// Sleep is a quiet band rather than a solid block: it is the edge of the
  /// day, not something to do. A night is stored as two pieces either side of
  /// midnight, so each piece says which end of the night it is.
  Widget _buildSleepBlock(
    BuildContext context,
    ThemeData theme,
    FixedCommitmentDto piece,
    ({double top, double height}) geo,
  ) {
    final isDark = theme.brightness == Brightness.dark;
    final ink = theme.colorScheme.onSurface.withValues(alpha: 0.55);
    final String label;
    if (piece.endMinute >= 1440 && piece.startMinute > 0) {
      label = 'from ${piece.startTime.format(context)}';
    } else if (piece.startMinute == 0 && piece.endMinute < 1440) {
      label = 'until ${piece.endTime.format(context)}';
    } else {
      label =
          '${piece.startTime.format(context)} - ${piece.endTime.format(context)}';
    }
    return Positioned(
      top: geo.top,
      left: _labelWidth + _gapWidth + 4,
      right: 2,
      child: Container(
        height: geo.height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: isDark
              ? Colors.white.withValues(alpha: 0.04)
              : Palette.navy.withValues(alpha: 0.06),
          border: Border.all(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.08),
          ),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: geo.height < 40 ? 4 : 8,
        ),
        alignment: piece.startMinute == 0
            ? Alignment.bottomLeft
            : Alignment.topLeft,
        child: Row(
          children: [
            Icon(Icons.bedtime_outlined, size: 16, color: ink),
            const SizedBox(width: 6),
            Text(
              'Sleep',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: ink,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(color: ink),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCommitmentBlock(
    BuildContext context,
    ThemeData theme,
    FixedCommitmentDto commitment,
    int rangeStartMinute,
    int rangeEndMinute,
  ) {
    final geo = _blockGeometry(
      commitment.startMinute,
      commitment.endMinute,
      rangeStartMinute,
      rangeEndMinute,
    );
    if (geo == null) return const SizedBox.shrink();
    if (SleepPattern.isSleep(commitment)) {
      return _buildSleepBlock(context, theme, commitment, geo);
    }
    if (commitment.fromCalendar) {
      return _buildCalendarBlock(context, theme, commitment, geo);
    }

    final timeLabel =
        '${commitment.startTime.format(context)} - '
        '${commitment.endTime.format(context)}';

    return Positioned(
      top: geo.top,
      left: _labelWidth + _gapWidth + 4,
      right: 2,
      child: Container(
        height: geo.height,
        // Solid navy in both themes: fixed time, told apart from the
        // planner's white/orange cards (white on navy is 7.6:1).
        decoration: AppShapes.decoration(
          radius: _cardRadius,
          color: Palette.navy,
          side: BorderSide.none,
          shadows: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.12),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        padding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: geo.height < 40 ? 4 : 8,
        ),
        // Text a step up from the session cards (1 Dec). The two-line layout
        // needs ~61pt with padding, so shorter blocks use one line.
        child: geo.height < 62
            ? Row(
                children: [
                  Expanded(
                    child: Text(
                      commitment.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                        fontSize: geo.height < 32 ? 13 : AppSize.body,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (geo.height >= 32) ...[
                    const SizedBox(width: 8),
                    Text(
                      timeLabel,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    commitment.title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: AppSize.headline,
                      color: Colors.white,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    timeLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: Colors.white.withValues(alpha: 0.9),
                      fontSize: AppSize.footnote,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
      ),
    );
  }

  /// An event from the phone's calendar: a tinted, outlined card, so it
  /// reads as "from your calendar" rather than the solid navy of the user's
  /// own fixed schedule. Not tappable: it is changed in the calendar app.
  Widget _buildCalendarBlock(
    BuildContext context,
    ThemeData theme,
    FixedCommitmentDto block,
    ({double top, double height}) geo,
  ) {
    final isDark = theme.brightness == Brightness.dark;
    final ink = isDark ? Palette.skyBright : Palette.navy;
    final timeLabel =
        '${block.startTime.format(context)} - ${block.endTime.format(context)}';
    final compact = geo.height < 62;
    final title = Text(
      block.title,
      style: theme.textTheme.bodyMedium?.copyWith(
        fontWeight: FontWeight.w600,
        color: ink,
        fontSize: compact
            ? (geo.height < 32 ? 13 : AppSize.body)
            : AppSize.headline,
        height: geo.height < 32 ? 1.1 : null,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final time = Text(
      timeLabel,
      style: theme.textTheme.labelSmall?.copyWith(
        color: ink.withValues(alpha: 0.85),
        fontSize: compact ? 12 : AppSize.footnote,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    return Positioned(
      top: geo.top,
      left: _labelWidth + _gapWidth + 4,
      right: 2,
      child: Semantics(
        label: 'Calendar event: ${block.title}, $timeLabel',
        excludeSemantics: true,
        child: Container(
          height: geo.height,
          decoration: AppShapes.decoration(
            radius: _cardRadius,
            // Opaque, so the hour lines don't show through.
            color: Color.alphaBlend(
              ink.withValues(alpha: isDark ? 0.14 : 0.10),
              theme.scaffoldBackgroundColor,
            ),
            side: BorderSide(
              color: ink.withValues(alpha: isDark ? 0.55 : 0.45),
              width: 1.2,
            ),
          ),
          // A 15-minute event is ~27pt tall: no vertical padding, or the
          // title's descenders get cut off.
          padding: EdgeInsets.symmetric(
            horizontal: 12,
            vertical: geo.height < 32 ? 0 : (geo.height < 40 ? 4 : 8),
          ),
          child: compact
              ? Row(
                  children: [
                    if (geo.height >= 24) ...[
                      Icon(Icons.event_outlined, size: 15, color: ink),
                      const SizedBox(width: 6),
                    ],
                    Expanded(child: title),
                    if (geo.height >= 32) ...[const SizedBox(width: 8), time],
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.event_outlined, size: 17, color: ink),
                        const SizedBox(width: 6),
                        Expanded(child: title),
                      ],
                    ),
                    const SizedBox(height: 2),
                    time,
                  ],
                ),
        ),
      ),
    );
  }

  /// A work session the scheduler placed: a solid, bold card.
  ///
  /// Filled with its category's colour (3 Dec 2026) so the kind of work reads
  /// at a glance. The session happening now, or else the next one today, is
  /// [featured]: it keeps its colour and gets an outline and a "Now"/"Next"
  /// badge in Enzo's orange, the app's "now" colour. Fixed commitments stay
  /// navy, so what can't move is still told apart from what the planner
  /// placed.
  Widget _buildSessionBlock(
    BuildContext context,
    ThemeData theme,
    ScheduledSlotDto slot,
    int rangeStartMinute,
    int rangeEndMinute, {
    required int sessionIndex,
    required int sessionCount,
    required bool featured,
    bool hideStart = false,
  }) {
    final geo = _blockGeometry(
      slot.startMinutes,
      slot.endMinutes,
      rangeStartMinute,
      rangeEndMinute,
    );
    if (geo == null) return const SizedBox.shrink();

    final isDark = theme.brightness == Brightness.dark;
    final accent = CategoryPalette.of(context, slot.category);
    final isDone = slot.status == TaskStatus.completed;
    final isRunning = slot.status == TaskStatus.inProgress;
    // "On hold": the server stopped stretching a session nobody answered
    // "Did you finish?" for, and is waiting to ask again (intents.md /MODIFY).
    final isOnHold = slot.status == TaskStatus.paused;
    final isProposed = widget.isProposed?.call(slot.taskId) ?? false;
    final highlighted = featured && !isDone && !isProposed;
    final badge = !highlighted
        ? null
        : slot.start.isAfter(DateTime.now())
        ? 'Next'
        : 'Now';

    final dragging = _draggingSlotId == slot.slotId;
    final shift = Duration(minutes: dragging ? _dragMinutes : 0);
    final start = slot.start.add(shift);
    final end = slot.end.add(shift);
    // Done sessions are history; only open ones can be dragged.
    final canDrag = widget.onSlotMoved != null && !isDone;

    // Filled with the category's colour, so the kind of work reads at a
    // glance. Exceptions: a proposal is a light outline until it's kept; a
    // finished one fades to a wash.
    final solid = !isProposed && !isDone;
    final card = isProposed
        ? theme.colorScheme.surface.withValues(alpha: 0.55)
        : isDone
        ? Color.alphaBlend(
            accent.withValues(alpha: isDark ? 0.28 : 0.22),
            theme.scaffoldBackgroundColor,
          )
        : accent;
    final ink = solid
        ? CategoryPalette.onFill(context)
        : theme.colorScheme.onSurface.withValues(alpha: isDone ? 0.55 : 1);

    // Statuses worth a pill of their own, most important first.
    final notes = <(String, Key?)>[
      if (isProposed)
        ('Proposed · tap to keep or change', const ValueKey('proposed'))
      else if (isOnHold)
        ('On hold — did you finish?', const ValueKey('on-hold'))
      else if (isRunning)
        ('In progress', null),
      if (sessionCount > 1) ('Session $sessionIndex of $sessionCount', null),
    ];

    final top = geo.top + (dragging ? _offsetForMinute(_dragMinutes) : 0);
    return Positioned(
      top: top,
      left: 0,
      right: 0,
      height: geo.height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Start time, bold, beside the card (the hour label it would
          // collide with is hidden — see _labelHidden). Hidden itself when
          // the now pill sits on it.
          SizedBox(
            width: _labelWidth,
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                hideStart ? '' : _hhmm(start),
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.onSurface.withValues(
                    alpha: isDone ? 0.4 : 0.9,
                  ),
                ),
              ),
            ),
          ),
          // The rail: the session's length, in its category colour.
          Container(
            width: _railWidth,
            margin: const EdgeInsets.only(right: _gapWidth - _railWidth + 4),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: isDone ? 0.35 : 1),
              borderRadius: BorderRadius.circular(_railWidth / 2),
            ),
          ),
          Expanded(
            child: GestureDetector(
              key: ValueKey('slot-${slot.slotId}'),
              onLongPressStart: (_) {
                HapticFeedback.selectionClick();
                setState(() {
                  _draggingSlotId = slot.slotId;
                  _dragDy = 0;
                });
              },
              onLongPressMoveUpdate: canDrag
                  ? (d) {
                      final before = _dragMinutes;
                      setState(() => _dragDy = d.offsetFromOrigin.dy);
                      if (_dragMinutes != before) {
                        HapticFeedback.selectionClick();
                      }
                    }
                  : null,
              onLongPressEnd: (_) {
                final minutes = _dragMinutes;
                setState(() {
                  _draggingSlotId = null;
                  _dragDy = 0;
                });
                if (minutes == 0 || !canDrag) {
                  widget.onSlotLongPress(slot);
                } else {
                  widget.onSlotMoved!(
                    slot,
                    slot.start.add(Duration(minutes: minutes)),
                  );
                }
              },
              onLongPressCancel: () => setState(() {
                _draggingSlotId = null;
                _dragDy = 0;
              }),
              child: AnimatedScale(
                scale: dragging ? 1.03 : 1,
                duration: const Duration(milliseconds: 120),
                child: Material(
                  color: Colors.transparent,
                  elevation: dragging ? 8 : 0,
                  shadowColor: Colors.black.withValues(alpha: 0.3),
                  shape: AppShapes.squircle(_cardRadius),
                  child: InkWell(
                    customBorder: AppShapes.squircle(_cardRadius),
                    onTap: () => widget.onSlotTap(slot),
                    child: Container(
                      height: geo.height,
                      decoration: AppShapes.decoration(
                        radius: _cardRadius,
                        color: card,
                        side: isProposed
                            ? BorderSide(color: accent, width: 1.5)
                            : BorderSide.none,
                        // A faint lift off the light ground; none on dark,
                        // where the card is already a tone step up. Now/next
                        // glows orange instead.
                        shadows: [
                          if (highlighted)
                            BoxShadow(
                              color: kNowAccent.withValues(alpha: 0.35),
                              blurRadius: 12,
                            )
                          else if (!isProposed && !isDark)
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.06),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                        ],
                      ),
                      // Now/next: an orange outline drawn over the card, so it takes
                      // no room from what's inside.
                      foregroundDecoration: highlighted
                          ? AppShapes.decoration(
                              radius: _cardRadius,
                              side: const BorderSide(
                                color: kNowAccent,
                                width: 3,
                              ),
                            )
                          : null,
                      child: ClipRect(
                        child: _sessionContent(
                          theme,
                          slot,
                          geo.height,
                          ink: ink,
                          start: start,
                          end: end,
                          notes: notes,
                          isDone: isDone,
                          isRunning: isRunning,
                          isOnHold: isOnHold,
                          onColor: solid,
                          badge: badge,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// What goes inside a session card, by how tall it is: one line for a short
  /// session, time + title for a half hour, and the full card (time, big
  /// title, pills, deadline) from about an hour.
  Widget _sessionContent(
    ThemeData theme,
    ScheduledSlotDto slot,
    double height, {
    required Color ink,
    required DateTime start,
    required DateTime end,
    required List<(String, Key?)> notes,
    required bool isDone,
    required bool isRunning,
    required bool isOnHold,
    required bool onColor,
    String? badge,
  }) {
    final time = '${_ampm(start)} – ${_ampm(end)}';
    final muted = ink.withValues(alpha: onColor ? 0.75 : 0.6);
    // From google_fonts directly (in AppType): copying the theme's regular
    // face with a heavier weight doesn't load the heavy cut.
    TextStyle titleStyle(double size) =>
        AppType.cardTitle(size: size, color: ink).copyWith(
          decoration: isDone ? TextDecoration.lineThrough : null,
          decorationColor: ink,
        );
    final timeStyle = theme.textTheme.labelSmall?.copyWith(
      color: muted,
      fontWeight: FontWeight.w600,
      fontSize: 11,
    );
    final statusIcon = isDone
        ? Icons.check_circle
        : isRunning
        ? Icons.play_circle_fill
        : isOnHold
        ? Icons.pause_circle_outline
        : null;
    final risk = slot.isHighRisk && !isDone && !isRunning;

    Widget trailing() => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (badge != null)
          Container(
            key: ValueKey('badge-$badge'),
            margin: const EdgeInsets.only(left: 6),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
            decoration: BoxDecoration(
              color: kNowAccent,
              borderRadius: BorderRadius.circular(20),
            ),
            // Tight line height: the badge mustn't make its row taller.
            child: Text(
              badge,
              style: theme.textTheme.labelSmall?.copyWith(
                color: kOnNowAccent,
                fontWeight: FontWeight.w700,
                fontSize: 11,
                height: 1.2,
              ),
            ),
          ),
        if (risk)
          Tooltip(
            message: 'Likely to be put off',
            child: Semantics(
              label: 'Likely to be put off',
              child: Container(
                key: const ValueKey('risk-dot'),
                width: 8,
                height: 8,
                margin: const EdgeInsets.only(left: 6),
                decoration: BoxDecoration(
                  color: onColor ? ink : theme.colorScheme.error,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        if (statusIcon != null)
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Icon(statusIcon, size: 18, color: ink),
          ),
      ],
    );

    if (height < 48) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            Expanded(
              child: Text(
                slot.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: titleStyle(14),
              ),
            ),
            const SizedBox(width: 8),
            Text(time, style: timeStyle?.copyWith(fontSize: AppSize.caption)),
            trailing(),
          ],
        ),
      );
    }

    final priorityPill = _pill(
      theme,
      'Priority: ${PriorityLevel.fromStored(slot.priority).label}',
      onColor: onColor,
    );
    // Status first: when only one row fits, "On hold — did you finish?"
    // matters more than the priority.
    final pills = [
      for (final (text, key) in notes)
        _pill(theme, text, key: key, onColor: onColor),
      priorityPill,
    ];
    final deadline = slot.deadline;
    final deadlineText = deadline == null
        ? null
        : Text(
            'Deadline: ${DateFormat('h:mm a, d MMM').format(deadline)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(
              color: ink,
              fontWeight: FontWeight.w600,
            ),
          );

    if (height < 96) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 10, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    slot.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: titleStyle(16),
                  ),
                ),
                trailing(),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              [time, if (notes.isNotEmpty) notes.first.$1].join('  ·  '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: timeStyle,
              key: notes.isNotEmpty ? notes.first.$2 : null,
            ),
            if (height >= 84) ...[
              const SizedBox(height: 6),
              _PillRows(pills: [priorityPill], onColor: onColor, maxRuns: 1),
            ],
          ],
        ),
      );
    }

    // Tall enough for a two-line title and the pills on their own row, with
    // the deadline in the bottom-right corner (the mockup's card); otherwise
    // one title line, and the pills share a row with a short "Due …".
    final roomy = height >= 150;
    final pillRow = _PillRows(pills: pills, onColor: onColor, maxRuns: 1);
    final deadlineStyle = theme.textTheme.labelMedium?.copyWith(
      color: ink,
      fontWeight: FontWeight.w600,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
      child: LayoutBuilder(
        builder: (context, box) {
          // A second title line only if a row of pills still fits under it,
          // so a long title never pushes "On hold — did you finish?" out.
          var titleLines = 1;
          if (roomy) {
            final scaler = MediaQuery.textScalerOf(context);
            double measure(String text, TextStyle? style, int lines) {
              final p = TextPainter(
                text: TextSpan(text: text, style: style),
                textDirection: Directionality.of(context),
                textScaler: scaler,
                maxLines: lines,
                ellipsis: '…',
              )..layout(maxWidth: box.maxWidth);
              final h = p.height;
              p.dispose();
              return h;
            }

            final timeRow = math.max(measure(time, timeStyle, 1), 18.0);
            final title2 = measure(slot.title, titleStyle(21), 2);
            final due = deadline == null
                ? 0.0
                : measure('Deadline', deadlineStyle, 1);
            final left = box.maxHeight - timeRow - 3 - title2 - 8 - due;
            if (left >= _PillRows.heightOf(context, onColor: onColor)) {
              titleLines = 2;
            }
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  // One line always (big text sizes made it wrap beside
                  // the status icon); shrinks a little rather than wrapping.
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(time, style: timeStyle, maxLines: 1),
                    ),
                  ),
                  trailing(),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                slot.title,
                maxLines: titleLines,
                overflow: TextOverflow.ellipsis,
                style: titleStyle(21),
              ),
              const SizedBox(height: 8),
              if (roomy) ...[
                // As many whole rows of pills as fit above the deadline (a long
                // status pill wraps; big text makes every pill taller).
                Expanded(
                  child: _PillRows(pills: pills, onColor: onColor),
                ),
                if (deadlineText != null)
                  Align(alignment: Alignment.bottomRight, child: deadlineText),
              ] else
                Row(
                  children: [
                    Expanded(child: pillRow),
                    if (deadline != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        'Due ${_shortDue(deadline, slot.start)}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
            ],
          );
        },
      ),
    );
  }

  /// "5:00 PM" when due the same day as the session, else "15 Dec".
  static String _shortDue(DateTime due, DateTime on) => isSameDate(due, on)
      ? DateFormat('h:mm a').format(due)
      : DateFormat('d MMM').format(due);

  /// A small white pill, like the mockup's "Priority: Medium".
  Widget _pill(ThemeData theme, String text, {Key? key, bool onColor = false}) {
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: onColor || !isDark
            ? Colors.white
            : Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: onColor || isDark
            ? null
            : Border.all(color: Palette.ink.withValues(alpha: 0.12)),
      ),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.w600,
          color: onColor || !isDark ? Palette.ink : Palette.mist,
        ),
      ),
    );
  }

  /// "Now": the time in an orange pill in the time column, centred on a
  /// slim orange line that runs across the day, with a live dot where the
  /// line meets it.
  Widget _buildNowLine(
    ThemeData theme,
    int currentMinuteOfDay,
    int rangeStartMinute,
    int rangeEndMinute,
  ) {
    final clamped = currentMinuteOfDay.clamp(rangeStartMinute, rangeEndMinute);
    final top = _offsetForMinute(clamped - rangeStartMinute);
    final label =
        '${(currentMinuteOfDay ~/ 60).toString().padLeft(2, '0')}:'
        '${(currentMinuteOfDay % 60).toString().padLeft(2, '0')}';
    return Positioned(
      key: const ValueKey('now-line'),
      top: top - _NowMarker.height / 2,
      // The pill's text lines up with the hour labels above and below it.
      left: -_NowMarker.pillPad,
      right: 0,
      height: _NowMarker.height,
      child: _NowMarker(
        label: label,
        dotX: _NowMarker.pillPad + _labelWidth + _gapWidth / 2,
      ),
    );
  }

  /// A task due at this minute: a thin red line, "Due 18:00 · X" at its right.
  Widget _buildDeadlineLine(
    ThemeData theme,
    TimelineDeadline deadline,
    int rangeStartMinute,
  ) {
    final minute = deadline.at.hour * 60 + deadline.at.minute;
    return _markerLine(
      theme,
      top: _offsetForMinute(minute - rangeStartMinute),
      color: theme.colorScheme.error,
      thickness: 1.5,
      label: 'Due ${_hhmm(deadline.at)} · ${deadline.title}',
      // At the right end: Enzo's button sits over the left of the timeline
      // and hid the label there.
      alignEnd: true,
      key: ValueKey('deadline-${deadline.taskId}'),
    );
  }

  /// A full-width line at [top] with small triangles at both ends and a bold
  /// [label] just above its left end (or its right end, with [alignEnd]).
  Widget _markerLine(
    ThemeData theme, {
    required double top,
    required Color color,
    required double thickness,
    required String label,
    bool alignEnd = false,
    Key? key,
  }) {
    const notch = 7.0;
    return Positioned(
      key: key,
      top: top - 18 - thickness / 2,
      left: -16,
      right: -16,
      height: 18 + thickness + notch,
      child: IgnorePointer(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 16,
              right: 16,
              top: 0,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: alignEnd ? TextAlign.right : TextAlign.left,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 18,
              height: thickness,
              child: ColoredBox(color: color),
            ),
            Positioned(
              left: 0,
              top: 18 + thickness / 2 - notch / 2,
              child: CustomPaint(
                size: const Size(notch, notch),
                painter: _NotchPainter(color, pointsRight: true),
              ),
            ),
            Positioned(
              right: 0,
              top: 18 + thickness / 2 - notch / 2,
              child: CustomPaint(
                size: const Size(notch, notch),
                painter: _NotchPainter(color, pointsRight: false),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// "11:30 AM", for inside the cards.
  static String _ampm(DateTime d) => DateFormat('h:mm a').format(d);

  static String _hhmm(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  double _offsetForMinute(int minuteInRange) {
    return (minuteInRange / 60) * _hourHeight;
  }
}

/// A task due on the day the timeline is drawing.
/// Session pills in rows, showing only whole rows: as many as fit the space
/// given (and at most [maxRuns]). The rest are hidden rather than cut in half
/// or pushed out of the card.
class _PillRows extends StatelessWidget {
  const _PillRows({required this.pills, required this.onColor, this.maxRuns});

  final List<Widget> pills;
  final bool onColor;
  final int? maxRuns;

  static const _gap = 6.0;

  /// One pill's height at the current text size, matching
  /// `_TimelineViewState._pill`: text, 3pt padding above and below, and a
  /// 1pt border where it has one.
  static double heightOf(BuildContext context, {required bool onColor}) {
    final theme = Theme.of(context);
    final painter = TextPainter(
      text: TextSpan(
        text: 'Ag',
        style: theme.textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final bordered = !onColor && theme.brightness != Brightness.dark;
    final height = painter.height + 6 + (bordered ? 2 : 0);
    painter.dispose();
    return height;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final pillHeight = heightOf(context, onColor: onColor);
        var runs = maxRuns ?? 1 << 20;
        if (constraints.maxHeight.isFinite) {
          final fit = ((constraints.maxHeight + _gap) / (pillHeight + _gap))
              .floor();
          if (fit < runs) runs = fit;
        }
        if (runs <= 0 || pills.isEmpty) return const SizedBox.shrink();
        return Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            height: runs * pillHeight + (runs - 1) * _gap,
            child: Wrap(
              spacing: 6,
              runSpacing: _gap,
              clipBehavior: Clip.hardEdge,
              children: pills,
            ),
          ),
        );
      },
    );
  }
}

class TimelineDeadline {
  const TimelineDeadline({
    required this.taskId,
    required this.title,
    required this.at,
  });

  final String taskId;
  final String title;

  /// IST wall clock.
  final DateTime at;
}

/// The small triangle at each end of a marker line.
class _NotchPainter extends CustomPainter {
  const _NotchPainter(this.color, {required this.pointsRight});

  final Color color;
  final bool pointsRight;

  @override
  void paint(Canvas canvas, Size size) {
    final path = pointsRight
        ? (Path()
            ..moveTo(0, 0)
            ..lineTo(size.width, size.height / 2)
            ..lineTo(0, size.height))
        : (Path()
            ..moveTo(size.width, 0)
            ..lineTo(0, size.height / 2)
            ..lineTo(size.width, size.height));
    canvas.drawPath(path..close(), Paint()..color = color);
  }

  @override
  bool shouldRepaint(_NotchPainter old) =>
      old.color != color || old.pointsRight != pointsRight;
}

/// The now marker's parts. Its own widget for the dot's pulse, which runs
/// only while it's on screen and not at all under Reduce Motion.
class _NowMarker extends StatefulWidget {
  const _NowMarker({required this.label, required this.dotX});

  /// "23:28", 24-hour like the hour labels.
  final String label;

  /// Where the dot sits: in the gap between the time column and the cards.
  final double dotX;

  static const double height = 22;

  /// The pill's horizontal padding; the marker is shifted left by it.
  static const double pillPad = 6;

  @override
  State<_NowMarker> createState() => _NowMarkerState();
}

class _NowMarkerState extends State<_NowMarker>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still) {
      _pulse.stop();
      _pulse.value = 0;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const h = _NowMarker.height;
    return IgnorePointer(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // The line, from the dot to the right edge.
          Positioned(
            left: widget.dotX,
            right: 0,
            top: h / 2 - 1,
            height: 2,
            child: const ColoredBox(color: kNowAccent),
          ),
          // The dot, with a ring that grows and fades: the only thing on the
          // timeline that moves, so "now" reads as live.
          Positioned(
            left: widget.dotX - 12,
            top: h / 2 - 12,
            width: 24,
            height: 24,
            child: AnimatedBuilder(
              animation: _pulse,
              builder: (context, _) {
                final t = Curves.easeOut.transform(_pulse.value);
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: 8 + 14 * t,
                      height: 8 + 14 * t,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: kNowAccent.withValues(alpha: 0.35 * (1 - t)),
                      ),
                    ),
                    Container(
                      width: 9,
                      height: 9,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: kNowAccent,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          // The time, on the line.
          Positioned(
            left: 0,
            top: 0,
            height: h,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: _NowMarker.pillPad,
              ),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: kNowAccent,
                borderRadius: BorderRadius.circular(h / 2),
              ),
              child: Text(
                widget.label,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: kOnNowAccent,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

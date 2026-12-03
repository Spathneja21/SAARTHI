import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/utils/time_utils.dart';
import '../../../shared/theme/accents.dart';
import '../../../shared/theme/palette.dart';

/// The week containing [visibleDate], Monday to Sunday, all seven at once.
///
/// One compact row: each day is an equal cell (weekday over date) on a soft
/// frosted tile, the day on screen is filled (navy in light mode, a bright
/// sky in dark), and today is outlined in Enzo's orange, the app's "now"
/// colour. Swiping sideways moves a week.
/// Replaces the earlier strip of 64px glass tiles, which showed five days and
/// hid the weekend off the edge.
class WeekStrip extends StatelessWidget {
  const WeekStrip({
    super.key,
    required this.today,
    required this.visibleDate,
    required this.onDateSelected,
  });

  final DateTime today;

  /// The day the timeline is on; its week is the one shown.
  final DateTime visibleDate;

  final ValueChanged<DateTime> onDateSelected;

  static const height = 66.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final monday = DateTime(
      visibleDate.year,
      visibleDate.month,
      visibleDate.day - (visibleDate.weekday - 1),
    );
    return GestureDetector(
      // A sideways flick moves a week, keeping the same weekday.
      onHorizontalDragEnd: (details) {
        final v = details.primaryVelocity ?? 0;
        if (v.abs() < 200) return;
        final step = v < 0 ? 7 : -7;
        onDateSelected(
          DateTime(visibleDate.year, visibleDate.month, visibleDate.day + step),
        );
      },
      child: SizedBox(
        height: height,
        child: Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: _Day(
                  date: DateTime(monday.year, monday.month, monday.day + i),
                  selected: isSameDate(
                    DateTime(monday.year, monday.month, monday.day + i),
                    visibleDate,
                  ),
                  isToday: isSameDate(
                    DateTime(monday.year, monday.month, monday.day + i),
                    today,
                  ),
                  theme: theme,
                  onTap: onDateSelected,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Day extends StatelessWidget {
  const _Day({
    required this.date,
    required this.selected,
    required this.isToday,
    required this.theme,
    required this.onTap,
  });

  final DateTime date;
  final bool selected;
  final bool isToday;
  final ThemeData theme;
  final ValueChanged<DateTime> onTap;

  static const _radius = BorderRadius.all(Radius.circular(16));

  /// Today's outline: Enzo's orange at the width a proposed session's card
  /// uses on the timeline.
  static const _todayEdge = BorderSide(color: kNowAccent, width: 1.5);

  /// The selected day: a solid [fill]. The others: a dull frosted tile, the
  /// background blurred behind a pale fill with a faint edge. [today] swaps
  /// either edge for the orange outline.
  static Widget _tile({
    required bool dark,
    required Color? fill,
    required bool today,
    required Widget child,
  }) {
    if (fill != null) {
      return Material(
        color: fill,
        shape: RoundedRectangleBorder(
          borderRadius: _radius,
          side: today ? _todayEdge : BorderSide.none,
        ),
        child: child,
      );
    }
    return ClipRRect(
      borderRadius: _radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: _radius,
            color: Colors.white.withValues(alpha: dark ? 0.05 : 0.42),
            border: today
                ? Border.fromBorderSide(_todayEdge)
                : Border.all(
                    color: Colors.white.withValues(alpha: dark ? 0.08 : 0.75),
                  ),
          ),
          child: Material(
            type: MaterialType.transparency,
            borderRadius: _radius,
            child: child,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    // Dark mode fills with a brighter sky than the theme's primary, which
    // read dull here; night text holds 8:1 on it.
    final fill = dark ? Palette.skyBright : scheme.primary;
    final ink = selected
        ? (dark ? Palette.night : scheme.onPrimary)
        : scheme.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      label:
          '${DateFormat('EEEE d MMMM').format(date)}${isToday ? ', today' : ''}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2.5),
        child: _tile(
          dark: dark,
          fill: selected ? fill : null,
          today: isToday,
          child: InkWell(
            borderRadius: _radius,
            onTap: () => onTap(date),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  DateFormat('EEE').format(date),
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 11,
                    color: selected ? ink : ink.withValues(alpha: 0.62),
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  '${date.day}',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontSize: 18,
                    height: 1.1,
                    fontWeight: selected || isToday
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

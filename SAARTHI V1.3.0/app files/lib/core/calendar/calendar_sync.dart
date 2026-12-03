/// Turning phone calendar events into the one-day busy blocks the server
/// plans around, and working out which blocks to add or remove.
///
/// Pure functions, so the rules can be tested without a phone or a server.
library;

import '../api/backend_time.dart';
import '../api/dto/commitment_dto.dart';
import 'calendar_source.dart';

/// How far ahead the calendar is copied: the planner's own horizon.
const calendarSyncDays = 14;

/// Calendar blocks older than this are deleted, so the list doesn't grow for
/// ever. Past blocks never affect planning; they only keep the timeline's
/// recent days looking right.
const calendarKeepPastDays = 14;

/// Busy time on one IST day, `[startMinute, endMinute)` with an end of 1440
/// meaning midnight. [titles] are the events it came from, for display only.
class BusyBlock {
  const BusyBlock({
    required this.date,
    required this.startMinute,
    required this.endMinute,
    this.titles = const [],
  });

  /// Midnight of the day (fields only; IST wall clock).
  final DateTime date;
  final int startMinute;
  final int endMinute;
  final List<String> titles;

  String get key => blockKey(date, startMinute, endMinute);

  /// What the timeline shows: "Lab", "Lab · Standup", or "4 events".
  String get label {
    if (titles.isEmpty) return 'Busy';
    if (titles.length <= 2) return titles.join(' · ');
    return '${titles.length} events';
  }

  FixedCommitmentCreateRequest toRequest() =>
      FixedCommitmentCreateRequest.oneTime(
        title: FixedCommitmentDto.calendarBlockTitle,
        date: date,
        startMinute: startMinute,
        endMinute: endMinute,
      );

  @override
  String toString() => 'BusyBlock($key, $titles)';
}

String blockKey(DateTime date, int start, int end) =>
    '${date.year}-${date.month}-${date.day}|$start|$end';

String commitmentKey(FixedCommitmentDto c) {
  final d = c.specificDate!;
  return blockKey(d, c.startMinute, c.endMinute);
}

/// An instant as an IST wall clock, the way the timeline draws everything.
DateTime toIstWallClock(DateTime instant) {
  final ist = instant.toUtc().add(istOffset);
  return DateTime(ist.year, ist.month, ist.day, ist.hour, ist.minute);
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// The busy blocks [events] make, for today through the next
/// [calendarSyncDays] - 1 days, as seen at [nowIst] (an IST wall clock).
///
/// - All-day, cancelled and "free" events are skipped: birthdays and holidays
///   shouldn't stop the planner.
/// - An event crossing midnight becomes one block per day.
/// - Overlapping or touching events merge into one block, since the planner
///   only needs to know the time is taken.
/// - Blocks that have already ended today are dropped. One still running is
///   kept whole, so its key doesn't change as the day goes on.
///
/// [pastDays] > 0 also keeps the blocks of that many earlier days, ended
/// ones included: for showing titles, not for syncing.
List<BusyBlock> busyBlocksFrom(
  Iterable<DeviceEvent> events, {
  required DateTime nowIst,
  int pastDays = 0,
}) {
  final today = _day(nowIst);
  final firstDay = DateTime(today.year, today.month, today.day - pastDays);
  final lastDay = DateTime(
    today.year,
    today.month,
    today.day + calendarSyncDays,
  );
  final nowMinute = nowIst.hour * 60 + nowIst.minute;

  // Pieces per day, before merging.
  final byDay = <DateTime, List<BusyBlock>>{};
  for (final e in events) {
    if (e.isAllDay || !e.blocksTime) continue;
    final start = toIstWallClock(e.start);
    final end = toIstWallClock(e.end);
    if (!end.isAfter(start)) continue;

    var day = _day(start);
    while (day.isBefore(end) && day.isBefore(lastDay)) {
      final next = DateTime(day.year, day.month, day.day + 1);
      final from = start.isAfter(day) ? start.hour * 60 + start.minute : 0;
      final to = end.isBefore(next) ? end.hour * 60 + end.minute : 1440;
      final ended = pastDays == 0 && day == today && to <= nowMinute;
      if (!day.isBefore(firstDay) && to > from && !ended) {
        byDay
            .putIfAbsent(day, () => [])
            .add(
              BusyBlock(
                date: day,
                startMinute: from,
                endMinute: to,
                titles: [if (e.title.trim().isNotEmpty) e.title.trim()],
              ),
            );
      }
      day = next;
    }
  }

  final blocks = <BusyBlock>[];
  final days = byDay.keys.toList()..sort();
  for (final day in days) {
    final pieces = byDay[day]!
      ..sort((a, b) => a.startMinute.compareTo(b.startMinute));
    var cur = pieces.first;
    for (final p in pieces.skip(1)) {
      if (p.startMinute <= cur.endMinute) {
        cur = BusyBlock(
          date: day,
          startMinute: cur.startMinute,
          endMinute: p.endMinute > cur.endMinute ? p.endMinute : cur.endMinute,
          titles: [
            ...cur.titles,
            for (final t in p.titles)
              if (!cur.titles.contains(t)) t,
          ],
        );
      } else {
        blocks.add(cur);
        cur = p;
      }
    }
    blocks.add(cur);
  }
  return blocks;
}

/// What to change on the server so its calendar blocks match [wanted].
class CalendarSyncPlan {
  const CalendarSyncPlan({required this.create, required this.deleteIds});

  final List<BusyBlock> create;
  final List<String> deleteIds;

  bool get isEmpty => create.isEmpty && deleteIds.isEmpty;
}

/// Compares the blocks the phone's calendar makes ([wanted], from
/// [busyBlocksFrom]) with the calendar blocks already saved ([saved]).
///
/// Only blocks still to come are compared; finished ones are left alone
/// until they are [calendarKeepPastDays] old, then removed. Saved duplicates
/// (two phones syncing at once) are removed too. The saved rows are the only
/// state, so a reinstall or a second phone never adds blocks twice.
CalendarSyncPlan planCalendarSync({
  required List<BusyBlock> wanted,
  required List<FixedCommitmentDto> saved,
  required DateTime nowIst,
}) {
  final today = _day(nowIst);
  final nowMinute = nowIst.hour * 60 + nowIst.minute;
  final pruneBefore = DateTime(
    today.year,
    today.month,
    today.day - calendarKeepPastDays,
  );

  final wantedKeys = {for (final b in wanted) b.key};
  final savedKeys = <String>{};
  final deleteIds = <String>[];
  for (final c in saved) {
    final date = c.specificDate;
    if (!c.fromCalendar || date == null) continue;
    final day = _day(date);
    final upcoming =
        day.isAfter(today) || (day == today && c.endMinute > nowMinute);
    if (!upcoming) {
      if (day.isBefore(pruneBefore)) deleteIds.add(c.id);
      continue;
    }
    final key = commitmentKey(c);
    if (!wantedKeys.contains(key) || !savedKeys.add(key)) deleteIds.add(c.id);
  }
  return CalendarSyncPlan(
    create: [
      for (final b in wanted)
        if (!savedKeys.contains(b.key)) b,
    ],
    deleteIds: deleteIds,
  );
}

/// Which calendars are switched on the first time: the main calendar of
/// each account (Google's is named after its email address) and the phone's
/// default, but not holidays, birthdays or other subscribed calendars.
Set<String> defaultCalendarIds(List<DeviceCalendarInfo> calendars) {
  bool noise(DeviceCalendarInfo c) {
    final n = c.name.toLowerCase();
    return c.hidden ||
        n.contains('holiday') ||
        n.contains('birthday') ||
        n.contains('week numbers');
  }

  final main = {
    for (final c in calendars)
      if (!noise(c) &&
          (c.isPrimary ||
              (c.account != null &&
                  c.account!.contains('@') &&
                  c.name.toLowerCase() == c.account!.toLowerCase())))
        c.id,
  };
  if (main.isNotEmpty) return main;
  return {
    for (final c in calendars)
      if (!noise(c) && !c.readOnly) c.id,
  };
}

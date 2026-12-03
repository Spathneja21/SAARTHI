import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../api/dto/notification_dto.dart';
import '../api/dto/slot_dto.dart';
import '../api/dto/task_dto.dart';
import 'notification_prefs.dart';

/// What a notification is about. The name travels in its payload, so a tap
/// can be routed without keeping any state about what was scheduled.
enum NotificationKind {
  startingSoon,
  missedStart,
  checkIn,

  /// The app's own "due in 24 hours". Only used when the server's deadline
  /// reminders can't be fetched (an older backend); kept so payloads already
  /// scheduled by earlier versions still parse.
  dueSoon,
  deadlinePassed,
  safetyNet,
  test,

  /// A server notification (deadline reminder, …) delivered on the device.
  /// Its payload carries the server id, so a button answers the server.
  server,

  /// "Today: 3 sessions, first at 10:00" at the time the user picked.
  morningBriefing,

  /// "How did today go?" in the evening, opening tomorrow's plan.
  eveningWrapUp,

  /// Sunday evening: a nudge to look at the week in Insights.
  weeklyRecap,

  /// Two days without opening the app: the plan is waiting.
  comeBack,

  /// A one-off the user asked for from a notification (Snooze, Need more
  /// time). Never planned, so a resync must leave it alone.
  snoozed,
}

/// The buttons a notification can carry. Each one opens the app and runs the
/// same action the task sheet would.
enum NotificationAction { start, snooze, done, moreTime, skip, move }

/// One notification to be scheduled, in plain data.
///
/// [when] is an IST wall clock, the same convention as every time the backend
/// sends (see `backend_time.dart`). The platform service turns it into an
/// instant.
@immutable
class PlannedNotification {
  const PlannedNotification({
    required this.id,
    required this.when,
    required this.kind,
    required this.title,
    required this.body,
    this.taskId,
    this.slotId,
    this.serverId,
    this.actions = const [],
  });

  final int id;
  final DateTime when;
  final NotificationKind kind;
  final String title;
  final String body;
  final String? taskId;
  final String? slotId;

  /// The `/notifications` row this delivers, for [NotificationKind.server].
  final String? serverId;
  final List<NotificationAction> actions;

  /// `kind|taskId|slotId|serverId`. Everything a tap needs, carried by the
  /// notification itself, so a tap works even when the app was not running.
  String get payload =>
      '${kind.name}|${taskId ?? ''}|${slotId ?? ''}|${serverId ?? ''}';

  @override
  String toString() => '${kind.name} @ $when: $title';
}

/// What a tap or button refers to, read back from a [PlannedNotification.payload].
@immutable
class NotificationTarget {
  const NotificationTarget(this.kind, {this.taskId, this.slotId, this.serverId});

  final NotificationKind kind;
  final String? taskId;
  final String? slotId;
  final String? serverId;

  /// Null for a payload this version does not understand. Three-part payloads
  /// come from versions before server notifications and still parse.
  static NotificationTarget? parse(String? payload) {
    final parts = payload?.split('|');
    if (parts == null || parts.length < 3 || parts.length > 4) return null;
    final kind = NotificationKind.values
        .where((k) => k.name == parts[0])
        .firstOrNull;
    if (kind == null) return null;
    String? orNull(String s) => s.isEmpty ? null : s;
    return NotificationTarget(
      kind,
      taskId: orNull(parts[1]),
      slotId: orNull(parts[2]),
      serverId: parts.length == 4 ? orNull(parts[3]) : null,
    );
  }
}

/// iOS keeps at most 64 pending notifications per app and drops the rest
/// silently. One place is kept for the safety net.
const maxScheduled = 60;

/// Default quiet hours (the user can change them in Settings). Deadline
/// reminders never fire inside them; they move to the end of the window. Voice
/// sets deadlines to 23:59, which would otherwise buzz just before midnight.
const quietStartHour = 22;
const quietEndHour = 8;

/// How many days ahead the daily briefing and wrap-up are lined up. The
/// upcoming schedule the app fetches covers a week.
const _dailyDays = 7;

const _missedStartAfter = Duration(minutes: 15);
const _dueSoonBefore = Duration(hours: 24);

/// Task states that get no session reminders: nothing is left to do, or the
/// user has said they are not doing it.
const _noSessionReminders = {
  TaskStatus.completed,
  TaskStatus.abandoned,
  TaskStatus.skipped,
};

/// Decides every notification that should be pending right now.
///
/// Pure: the same inputs always give the same list, so it is tested directly,
/// and rerunning it after any change and replacing what is scheduled is always
/// safe. [now] is passed in rather than read from the clock for the same
/// reason as the voice resolver's.
///
/// [serverReminders] are the server's upcoming notifications. When they are
/// null — the server could not be asked, or is too old to have them — the
/// app's own 24-hour deadline warning is used instead.
List<PlannedNotification> planNotifications({
  required List<ScheduledSlotDto> slots,
  required List<TaskDto> tasks,
  required NotificationPrefs prefs,
  required DateTime now,
  List<ServerNotificationDto>? serverReminders,
}) {
  final planned =
      <PlannedNotification>[
          ..._sessionNotifications(slots, prefs),
          if (prefs.deadlines) ...[
            if (serverReminders == null)
              ..._legacyDueSoon(tasks, prefs)
            else
              ..._serverNotifications(serverReminders, tasks, prefs),
            ..._deadlinePassed(tasks, prefs),
          ],
          if (prefs.morningBriefing) ..._briefings(slots, prefs, now),
          if (prefs.eveningWrapUp) ..._wrapUps(slots, prefs, now),
          if (prefs.weeklyRecap) _weeklyRecap(now),
        ].where((n) => n.when.isAfter(now)).toList()
        ..sort((a, b) => a.when.compareTo(b.when));

  final kept = planned.take(maxScheduled).toList();
  // The safety net follows the last session or deadline reminder: a digest
  // (the Sunday recap, say) is not a sign the schedule is still lined up.
  final lastReminder = kept.where((n) => !_digests.contains(n.kind)).lastOrNull;
  if (lastReminder != null) kept.add(_safetyNet(lastReminder.when));
  // Last, so it is never squeezed out by the cap: it is what brings a user
  // back who has stopped opening the app, which no other reminder does.
  if (prefs.comeBack) kept.add(_comeBack(now));
  return kept;
}

/// Reminders about the day or week rather than one task.
const _digests = {
  NotificationKind.morningBriefing,
  NotificationKind.eveningWrapUp,
  NotificationKind.weeklyRecap,
  NotificationKind.comeBack,
};

Iterable<PlannedNotification> _sessionNotifications(
  List<ScheduledSlotDto> slots,
  NotificationPrefs prefs,
) sync* {
  // A long task is split into several sessions. Asking "done with it?" after
  // the first would complete the whole task, so the check-in waits for the
  // last session of each task.
  final lastSession = <String, ScheduledSlotDto>{};
  for (final s in slots) {
    final seen = lastSession[s.taskId];
    if (seen == null || s.end.isAfter(seen.end)) lastSession[s.taskId] = s;
  }

  for (final s in slots) {
    if (_noSessionReminders.contains(s.status)) continue;
    final started = s.status == TaskStatus.inProgress;

    if (prefs.sessionStart && !started) {
      final risky =
          (s.procrastinationRisk ?? 0) >= ScheduledSlotDto.highRiskThreshold;
      final lead = risky
          ? math.max(prefs.leadMinutes * 2, 10)
          : prefs.leadMinutes;
      yield PlannedNotification(
        id: notificationId(NotificationKind.startingSoon, s.slotId),
        when: s.start.subtract(Duration(minutes: lead)),
        kind: NotificationKind.startingSoon,
        title: risky
            ? '${s.title} at ${_time(s.start)}'
            : lead == 0
            ? 'Time for ${s.title}'
            : '${s.title} in $lead min',
        body: risky
            ? 'This one tends to slip, so just start for 5 minutes.'
            : '${_time(s.start)}–${_time(s.end)}',
        taskId: s.taskId,
        slotId: s.slotId,
        actions: const [NotificationAction.start, NotificationAction.snooze],
      );
    }

    if (prefs.missedStart && !started) {
      final when = s.start.add(_missedStartAfter);
      if (when.isBefore(s.end)) {
        yield PlannedNotification(
          id: notificationId(NotificationKind.missedStart, s.slotId),
          when: when,
          kind: NotificationKind.missedStart,
          title: 'Still on for ${s.title}?',
          body: 'It was planned for ${_time(s.start)}.',
          taskId: s.taskId,
          slotId: s.slotId,
          actions: const [NotificationAction.start, NotificationAction.move],
        );
      }
    }

    if (prefs.checkIn && identical(lastSession[s.taskId], s)) {
      yield PlannedNotification(
        id: notificationId(NotificationKind.checkIn, s.slotId),
        when: s.end,
        kind: NotificationKind.checkIn,
        title: 'Done with ${s.title}?',
        body: 'Your session just ended.',
        taskId: s.taskId,
        slotId: s.slotId,
        actions: const [
          NotificationAction.done,
          NotificationAction.moreTime,
          NotificationAction.skip,
        ],
      );
    }
  }
}

/// The server's deadline reminders (1 day, 3 hours, 1 hour before), moved out
/// of quiet hours. One that would then land at or after its deadline is
/// dropped: an earlier reminder for the same task has already said it.
Iterable<PlannedNotification> _serverNotifications(
  List<ServerNotificationDto> reminders,
  List<TaskDto> tasks,
  NotificationPrefs prefs,
) sync* {
  final deadlines = {for (final t in tasks) t.id: t.deadline};
  for (final n in reminders) {
    if (!n.status.isOpen) continue;
    // Completion checks only exist once a session has ended, so they are never
    // in the future; the local check-in at session end stands in for them.
    if (n.kind == ServerNotificationKind.completionCheck) continue;
    // Quiet hours are for Saarthi's own deadline reminders. A reminder the
    // user set for 23:00 means 23:00.
    final userSet = n.kind == ServerNotificationKind.reminder;
    final when = userSet ? n.dueAt : prefs.outsideQuietHours(n.dueAt);
    final deadline = deadlines[n.taskId];
    if (!userSet && deadline != null && !when.isBefore(deadline)) continue;
    yield PlannedNotification(
      id: notificationId(NotificationKind.server, n.id),
      when: when,
      kind: NotificationKind.server,
      title: n.title,
      body: n.body ?? '',
      taskId: n.taskId,
      serverId: n.id,
      actions: [
        if (n.actions.contains('done')) NotificationAction.done,
        if (n.actions.contains('snooze')) NotificationAction.snooze,
      ],
    );
  }
}

/// The app's own 24-hour warning, for a server without deadline reminders.
Iterable<PlannedNotification> _legacyDueSoon(
  List<TaskDto> tasks,
  NotificationPrefs prefs,
) sync* {
  for (final t in _openWithDeadline(tasks)) {
    final deadline = t.deadline!;
    final soon = prefs.outsideQuietHours(deadline.subtract(_dueSoonBefore));
    if (!soon.isBefore(deadline)) continue;
    yield PlannedNotification(
      id: notificationId(NotificationKind.dueSoon, t.id),
      when: soon,
      kind: NotificationKind.dueSoon,
      title:
          '${t.title} is due ${_relativeDay(deadline, soon)} '
          'at ${_time(deadline)}',
      body: t.needsPlanning
          ? "It isn't planned yet, so plan it now."
          : "It's planned, so you're on track.",
      taskId: t.id,
    );
  }
}

/// "Passed its deadline". The server has no reminder at the deadline itself.
Iterable<PlannedNotification> _deadlinePassed(
  List<TaskDto> tasks,
  NotificationPrefs prefs,
) sync* {
  for (final t in _openWithDeadline(tasks)) {
    yield PlannedNotification(
      id: notificationId(NotificationKind.deadlinePassed, t.id),
      when: prefs.outsideQuietHours(t.deadline!),
      kind: NotificationKind.deadlinePassed,
      title: '${t.title} passed its deadline',
      body: 'Reschedule it, or let it go?',
      taskId: t.id,
      actions: const [NotificationAction.move],
    );
  }
}

Iterable<TaskDto> _openWithDeadline(List<TaskDto> tasks) => tasks.where(
  (t) =>
      t.deadline != null &&
      t.status != TaskStatus.completed &&
      t.status != TaskStatus.abandoned,
);

/// One briefing per coming day that has sessions, at the user's chosen time.
Iterable<PlannedNotification> _briefings(
  List<ScheduledSlotDto> slots,
  NotificationPrefs prefs,
  DateTime now,
) sync* {
  for (var d = 0; d < _dailyDays; d++) {
    final day = DateTime(now.year, now.month, now.day + d);
    final when = day.add(Duration(minutes: prefs.briefingMinutes));
    final today = _sessionsOn(slots, day)
        .where((s) => !s.end.isBefore(when))
        .toList();
    if (today.isEmpty) continue;
    final first = today.first;
    yield PlannedNotification(
      id: notificationId(NotificationKind.morningBriefing, _dayKey(day)),
      when: when,
      kind: NotificationKind.morningBriefing,
      title: today.length == 1
          ? 'Today: ${first.title} at ${_time(first.start)}'
          : 'Today: ${today.length} sessions, first at ${_time(first.start)}',
      body: today.length == 1
          ? 'One thing on the plan. You have got this.'
          : 'Starts with ${first.title}. Tap to see the day.',
    );
  }
}

/// An evening check on days that had sessions: review, then plan tomorrow.
Iterable<PlannedNotification> _wrapUps(
  List<ScheduledSlotDto> slots,
  NotificationPrefs prefs,
  DateTime now,
) sync* {
  for (var d = 0; d < _dailyDays; d++) {
    final day = DateTime(now.year, now.month, now.day + d);
    final count = _sessionsOn(slots, day).length;
    if (count == 0) continue;
    yield PlannedNotification(
      id: notificationId(NotificationKind.eveningWrapUp, _dayKey(day)),
      when: day.add(Duration(minutes: prefs.wrapUpMinutes)),
      kind: NotificationKind.eveningWrapUp,
      title: 'How did today go?',
      body:
          'Tick off what you finished, and see what tomorrow looks like.',
    );
  }
}

PlannedNotification _weeklyRecap(DateTime now) {
  // Sunday 19:00, this week's if it is still ahead, otherwise next week's.
  final daysToSunday = (DateTime.sunday - now.weekday) % 7;
  var when = DateTime(now.year, now.month, now.day + daysToSunday, 19);
  if (!when.isAfter(now)) when = when.add(const Duration(days: 7));
  return PlannedNotification(
    id: notificationId(NotificationKind.weeklyRecap, ''),
    when: when,
    kind: NotificationKind.weeklyRecap,
    title: 'Your week with Saarthi',
    body: 'See what you finished and the hours you work best.',
  );
}

/// Two days from now at 10:00. Every sync moves it forward again, so it only
/// ever fires for someone who has not opened the app since.
PlannedNotification _comeBack(DateTime now) => PlannedNotification(
  id: notificationId(NotificationKind.comeBack, ''),
  when: DateTime(now.year, now.month, now.day + 2, 10),
  kind: NotificationKind.comeBack,
  title: 'Your plan is waiting',
  body: 'Open Saarthi to line up the next few days.',
);

List<ScheduledSlotDto> _sessionsOn(List<ScheduledSlotDto> slots, DateTime day) =>
    slots
        .where(
          (s) =>
              !_noSessionReminders.contains(s.status) &&
              s.start.year == day.year &&
              s.start.month == day.month &&
              s.start.day == day.day,
        )
        .toList()
      ..sort((a, b) => a.start.compareTo(b.start));

String _dayKey(DateTime d) => '${d.year}-${d.month}-${d.day}';

PlannedNotification _safetyNet(DateTime lastReminder) {
  final nextDay = lastReminder.add(const Duration(days: 1));
  return PlannedNotification(
    id: notificationId(NotificationKind.safetyNet, ''),
    when: DateTime(nextDay.year, nextDay.month, nextDay.day, 9),
    kind: NotificationKind.safetyNet,
    title: 'Keep your reminders coming',
    body: 'Open Saarthi so it can line up your next sessions.',
  );
}

/// A one-off reminder [after] from [now], for Snooze or "need more time". It
/// carries [actions] so the follow-up still has its buttons.
PlannedNotification snoozedReminder({
  required String taskId,
  String? slotId,
  required String title,
  required String body,
  required DateTime now,
  required Duration after,
  required List<NotificationAction> actions,
}) {
  final when = now.add(after);
  return PlannedNotification(
    id: notificationId(
      NotificationKind.snoozed,
      '$taskId:${when.millisecondsSinceEpoch}',
    ),
    when: when,
    kind: NotificationKind.snoozed,
    title: title,
    body: body,
    taskId: taskId,
    slotId: slotId,
    actions: actions,
  );
}

/// Moves [t] out of the quiet hours [start]–[end] to the end of the window,
/// unchanged otherwise. Handles a window that does not cross midnight too
/// (e.g. 13–15 for an afternoon nap), and an empty one (start == end).
@visibleForTesting
DateTime outsideQuietHours(
  DateTime t, {
  int start = quietStartHour,
  int end = quietEndHour,
}) => quietHoursApplied(t, start: start, end: end);

/// See [outsideQuietHours].
DateTime quietHoursApplied(
  DateTime t, {
  required int start,
  required int end,
}) {
  if (start == end) return t;
  final h = t.hour;
  if (start > end) {
    // Crosses midnight, e.g. 22–08.
    if (h >= start) {
      final next = t.add(const Duration(days: 1));
      return DateTime(next.year, next.month, next.day, end);
    }
    if (h < end) return DateTime(t.year, t.month, t.day, end);
    return t;
  }
  if (h >= start && h < end) return DateTime(t.year, t.month, t.day, end);
  return t;
}

/// A stable id for one notification, so replanning replaces it instead of
/// adding a duplicate. FNV-1a, because Dart's own String.hashCode is not
/// promised to be stable between runs. Kept to 31 bits: Android needs a
/// positive 32-bit int.
int notificationId(NotificationKind kind, String key) {
  var hash = 0x811c9dc5;
  for (final unit in '${kind.name}:$key'.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash & 0x7fffffff;
}

String _time(DateTime t) => DateFormat('h:mm a').format(t);

String _relativeDay(DateTime day, DateTime from) {
  final a = DateTime(from.year, from.month, from.day);
  final b = DateTime(day.year, day.month, day.day);
  // Rounded rather than inDays: across a daylight-saving change two midnights
  // can be 23 hours apart, which inDays would call 0.
  return switch ((b.difference(a).inHours / 24).round()) {
    0 => 'today',
    1 => 'tomorrow',
    _ => 'on ${DateFormat('EEEE').format(day)}',
  };
}

import '../api/dto/slot_dto.dart';

/// What moved in the schedule since the user last looked.
///
/// The backend re-plans on its own more often than the app used to admit:
/// "Plan my day" re-places every unpinned task, and a completion check that is
/// snoozed, or left unanswered for 10 minutes, stretches that task by 30
/// minutes and then re-plans *everything* movable around it
/// (`services/completion_service.py`, `stretch`). None of those runs tells the
/// app what changed, so the app compares the sessions it has already shown the
/// user against the server's current ones and reports the difference.

/// One session's time.
class SessionSpan {
  const SessionSpan(this.start, this.end);

  final DateTime start;
  final DateTime end;

  @override
  bool operator ==(Object other) =>
      other is SessionSpan && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'SessionSpan($start–$end)';
}

/// A task's upcoming sessions, earliest first.
class TaskSessions {
  const TaskSessions(this.taskId, this.title, this.spans);

  final String taskId;
  final String title;
  final List<SessionSpan> spans;

  DateTime get firstStart => spans.first.start;
  DateTime get lastEnd => spans.last.end;

  /// The same task, keeping only the sessions still running or ahead at [now],
  /// plus any that started at one of [stillThere] — a session whose original
  /// end has passed but which the server has since stretched.
  TaskSessions after(DateTime now, {Set<DateTime> stillThere = const {}}) =>
      TaskSessions(
        taskId,
        title,
        spans
            .where((s) => s.end.isAfter(now) || stillThere.contains(s.start))
            .toList(),
      );
}

/// The upcoming sessions at one moment, grouped by task.
class ScheduleSnapshot {
  const ScheduleSnapshot(this.takenAt, this.byTask);

  /// Groups `GET /schedule/upcoming` rows by task. [takenAt] is the IST wall
  /// clock the rows were fetched at.
  factory ScheduleSnapshot.fromSlots(
    Iterable<ScheduledSlotDto> slots,
    DateTime takenAt,
  ) {
    final spans = <String, List<SessionSpan>>{};
    final titles = <String, String>{};
    for (final s in slots) {
      (spans[s.taskId] ??= []).add(SessionSpan(s.start, s.end));
      titles[s.taskId] = s.title;
    }
    return ScheduleSnapshot(takenAt, {
      for (final e in spans.entries)
        e.key: TaskSessions(
          e.key,
          titles[e.key]!,
          e.value..sort((a, b) => a.start.compareTo(b.start)),
        ),
    });
  }

  final DateTime takenAt;
  final Map<String, TaskSessions> byTask;

  /// This snapshot with [taskIds] taken from [latest] instead.
  ///
  /// For changes the user made on purpose (dragging a block, picking a time):
  /// the app already confirmed those, so they become part of what the user has
  /// seen rather than being reported back as "moved".
  ScheduleSnapshot adopt(ScheduleSnapshot latest, Set<String> taskIds) {
    if (taskIds.isEmpty) return this;
    final merged = Map<String, TaskSessions>.of(byTask);
    for (final id in taskIds) {
      final now = latest.byTask[id];
      if (now == null) {
        merged.remove(id);
      } else {
        merged[id] = now;
      }
    }
    return ScheduleSnapshot(takenAt, merged);
  }
}

enum ScheduleChangeKind {
  /// Had no upcoming session before, has one now.
  placed,

  /// Its sessions are at different times.
  moved,

  /// Same start, ends later: the backend stretched it (more time).
  extended,

  /// Had upcoming sessions and now has none, though the task is still open:
  /// the planner could no longer fit it.
  dropped,
}

class ScheduleChange {
  const ScheduleChange({
    required this.taskId,
    required this.title,
    required this.kind,
    this.before,
    this.after,
  });

  final String taskId;
  final String title;
  final ScheduleChangeKind kind;

  /// The task's sessions as the user last saw them (null when [placed]).
  final TaskSessions? before;

  /// The task's sessions now (null when [dropped]).
  final TaskSessions? after;

  /// When this change happens, for ordering: its new time, or for a dropped
  /// task the time it used to have.
  DateTime get sortKey => (after ?? before)!.firstStart;

  @override
  String toString() => 'ScheduleChange($kind, $title)';
}

/// What changed between what the user saw ([seen]) and the server's
/// schedule now ([latest]).
///
/// - Sessions in [seen] that ended before [latest] was taken are ignored, so
///   time simply passing is never reported.
/// - A task whose sessions disappeared counts as [ScheduleChangeKind.dropped]
///   only when [isOpen] says it still needs doing. Finished, dropped or deleted
///   tasks lose their sessions as a matter of course.
List<ScheduleChange> diffSchedules(
  ScheduleSnapshot seen,
  ScheduleSnapshot latest, {
  required bool Function(String taskId) isOpen,
}) {
  final now = latest.takenAt;
  final changes = <ScheduleChange>[];
  final ids = {...seen.byTask.keys, ...latest.byTask.keys};
  for (final id in ids) {
    final current = latest.byTask[id];
    final was = seen.byTask[id]?.after(
      now,
      stillThere: {...?current?.spans.map((s) => s.start)},
    );
    final had = was != null && was.spans.isNotEmpty;
    final has = current != null && current.spans.isNotEmpty;

    if (!had && !has) continue;
    if (!had) {
      changes.add(
        ScheduleChange(
          taskId: id,
          title: current!.title,
          kind: ScheduleChangeKind.placed,
          after: current,
        ),
      );
      continue;
    }
    if (!has) {
      if (isOpen(id)) {
        changes.add(
          ScheduleChange(
            taskId: id,
            title: was.title,
            kind: ScheduleChangeKind.dropped,
            before: was,
          ),
        );
      }
      continue;
    }
    if (_sameSpans(was.spans, current.spans)) continue;
    final stretched =
        was.firstStart == current.firstStart &&
        current.lastEnd.isAfter(was.lastEnd);
    changes.add(
      ScheduleChange(
        taskId: id,
        title: current.title,
        kind: stretched
            ? ScheduleChangeKind.extended
            : ScheduleChangeKind.moved,
        before: was,
        after: current,
      ),
    );
  }
  changes.sort((a, b) => a.sortKey.compareTo(b.sortKey));
  return changes;
}

bool _sameSpans(List<SessionSpan> a, List<SessionSpan> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

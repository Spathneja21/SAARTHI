import '../api/dto/commitment_dto.dart';
import '../api/dto/notification_dto.dart';
import '../api/dto/slot_dto.dart';
import '../api/dto/task_dto.dart';
import 'schedule_diff.dart';

/// Tasks the user has to answer for, worked out from what the app already
/// loads: the tasks, the server's open check-ins and the sessions.
///
/// The backend's loop leaves tasks in states nothing else on screen shows:
/// - a check-in ("Did you finish?") waits once a task's **last** session ends;
/// - after two hours without an answer the task goes on hold (`paused`);
/// - a task left `in_progress` with no session ahead never gets a check-in
///   (they're only created within 6 hours of a session ending);
/// - a task past its deadline is still placed, after the deadline;
/// - a task that didn't fit before its deadline is placed after it anyway
///   (the planner only warns, and chat calls it "some tasks");
/// - a task the planner couldn't fit has no time at all;
/// - a commitment added after a session was planned sits on top of it until
///   the next plan, and a pinned session stays under it for good (the
///   server re-plans nothing when a commitment changes);
/// - the earlier sessions of a split task are never asked about, and one
///   that was missed (the task never started) just sits in the past.
///
/// Each gets one row with one question. A task appears once, under the most
/// pressing of these.
enum AttentionKind {
  /// The planner proposed a time and the user hasn't kept or changed it.
  proposed,

  /// Its time ended and the server is asking whether it's finished.
  checkIn,

  /// A session ahead sits on a commitment (a class, sleep) added after it
  /// was planned.
  clash,

  /// No answer for a while, so the server stopped stretching it (paused).
  onHold,

  /// `in_progress`, with no session ahead and no check-in to answer.
  stuck,

  /// The deadline has passed and it isn't finished.
  overdue,

  /// Still due later, but its time is planned (at least partly) after the
  /// deadline: the planner couldn't fit it before.
  late,

  /// One session of a split task ended without the task ever being started:
  /// the time was missed. Later sessions are still ahead.
  pieceMissed,

  /// One session of a split task ended after the user started on it; later
  /// ones are still ahead.
  pieceEnded,

  /// Waiting for a time: never placed, or the planner couldn't fit it.
  unplaced,
}

/// What a row's buttons can do.
enum AttentionAction {
  keep,
  changeTime,
  done,
  partlyDone,
  moreTime,
  move,
  newDeadline,
  drop,
  findTime,
  onTrack,
}

/// A session that runs into a commitment.
class Clash {
  const Clash({
    required this.session,
    required this.title,
    required this.start,
    required this.end,
  });

  final ScheduledSlotDto session;

  /// The commitment's title and when it is that day.
  final String title;
  final DateTime start;
  final DateTime end;

  /// The user chose this time, so the planner won't move it.
  bool get pinned => !session.isAiPlaced;
}

class AttentionItem {
  const AttentionItem({
    required this.task,
    required this.kind,
    this.check,
    this.piece,
    this.pieceIndex,
    this.pieceCount,
    this.nextSession,
    this.lateUntil,
    this.clash,
  });

  final TaskDto task;
  final AttentionKind kind;

  /// The open completion check, when the server has one for this task.
  final ServerNotificationDto? check;

  /// For [AttentionKind.pieceEnded] and [AttentionKind.pieceMissed]: the
  /// session that just ended, its
  /// 1-based number and how many sessions the task has today and ahead.
  final ScheduledSlotDto? piece;
  final int? pieceIndex;
  final int? pieceCount;

  /// The task's next session, if it has one ahead.
  final SessionSpan? nextSession;

  /// For [AttentionKind.late]: when its planned time ends (after the deadline).
  final DateTime? lateUntil;

  /// For [AttentionKind.clash]: the session and what it runs into.
  final Clash? clash;

  /// The buttons for this row, most likely answer first.
  List<AttentionAction> get actions => switch (kind) {
    AttentionKind.proposed => const [
      AttentionAction.keep,
      AttentionAction.changeTime,
    ],
    AttentionKind.checkIn => const [
      AttentionAction.done,
      AttentionAction.partlyDone,
      AttentionAction.moreTime,
      AttentionAction.move,
    ],
    // A planner-placed session can simply be placed again; a pinned one is
    // the user's to move.
    AttentionKind.clash =>
      clash!.pinned
          ? const [AttentionAction.move, AttentionAction.drop]
          : const [AttentionAction.findTime, AttentionAction.move],
    AttentionKind.onHold => [
      AttentionAction.done,
      AttentionAction.partlyDone,
      if (check != null) AttentionAction.moreTime,
      AttentionAction.move,
      AttentionAction.drop,
    ],
    AttentionKind.stuck => const [
      AttentionAction.done,
      AttentionAction.partlyDone,
      AttentionAction.drop,
    ],
    AttentionKind.overdue => const [
      AttentionAction.newDeadline,
      AttentionAction.done,
      AttentionAction.drop,
    ],
    AttentionKind.late => const [
      AttentionAction.move,
      AttentionAction.newDeadline,
      AttentionAction.drop,
    ],
    // "Find a new time" moves just the missed session (the others stay put).
    // "I did it": worked on it without pressing Start.
    AttentionKind.pieceMissed => const [
      AttentionAction.findTime,
      AttentionAction.onTrack,
    ],
    AttentionKind.pieceEnded => const [
      AttentionAction.onTrack,
      AttentionAction.partlyDone,
      AttentionAction.done,
    ],
    AttentionKind.unplaced => const [
      AttentionAction.findTime,
      AttentionAction.newDeadline,
      AttentionAction.drop,
    ],
  };

  /// Stable per question, so "On track" can be remembered for one session
  /// without hiding the next.
  String get key => switch (kind) {
    AttentionKind.pieceEnded ||
    AttentionKind.pieceMissed => 'piece:${piece!.slotId}',
    _ => '${kind.name}:${task.id}',
  };

  /// Whether the row can be hidden with its ×. A proposal can't: Keep or
  /// Change time is its answer.
  bool get canDismiss => kind != AttentionKind.proposed;

  /// What a × (or "On track") hides: this question about this situation.
  /// When the situation changes (a new plan time, a new deadline, another
  /// check-in) the key changes too, and the row comes back.
  String get dismissKey {
    String ms(DateTime? t) => '${t?.millisecondsSinceEpoch}';
    final id = task.id;
    return switch (kind) {
      AttentionKind.pieceEnded || AttentionKind.pieceMissed => key,
      AttentionKind.checkIn => 'checkIn:$id:${check?.id}',
      AttentionKind.clash =>
        'clash:${clash!.session.slotId}:${ms(clash!.session.start)}:'
            '${ms(clash!.start)}',
      AttentionKind.onHold => 'onHold:$id:${ms(task.updatedAt)}',
      AttentionKind.stuck => 'stuck:$id:${ms(task.startedAt)}',
      AttentionKind.overdue => 'overdue:$id:${ms(task.deadline)}',
      AttentionKind.late => 'late:$id:${ms(task.deadline)}:${ms(lateUntil)}',
      AttentionKind.unplaced => 'unplaced:$id:${ms(task.updatedAt)}',
      AttentionKind.proposed => key,
    };
  }

  @override
  String toString() => 'AttentionItem(${kind.name}, ${task.title})';
}

/// Finished with: nothing left to ask. `skipped` tasks only come back when the
/// app places them by id, which Skip does straight away.
bool _closed(TaskStatus s) =>
    s == TaskStatus.completed ||
    s == TaskStatus.abandoned ||
    s == TaskStatus.skipped;

/// Everything that needs an answer, most pressing first.
///
/// - [due] is the inbox (`GET /notifications?scope=due`).
/// - [upcoming] is the server's sessions still ahead (from
///   `ScheduleSlotStore.latestSnapshot`). When it's null the app hasn't
///   checked yet, and "stuck" isn't judged, rather than guessed.
/// - [todaySlots] are today's sessions, past ones included, for the pieces of
///   split tasks.
/// - [dropped] are tasks a re-plan just left without a time.
/// - [dismissed] are [AttentionItem.dismissKey]s the user hid with × or
///   answered "On track".
/// - [proposed] are tasks whose planned time is still only a proposal.
/// - [sessions] are the sessions ahead (`ScheduleSlotStore.upcomingSlots`) and
///   [commitments] the user's fixed time, for clashes between them.
List<AttentionItem> needsAttention({
  required List<TaskDto> tasks,
  required List<ServerNotificationDto> due,
  required ScheduleSnapshot? upcoming,
  required List<ScheduledSlotDto> todaySlots,
  required DateTime now,
  Set<String> dropped = const {},
  Set<String> dismissed = const {},
  Set<String> proposed = const {},
  List<ScheduledSlotDto> sessions = const [],
  List<FixedCommitmentDto> commitments = const [],
}) {
  final clashes = <String, Clash>{};
  for (final s in sessions) {
    if (!s.end.isAfter(now) || clashes.containsKey(s.taskId)) continue;
    final c = clashOf(s, commitments);
    if (c != null) clashes[s.taskId] = c;
  }
  final checks = <String, ServerNotificationDto>{
    for (final n in due)
      if (n.taskId != null &&
          n.kind == ServerNotificationKind.completionCheck &&
          n.status.isOpen)
        n.taskId!: n,
  };

  final items = <AttentionItem>[];
  for (final task in tasks) {
    if (_closed(task.status)) continue;
    final check = checks[task.id];
    final ahead = upcoming?.byTask[task.id]?.after(now);
    final next = (ahead == null || ahead.spans.isEmpty)
        ? null
        : ahead.spans.first;

    AttentionItem item(AttentionKind kind) =>
        AttentionItem(task: task, kind: kind, check: check, nextSession: next);

    if (proposed.contains(task.id) && next != null) {
      items.add(item(AttentionKind.proposed));
      continue;
    }
    if (task.status == TaskStatus.paused) {
      items.add(item(AttentionKind.onHold));
      continue;
    }
    if (check != null) {
      items.add(item(AttentionKind.checkIn));
      continue;
    }
    final clash = clashes[task.id];
    if (clash != null) {
      items.add(
        AttentionItem(
          task: task,
          kind: AttentionKind.clash,
          check: check,
          nextSession: next,
          clash: clash,
        ),
      );
      continue;
    }
    if (task.status == TaskStatus.inProgress && upcoming != null) {
      // A stretched session still running counts as ahead, so a task being
      // worked on right now is not "stuck".
      if (next == null) {
        items.add(item(AttentionKind.stuck));
        continue;
      }
    }
    final deadline = task.deadline;
    if (deadline != null && deadline.isBefore(now)) {
      items.add(item(AttentionKind.overdue));
      continue;
    }
    final finish = lateFinish(task, upcoming);
    if (finish != null) {
      items.add(
        AttentionItem(
          task: task,
          kind: AttentionKind.late,
          check: check,
          nextSession: next,
          lateUntil: finish,
        ),
      );
      continue;
    }
    final piece = _endedPiece(task, todaySlots, upcoming, now);
    if (piece != null && !dismissed.contains('piece:${piece.$1.slotId}')) {
      // Never started: "How did it go?" makes no sense; it was missed.
      final missed =
          task.status == TaskStatus.scheduled && task.startedAt == null;
      items.add(
        AttentionItem(
          task: task,
          kind: missed ? AttentionKind.pieceMissed : AttentionKind.pieceEnded,
          piece: piece.$1,
          pieceIndex: piece.$2,
          pieceCount: piece.$3,
          nextSession: next,
        ),
      );
      continue;
    }
    if (task.needsPlanning || (dropped.contains(task.id) && next == null)) {
      items.add(item(AttentionKind.unplaced));
    }
  }
  // Hidden with their × (or "On track"), while nothing about them changed.
  items.removeWhere((i) => i.canDismiss && dismissed.contains(i.dismissKey));
  items.sort((a, b) {
    final byKind = a.kind.index.compareTo(b.kind.index);
    if (byKind != 0) return byKind;
    return _when(a).compareTo(_when(b));
  });
  return items;
}

/// The first commitment [session] runs into, or null. Checks the session's
/// own day and the next (a session can run past midnight).
Clash? clashOf(ScheduledSlotDto session, List<FixedCommitmentDto> commitments) {
  final day = DateTime(
    session.start.year,
    session.start.month,
    session.start.day,
  );
  for (final d in [day, day.add(const Duration(days: 1))]) {
    for (final c in commitments) {
      if (!c.isActive || !c.occursOn(d)) continue;
      final start = d.add(Duration(minutes: c.startMinute));
      final end = d.add(Duration(minutes: c.endMinute));
      if (session.start.isBefore(end) && start.isBefore(session.end)) {
        return Clash(session: session, title: c.title, start: start, end: end);
      }
    }
  }
  return null;
}

/// When [task]'s planned time ends, if that's after its deadline; null when
/// it finishes in time, has no deadline or no time planned.
DateTime? lateFinish(TaskDto task, ScheduleSnapshot? upcoming) {
  final deadline = task.deadline;
  final spans = upcoming?.byTask[task.id]?.spans;
  if (deadline == null || spans == null || spans.isEmpty) return null;
  final end = spans.map((s) => s.end).reduce((a, b) => a.isAfter(b) ? a : b);
  return end.isAfter(deadline) ? end : null;
}

/// The latest of today's sessions of [task] that has ended while another is
/// still ahead, with its number and the session count; null if none.
///
/// The server only checks in after a task's last session, so this is the only
/// place the earlier ones are asked about.
(ScheduledSlotDto, int, int)? _endedPiece(
  TaskDto task,
  List<ScheduledSlotDto> todaySlots,
  ScheduleSnapshot? upcoming,
  DateTime now,
) {
  if (task.status != TaskStatus.scheduled &&
      task.status != TaskStatus.inProgress) {
    return null;
  }
  final today = todaySlots.where((s) => s.taskId == task.id).toList()
    ..sort((a, b) => a.start.compareTo(b.start));
  final ended = today.where((s) => !s.end.isAfter(now)).toList();
  if (ended.isEmpty) return null;
  final last = ended.last;
  // Sessions after this one: later today, or on later days.
  final laterToday = today.where((s) => s.start.isAfter(last.start)).length;
  final laterDays =
      upcoming?.byTask[task.id]?.spans
          .where((s) => s.start.isAfter(last.start))
          .where((s) => !today.any((t) => t.start == s.start))
          .length ??
      0;
  if (laterToday + laterDays == 0) return null;
  final index = today.indexOf(last) + 1;
  return (last, index, today.length + laterDays);
}

DateTime _when(AttentionItem i) =>
    i.clash?.session.start ??
    i.check?.dueAt ??
    i.piece?.end ??
    i.task.deadline ??
    i.nextSession?.start ??
    i.task.createdAt;

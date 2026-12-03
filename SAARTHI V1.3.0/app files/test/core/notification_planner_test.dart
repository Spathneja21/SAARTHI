import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/dto/notification_dto.dart';
import 'package:saarthi/core/api/dto/slot_dto.dart';
import 'package:saarthi/core/api/dto/task_dto.dart';
import 'package:saarthi/core/notifications/notification_planner.dart';
import 'package:saarthi/core/notifications/notification_prefs.dart';

/// Every test runs at Thursday 29 October 2026, 12:00 IST.
final _now = DateTime(2026, 10, 29, 12);

DateTime _at(int day, int hour, [int minute = 0]) =>
    DateTime(2026, 10, day, hour, minute);

ScheduledSlotDto _slot({
  String id = 's1',
  String taskId = 't1',
  String title = 'Gym',
  required DateTime start,
  Duration length = const Duration(hours: 1),
  TaskStatus status = TaskStatus.scheduled,
  double? risk,
}) => ScheduledSlotDto(
  slotId: id,
  taskId: taskId,
  title: title,
  category: TaskCategory.health,
  priority: 3,
  start: start,
  end: start.add(length),
  createdBy: 'ai',
  status: status,
  estimatedDuration: length.inMinutes,
  procrastinationRisk: risk,
);

TaskDto _task({
  String id = 't1',
  String title = 'Report',
  DateTime? deadline,
  TaskStatus status = TaskStatus.scheduled,
  bool? hasActiveSlot = true,
}) => TaskDto(
  id: id,
  title: title,
  category: TaskCategory.deepWork,
  energyRequirement: EnergyLevel.high,
  estimatedDuration: 60,
  priority: 3,
  deadline: deadline,
  status: status,
  procrastinationCount: 0,
  rescheduleCount: 0,
  skipCount: 0,
  createdAt: _now,
  updatedAt: _now,
  hasActiveSlot: hasActiveSlot,
);

/// The digests (briefing, recap, come-back) off, so a test sees only the
/// reminders it is about. They have their own group below.
const _base = NotificationPrefs(
  morningBriefing: false,
  weeklyRecap: false,
  comeBack: false,
);

List<PlannedNotification> _plan({
  List<ScheduledSlotDto> slots = const [],
  List<TaskDto> tasks = const [],
  NotificationPrefs prefs = _base,
  List<ServerNotificationDto>? server,
}) => planNotifications(
  slots: slots,
  tasks: tasks,
  prefs: prefs,
  now: _now,
  serverReminders: server,
);

/// The plan without the safety net, which most tests do not care about.
List<PlannedNotification> _reminders(List<PlannedNotification> plan) =>
    plan.where((n) => n.kind != NotificationKind.safetyNet).toList();

Iterable<NotificationKind> _kinds(List<PlannedNotification> plan) =>
    _reminders(plan).map((n) => n.kind);

void main() {
  group('starting soon', () {
    test('fires 5 minutes before, with Start and Snooze', () {
      final n = _reminders(_plan(slots: [_slot(start: _at(29, 15))])).first;
      expect(n.kind, NotificationKind.startingSoon);
      expect(n.when, _at(29, 14, 55));
      expect(n.title, 'Gym in 5 min');
      expect(n.body, '3:00 PM–4:00 PM');
      expect(n.actions, [NotificationAction.start, NotificationAction.snooze]);
    });

    test('a session likely to slip is flagged earlier and asks for less', () {
      final n = _reminders(
        _plan(slots: [_slot(start: _at(29, 15), risk: 0.7)]),
      ).first;
      expect(n.when, _at(29, 14, 50));
      expect(n.body, contains('just start for 5 minutes'));
    });

    test('follows the lead-time setting, including "at start"', () {
      final n = _reminders(
        _plan(
          slots: [_slot(start: _at(29, 15))],
          prefs: _base.copyWith(leadMinutes: 0),
        ),
      ).first;
      expect(n.when, _at(29, 15));
      expect(n.title, 'Time for Gym');
    });

    test('is not sent for a task already started', () {
      final plan = _plan(
        slots: [_slot(start: _at(29, 15), status: TaskStatus.inProgress)],
      );
      expect(_kinds(plan), isNot(contains(NotificationKind.startingSoon)));
    });
  });

  group('check-in', () {
    test('asks at the end of the session with Done / More time / Skip', () {
      final n = _reminders(
        _plan(slots: [_slot(start: _at(29, 15))]),
      ).firstWhere((n) => n.kind == NotificationKind.checkIn);
      expect(n.when, _at(29, 16));
      expect(n.title, 'Done with Gym?');
      expect(n.actions, [
        NotificationAction.done,
        NotificationAction.moreTime,
        NotificationAction.skip,
      ]);
    });

    test('waits for the last session of a task split in several', () {
      final plan = _plan(
        slots: [
          _slot(id: 'a', start: _at(29, 14)),
          _slot(id: 'b', start: _at(29, 17)),
        ],
      );
      final checkIns = _reminders(
        plan,
      ).where((n) => n.kind == NotificationKind.checkIn).toList();
      expect(checkIns.single.slotId, 'b');
    });

    test('still comes for a task that is in progress', () {
      final plan = _plan(
        slots: [_slot(start: _at(29, 15), status: TaskStatus.inProgress)],
      );
      expect(_kinds(plan), contains(NotificationKind.checkIn));
    });
  });

  group('missed start', () {
    test('is off by default', () {
      final plan = _plan(slots: [_slot(start: _at(29, 15))]);
      expect(_kinds(plan), isNot(contains(NotificationKind.missedStart)));
    });

    test('when on, asks 15 minutes in', () {
      final n = _reminders(
        _plan(
          slots: [_slot(start: _at(29, 15))],
          prefs: _base.copyWith(missedStart: true),
        ),
      ).firstWhere((n) => n.kind == NotificationKind.missedStart);
      expect(n.when, _at(29, 15, 15));
      expect(n.title, 'Still on for Gym?');
    });

    test('is skipped for a session shorter than the wait', () {
      final plan = _plan(
        slots: [_slot(start: _at(29, 15), length: const Duration(minutes: 10))],
        prefs: _base.copyWith(missedStart: true),
      );
      expect(_kinds(plan), isNot(contains(NotificationKind.missedStart)));
    });
  });

  group('deadlines', () {
    test('warns 24 hours ahead, then once it has passed', () {
      final plan = _reminders(_plan(tasks: [_task(deadline: _at(31, 15))]));
      expect(plan.map((n) => (n.kind, n.when)), [
        (NotificationKind.dueSoon, _at(30, 15)),
        (NotificationKind.deadlinePassed, _at(31, 15)),
      ]);
      expect(plan.first.title, 'Report is due tomorrow at 3:00 PM');
      expect(plan.first.body, contains('on track'));
    });

    test('says so when the task is not planned yet', () {
      final n = _reminders(
        _plan(tasks: [_task(deadline: _at(31, 15), hasActiveSlot: false)]),
      ).first;
      expect(n.body, "It isn't planned yet, so plan it now.");
    });

    test('never fires in quiet hours: a 23:59 deadline waits for 8 AM', () {
      final plan = _reminders(_plan(tasks: [_task(deadline: _at(31, 23, 59))]));
      expect(plan.map((n) => n.when), [
        _at(31, 8), // due soon: 30 Oct 23:59 moves to the next morning
        DateTime(2026, 11, 1, 8), // passed: 31 Oct 23:59 likewise
      ]);
    });

    test('nothing for a completed or abandoned task', () {
      for (final status in [TaskStatus.completed, TaskStatus.abandoned]) {
        final plan = _plan(
          tasks: [_task(deadline: _at(31, 15), status: status)],
        );
        expect(plan, isEmpty, reason: status.name);
      }
    });

    test('can be switched off', () {
      final plan = _plan(
        tasks: [_task(deadline: _at(31, 15))],
        prefs: _base.copyWith(deadlines: false),
      );
      expect(plan, isEmpty);
    });
  });

  test('outsideQuietHours moves late and early times to 8 AM', () {
    expect(outsideQuietHours(_at(30, 22, 30)), _at(31, 8));
    expect(outsideQuietHours(_at(30, 6)), _at(30, 8));
    expect(outsideQuietHours(_at(30, 14)), _at(30, 14));
  });

  test('nothing is scheduled in the past', () {
    final plan = _plan(slots: [_slot(start: _at(29, 11))]); // ended at noon
    expect(plan, isEmpty);
  });

  test('completed and skipped sessions get no reminders', () {
    for (final status in [TaskStatus.completed, TaskStatus.skipped]) {
      final plan = _plan(
        slots: [_slot(start: _at(29, 15), status: status)],
      );
      expect(plan, isEmpty, reason: status.name);
    }
  });

  group('limits', () {
    test('a safety net follows the last reminder, next morning at 9', () {
      final plan = _plan(slots: [_slot(start: _at(29, 15))]);
      expect(plan.last.kind, NotificationKind.safetyNet);
      expect(plan.last.when, _at(30, 9));
    });

    test('keeps the soonest 60, plus the safety net, under iOS\'s 64', () {
      final slots = [
        for (var i = 0; i < 40; i++)
          _slot(
            id: 's$i',
            taskId: 't$i',
            start: _now.add(Duration(hours: i + 1)),
          ),
      ];
      final plan = _plan(slots: slots);
      expect(plan.length, maxScheduled + 1);
      final reminders = _reminders(plan);
      for (var i = 1; i < reminders.length; i++) {
        expect(reminders[i].when.isBefore(reminders[i - 1].when), isFalse);
      }
    });

    test('no reminders, no safety net', () {
      expect(_plan(), isEmpty);
    });
  });

  group('ids and payloads', () {
    test('ids are stable, distinct per kind, and positive 31-bit', () {
      final a = notificationId(NotificationKind.startingSoon, 's1');
      expect(notificationId(NotificationKind.startingSoon, 's1'), a);
      expect(notificationId(NotificationKind.checkIn, 's1'), isNot(a));
      expect(a, inInclusiveRange(0, 0x7fffffff));
    });

    test('a payload reads back to what it points at', () {
      final n = _reminders(_plan(slots: [_slot(start: _at(29, 15))])).first;
      final target = NotificationTarget.parse(n.payload)!;
      expect(target.kind, NotificationKind.startingSoon);
      expect(target.taskId, 't1');
      expect(target.slotId, 's1');
    });

    test('a payload this version does not know is ignored', () {
      expect(NotificationTarget.parse('somethingNew|x|y'), isNull);
      expect(NotificationTarget.parse(null), isNull);
    });
  });

  group('snoozed one-offs', () {
    PlannedNotification snooze(Duration after) => snoozedReminder(
      taskId: 't1',
      slotId: 's1',
      title: 'Time for Gym',
      body: 'You snoozed this 5 minutes ago.',
      now: _now,
      after: after,
      actions: const [NotificationAction.start, NotificationAction.snooze],
    );

    test('fires after the delay and keeps its buttons', () {
      final n = snooze(const Duration(minutes: 5));
      expect(n.kind, NotificationKind.snoozed);
      expect(n.when, _now.add(const Duration(minutes: 5)));
      expect(n.actions, [NotificationAction.start, NotificationAction.snooze]);
      expect(
        NotificationTarget.parse(n.payload)!.kind,
        NotificationKind.snoozed,
      );
    });

    test('snoozing again does not overwrite the earlier one', () {
      expect(
        snooze(const Duration(minutes: 5)).id,
        isNot(snooze(const Duration(minutes: 30)).id),
      );
    });

    test('the planner never produces one, so a resync cannot recreate it', () {
      final plan = _plan(
        slots: [_slot(start: _at(29, 15))],
        tasks: [_task(deadline: _at(31, 15))],
        prefs: _base.copyWith(missedStart: true),
      );
      expect(
        plan.map((n) => n.kind),
        isNot(contains(NotificationKind.snoozed)),
      );
    });
  });

  group('server reminders', () {
    ServerNotificationDto remind(
      String id,
      DateTime due, {
      String taskId = 't1',
      ServerNotificationKind kind = ServerNotificationKind.deadlineReminder,
      ServerNotificationStatus status = ServerNotificationStatus.pending,
    }) => ServerNotificationDto(
      id: id,
      taskId: taskId,
      kind: kind,
      title: "'Report' is due in 3 hours",
      body: 'Due Thu 18:00.',
      dueAt: due,
      status: status,
      actions: const ['done', 'snooze'],
    );

    test('replace the app\'s own 24-hour warning, and carry the server id', () {
      final plan = _plan(
        tasks: [_task(deadline: _at(29, 18))],
        server: [remind('n1', _at(29, 15))],
      );
      expect(_kinds(plan), [
        NotificationKind.server,
        NotificationKind.deadlinePassed,
      ]);
      final n = _reminders(plan).first;
      expect(n.when, _at(29, 15));
      expect(n.serverId, 'n1');
      expect(n.actions, [NotificationAction.done, NotificationAction.snooze]);
      expect(NotificationTarget.parse(n.payload)!.serverId, 'n1');
    });

    test('an empty server list means no due-soon, not the fallback', () {
      final plan = _plan(tasks: [_task(deadline: _at(30, 18))], server: []);
      expect(_kinds(plan), [NotificationKind.deadlinePassed]);
    });

    test('without the server, the app falls back to its own warning', () {
      final plan = _plan(tasks: [_task(deadline: _at(30, 18))]);
      expect(_kinds(plan).first, NotificationKind.dueSoon);
    });

    test('move out of quiet hours, unless that lands past the deadline', () {
      final plan = _plan(
        tasks: [_task(deadline: _at(30, 23, 59))],
        server: [
          remind('day', _at(29, 23, 59)), // -> 8 AM on the 30th, still before
          remind('hour', _at(30, 22, 59)), // -> 8 AM on the 31st: too late
        ],
      );
      final server = _reminders(
        plan,
      ).where((n) => n.kind == NotificationKind.server).toList();
      expect(server.map((n) => n.serverId), ['day']);
      expect(server.single.when, _at(30, 8));
    });

    test('a reminder the user set keeps its time, even in quiet hours', () {
      final plan = _plan(
        server: [
          ServerNotificationDto(
            id: 'r1',
            kind: ServerNotificationKind.reminder,
            title: 'Call the bank',
            dueAt: _at(29, 23),
            status: ServerNotificationStatus.pending,
            actions: const ['done', 'snooze'],
          ),
        ],
      );
      final r = _reminders(plan).single;
      expect(r.when, _at(29, 23));
      expect(r.serverId, 'r1');
    });

    test('answered ones and completion checks are not scheduled', () {
      final plan = _plan(
        tasks: [_task(deadline: _at(30, 18))],
        server: [
          remind('a', _at(30, 9), status: ServerNotificationStatus.answered),
          remind('c', _at(30, 9), kind: ServerNotificationKind.completionCheck),
        ],
      );
      expect(_kinds(plan), [NotificationKind.deadlinePassed]);
    });

    test('a passed deadline offers to move the task', () {
      final plan = _plan(tasks: [_task(deadline: _at(30, 18))], server: []);
      expect(_reminders(plan).single.actions, [NotificationAction.move]);
    });
  });

  group('payloads from earlier versions', () {
    test('a three-part payload still parses', () {
      final t = NotificationTarget.parse('checkIn|t1|s1');
      expect(t!.kind, NotificationKind.checkIn);
      expect(t.slotId, 's1');
      expect(t.serverId, isNull);
    });
  });

  group('quiet hours', () {
    test('follow the user\'s window, including one that does not cross midnight', () {
      expect(outsideQuietHours(_at(29, 23), start: 23, end: 7), _at(30, 7));
      expect(outsideQuietHours(_at(29, 14), start: 13, end: 15), _at(29, 15));
      expect(outsideQuietHours(_at(29, 12), start: 13, end: 15), _at(29, 12));
      expect(outsideQuietHours(_at(29, 3), start: 0, end: 0), _at(29, 3));
    });

    test('a later quiet start lets a 22:30 deadline warning through', () {
      final plan = _plan(
        tasks: [_task(deadline: _at(30, 22, 30))],
        server: [],
        prefs: _base.copyWith(quietStart: 23, quietEnd: 7),
      );
      expect(_reminders(plan).single.when, _at(30, 22, 30));
    });
  });

  group('daily rhythm', () {
    test('a briefing on each day with sessions, naming the first', () {
      final plan = _plan(
        slots: [
          _slot(id: 'a', title: 'Gym', start: _at(30, 10)),
          _slot(id: 'b', taskId: 't2', title: 'Essay', start: _at(30, 15)),
        ],
        prefs: _base.copyWith(morningBriefing: true, sessionStart: false, checkIn: false),
      );
      final briefing = _reminders(plan)
          .where((n) => n.kind == NotificationKind.morningBriefing)
          .toList();
      expect(briefing.single.when, _at(30, 8));
      expect(briefing.single.title, 'Today: 2 sessions, first at 10:00 AM');
    });

    test('no briefing for a day without sessions, or one already past', () {
      final plan = _plan(
        slots: [_slot(start: _at(29, 15))], // today; 8 AM has gone
        prefs: _base.copyWith(morningBriefing: true),
      );
      expect(_kinds(plan), isNot(contains(NotificationKind.morningBriefing)));
    });

    test('the wrap-up comes in the evening of days that had sessions', () {
      final plan = _plan(
        slots: [_slot(start: _at(30, 10))],
        prefs: _base.copyWith(eveningWrapUp: true, wrapUpMinutes: 21 * 60),
      );
      final wrap = _reminders(plan)
          .where((n) => n.kind == NotificationKind.eveningWrapUp)
          .single;
      expect(wrap.when, _at(30, 21));
    });

    test('the weekly recap is on Sunday at 7 PM', () {
      final plan = _plan(prefs: _base.copyWith(weeklyRecap: true));
      // Thursday 29 Oct -> Sunday 1 Nov.
      expect(_reminders(plan).single.when, DateTime(2026, 11, 1, 19));
    });

    test('the come-back nudge is two days out, even with nothing else', () {
      final plan = _plan(prefs: _base.copyWith(comeBack: true));
      expect(plan.single.kind, NotificationKind.comeBack);
      expect(plan.single.when, DateTime(2026, 10, 31, 10));
    });

    test('the come-back nudge survives the 60-reminder cap', () {
      final plan = _plan(
        slots: [
          for (var i = 0; i < 80; i++)
            _slot(id: 's$i', taskId: 't$i', start: _now.add(Duration(hours: i + 1))),
        ],
        prefs: _base.copyWith(comeBack: true),
      );
      expect(plan.last.kind, NotificationKind.comeBack);
      expect(plan.length, maxScheduled + 2); // + safety net + come-back
    });
  });
}

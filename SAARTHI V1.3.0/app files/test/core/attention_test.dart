import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/dto/commitment_dto.dart';
import 'package:saarthi/core/api/dto/notification_dto.dart';
import 'package:saarthi/core/api/dto/slot_dto.dart';
import 'package:saarthi/core/api/dto/task_dto.dart';
import 'package:saarthi/core/data/attention.dart';
import 'package:saarthi/core/data/schedule_diff.dart';
import 'package:saarthi/features/home/widgets/attention_section.dart';

/// Mon 30 Nov 2026, 6 PM IST.
final now = DateTime(2026, 11, 30, 18);

TaskDto task(
  String id, {
  TaskStatus status = TaskStatus.scheduled,
  DateTime? deadline,
  bool? hasSlot = true,
  DateTime? startedAt,
}) => TaskDto(
  id: id,
  title: id,
  category: TaskCategory.deepWork,
  energyRequirement: EnergyLevel.medium,
  estimatedDuration: 60,
  priority: 5,
  deadline: deadline ?? DateTime(2026, 12, 4, 18),
  status: status,
  procrastinationCount: 0,
  rescheduleCount: 0,
  skipCount: 0,
  createdAt: DateTime(2026, 11, 20),
  updatedAt: DateTime(2026, 11, 20),
  startedAt: startedAt,
  hasActiveSlot: hasSlot,
);

ScheduledSlotDto slot(String taskId, DateTime start, DateTime end) =>
    ScheduledSlotDto(
      slotId: '$taskId@${start.hour}',
      taskId: taskId,
      title: taskId,
      category: TaskCategory.deepWork,
      priority: 5,
      start: start,
      end: end,
      createdBy: 'ai',
      status: TaskStatus.scheduled,
      estimatedDuration: 60,
    );

ServerNotificationDto check(String taskId, {String? response}) =>
    ServerNotificationDto(
      id: 'n-$taskId',
      taskId: taskId,
      kind: ServerNotificationKind.completionCheck,
      title: "Did you finish '$taskId'?",
      dueAt: DateTime(2026, 11, 30, 17, 30),
      status: ServerNotificationStatus.pending,
      actions: const ['done', 'snooze'],
      response: response,
    );

ScheduleSnapshot ahead(List<ScheduledSlotDto> slots) =>
    ScheduleSnapshot.fromSlots(slots, now);

List<AttentionItem> run({
  required List<TaskDto> tasks,
  List<ServerNotificationDto> due = const [],
  List<ScheduledSlotDto> upcoming = const [],
  List<ScheduledSlotDto> today = const [],
  bool knowUpcoming = true,
  Set<String> dismissed = const {},
}) => needsAttention(
  tasks: tasks,
  due: due,
  upcoming: knowUpcoming ? ahead(upcoming) : null,
  todaySlots: today,
  now: now,
  dismissed: dismissed,
);

void main() {
  test('nothing to answer: empty', () {
    final later = slot(
      'Essay',
      DateTime(2026, 12, 1, 10),
      DateTime(2026, 12, 1, 11),
    );
    expect(run(tasks: [task('Essay')], upcoming: [later]), isEmpty);
  });

  test('an open check-in is asked first', () {
    final items = run(
      tasks: [task('Essay', status: TaskStatus.inProgress)],
      due: [check('Essay')],
    );
    expect(items.single.kind, AttentionKind.checkIn);
    expect(items.single.actions.first, AttentionAction.done);
    expect(items.single.actions, contains(AttentionAction.moreTime));
  });

  test('on hold (paused): More time only while the check-in is open', () {
    final held = run(
      tasks: [task('Essay', status: TaskStatus.paused)],
      due: [check('Essay')],
    ).single;
    expect(held.kind, AttentionKind.onHold);
    expect(held.actions, contains(AttentionAction.moreTime));
    final noCheck = run(
      tasks: [task('Essay', status: TaskStatus.paused)],
    ).single;
    expect(noCheck.actions, isNot(contains(AttentionAction.moreTime)));
  });

  test('"1st task": in progress for weeks with nothing ahead is stuck', () {
    final items = run(
      tasks: [
        task(
          '1st task',
          status: TaskStatus.inProgress,
          startedAt: DateTime(2026, 10, 24, 10),
          deadline: DateTime(2026, 12, 10),
        ),
      ],
    );
    expect(items.single.kind, AttentionKind.stuck);
    expect(
      attentionDetail(items.single, now: now),
      contains('In progress since Sat 24 Oct'),
    );
  });

  test('in progress with a session running now is not stuck', () {
    final running = slot(
      'Essay',
      DateTime(2026, 11, 30, 17),
      DateTime(2026, 11, 30, 19),
    );
    expect(
      run(
        tasks: [task('Essay', status: TaskStatus.inProgress)],
        upcoming: [running],
      ),
      isEmpty,
    );
  });

  test('stuck is not guessed before the sessions are known', () {
    expect(
      run(
        tasks: [task('Essay', status: TaskStatus.inProgress)],
        knowUpcoming: false,
      ),
      isEmpty,
    );
  });

  test('"Have food": past its deadline yet still placed is overdue', () {
    final placed = slot(
      'Have food',
      DateTime(2026, 12, 1, 7),
      DateTime(2026, 12, 1, 9),
    );
    final item = run(
      tasks: [task('Have food', deadline: DateTime(2026, 11, 27, 15))],
      upcoming: [placed],
    ).single;
    expect(item.kind, AttentionKind.overdue);
    expect(item.actions.first, AttentionAction.newDeadline);
    expect(
      attentionDetail(item, now: now),
      'Was due Fri 27 Nov, 3:00 PM. Still planned Tomorrow 7:00 AM.',
    );
  });

  test('"Study sesh": due later but planned past its deadline is late', () {
    final due = DateTime(2026, 12, 1, 14);
    final item = run(
      tasks: [task('Study sesh', deadline: due)],
      upcoming: [
        slot(
          'Study sesh',
          DateTime(2026, 12, 1, 14, 50),
          DateTime(2026, 12, 1, 16, 20),
        ),
        slot(
          'Study sesh',
          DateTime(2026, 12, 1, 16, 50),
          DateTime(2026, 12, 1, 17, 20),
        ),
      ],
    ).single;
    expect(item.kind, AttentionKind.late);
    expect(item.lateUntil, DateTime(2026, 12, 1, 17, 20));
    expect(item.actions, [
      AttentionAction.move,
      AttentionAction.newDeadline,
      AttentionAction.drop,
    ]);
    expect(
      attentionDetail(item, now: now),
      "Due Tomorrow 2:00 PM, but there wasn't room before then: it runs until "
      'Tomorrow 5:20 PM. Move it, or give it more time.',
    );
  });

  test('× hides a row until its situation changes', () {
    final due = DateTime(2026, 12, 1, 14);
    List<AttentionItem> late(DateTime until, Set<String> hidden) => run(
      tasks: [task('Study sesh', deadline: due)],
      upcoming: [
        slot('Study sesh', until.subtract(const Duration(hours: 1)), until),
      ],
      dismissed: hidden,
    );
    final first = late(DateTime(2026, 12, 1, 17), const {}).single;
    expect(first.canDismiss, isTrue);
    expect(late(DateTime(2026, 12, 1, 17), {first.dismissKey}), isEmpty);
    // Re-planned to run later still: a different situation, so it's back.
    expect(late(DateTime(2026, 12, 1, 19), {first.dismissKey}), hasLength(1));
  });

  test('planned in time is not late', () {
    expect(
      run(
        tasks: [task('On time', deadline: DateTime(2026, 12, 1, 14))],
        upcoming: [
          slot('On time', DateTime(2026, 12, 1, 9), DateTime(2026, 12, 1, 14)),
        ],
      ),
      isEmpty,
    );
  });

  group('clash with a commitment added later', () {
    final cls = FixedCommitmentDto(
      id: 'c1',
      title: 'Class',
      recurrence: CommitmentRecurrence.oneTime,
      specificDate: DateTime(2026, 12, 1),
      startMinute: 9 * 60,
      endMinute: 12 * 60,
      isActive: true,
    );
    ScheduledSlotDto session(String id, int hour, {String by = 'ai'}) =>
        ScheduledSlotDto(
          slotId: '$id@$hour',
          taskId: id,
          title: id,
          category: TaskCategory.deepWork,
          priority: 5,
          start: DateTime(2026, 12, 1, hour),
          end: DateTime(2026, 12, 1, hour + 1),
          createdBy: by,
          status: TaskStatus.scheduled,
          estimatedDuration: 60,
        );
    List<AttentionItem> withClass(ScheduledSlotDto s) => needsAttention(
      tasks: [task(s.taskId)],
      due: const [],
      upcoming: ahead([s]),
      todaySlots: const [],
      now: now,
      sessions: [s],
      commitments: [cls],
    );

    test('a planner session under it: Find a time', () {
      final item = withClass(session('Study', 10)).single;
      expect(item.kind, AttentionKind.clash);
      expect(attentionQuestion(item), 'Clashes with Class');
      expect(item.actions.first, AttentionAction.findTime);
      expect(
        attentionDetail(item, now: now),
        'Planned Tomorrow 10:00 AM, during Class (9:00 AM–12:00 PM).',
      );
    });

    test('a pinned session under it: the user moves it', () {
      final item = withClass(session('Call', 10, by: 'user')).single;
      expect(item.actions, [AttentionAction.move, AttentionAction.drop]);
      expect(
        attentionDetail(item, now: now),
        endsWith("so Saarthi won't move it."),
      );
    });

    test('right after it, not on it: no clash', () {
      expect(withClass(session('Study', 12)), isEmpty);
    });
  });

  test('a split task\'s session that was never started is missed', () {
    final first = slot(
      'Essay',
      DateTime(2026, 11, 30, 14),
      DateTime(2026, 11, 30, 15),
    );
    final second = slot(
      'Essay',
      DateTime(2026, 11, 30, 20),
      DateTime(2026, 11, 30, 21),
    );
    final item = run(
      tasks: [task('Essay')],
      today: [first, second],
      upcoming: [second],
    ).single;
    expect(item.kind, AttentionKind.pieceMissed);
    expect(item.actions, [AttentionAction.findTime, AttentionAction.onTrack]);
    expect(item.key, 'piece:${first.slotId}');
  });

  test(
    'an earlier session of a split task is asked about; On track hides it',
    () {
      final first = slot(
        'Essay',
        DateTime(2026, 11, 30, 14),
        DateTime(2026, 11, 30, 15),
      );
      final second = slot(
        'Essay',
        DateTime(2026, 11, 30, 20),
        DateTime(2026, 11, 30, 21),
      );
      final items = run(
        tasks: [
          task(
            'Essay',
            status: TaskStatus.inProgress,
            startedAt: DateTime(2026, 11, 30, 14, 5),
          ),
        ],
        today: [first, second],
        upcoming: [second],
      );
      expect(items.single.kind, AttentionKind.pieceEnded);
      expect(items.single.pieceIndex, 1);
      expect(items.single.pieceCount, 2);
      expect(
        run(
          tasks: [task('Essay')],
          today: [first, second],
          upcoming: [second],
          dismissed: {items.single.key},
        ),
        isEmpty,
      );
    },
  );

  test('the last session ending is left to the server check-in', () {
    final only = slot(
      'Essay',
      DateTime(2026, 11, 30, 14),
      DateTime(2026, 11, 30, 15),
    );
    expect(run(tasks: [task('Essay')], today: [only]), isEmpty);
  });

  test('a proposed time is asked about first: Keep or Change time', () {
    final placed = slot(
      'Essay',
      DateTime(2026, 12, 1, 10),
      DateTime(2026, 12, 1, 11),
    );
    final items = needsAttention(
      tasks: [
        task('Essay'),
        task('held', status: TaskStatus.paused),
      ],
      due: const [],
      upcoming: ahead([placed]),
      todaySlots: const [],
      now: now,
      proposed: {'Essay'},
    );
    expect(items.map((i) => i.kind), [
      AttentionKind.proposed,
      AttentionKind.onHold,
    ]);
    expect(items.first.actions, [
      AttentionAction.keep,
      AttentionAction.changeTime,
    ]);
    expect(
      attentionDetail(items.first, now: now),
      'Saarthi suggests Tomorrow 10:00 AM. No reminders until you keep it.',
    );
  });

  test('not placed: waiting for a time', () {
    final item = run(
      tasks: [task('Essay', status: TaskStatus.draft, hasSlot: false)],
    ).single;
    expect(item.kind, AttentionKind.unplaced);
    expect(item.actions.first, AttentionAction.findTime);
  });

  test('finished, dropped and skipped tasks are left alone', () {
    expect(
      run(
        tasks: [
          task(
            'a',
            status: TaskStatus.completed,
            deadline: DateTime(2026, 11, 1),
          ),
          task(
            'b',
            status: TaskStatus.abandoned,
            deadline: DateTime(2026, 11, 1),
          ),
          task('c', status: TaskStatus.skipped, hasSlot: false),
        ],
      ),
      isEmpty,
    );
  });

  test(
    'most pressing first: check-ins, then on hold, stuck, overdue, unplaced',
    () {
      final items = run(
        tasks: [
          task('unplaced', status: TaskStatus.draft, hasSlot: false),
          task('overdue', deadline: DateTime(2026, 11, 29)),
          task('stuck', status: TaskStatus.inProgress),
          task('held', status: TaskStatus.paused),
          task('check', status: TaskStatus.inProgress),
        ],
        due: [check('check')],
      );
      expect(items.map((i) => i.task.id), [
        'check',
        'held',
        'stuck',
        'overdue',
        'unplaced',
      ]);
    },
  );
}

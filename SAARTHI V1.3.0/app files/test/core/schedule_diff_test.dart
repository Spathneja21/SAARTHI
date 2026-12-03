import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/api_client.dart';
import 'package:saarthi/core/api/dto/slot_dto.dart';
import 'package:saarthi/core/api/dto/task_dto.dart';
import 'package:saarthi/core/data/repositories/schedule_repository.dart';
import 'package:saarthi/core/data/schedule_diff.dart';
import 'package:saarthi/core/data/stores/schedule_slot_store.dart';
import 'package:saarthi/features/home/widgets/plan_changes_sheet.dart';

/// Mon 30 Nov 2026, IST wall clock.
DateTime t(int day, int h, [int m = 0]) => DateTime(2026, 11, day, h, m);

ScheduledSlotDto slot(String task, DateTime start, DateTime end) =>
    ScheduledSlotDto(
      slotId: '$task-${start.toIso8601String()}',
      taskId: task,
      title: task,
      category: TaskCategory.deepWork,
      priority: 5,
      start: start,
      end: end,
      createdBy: 'ai',
      status: TaskStatus.scheduled,
      estimatedDuration: end.difference(start).inMinutes,
    );

ScheduleSnapshot snap(DateTime at, List<ScheduledSlotDto> slots) =>
    ScheduleSnapshot.fromSlots(slots, at);

/// The day from the walkthrough: Essay 2–4, Reading 4–5, Report on Friday.
List<ScheduledSlotDto> dayBefore() => [
  slot('Essay', t(30, 14), t(30, 16)),
  slot('Reading', t(30, 16), t(30, 17)),
  slot('Report', DateTime(2026, 12, 4, 10), DateTime(2026, 12, 4, 12)),
];

bool open(String _) => true;

class _FakeSchedule extends ScheduleRepository {
  _FakeSchedule() : super(ApiClient.withTokenProvider(() async => null));

  List<ScheduledSlotDto> upcoming = [];

  @override
  Future<List<ScheduledSlotDto>> getUpcoming({int days = 7}) async => upcoming;

  @override
  Future<CpsatResultDto> planSchedule({
    List<String>? taskIds,
    DateTime? notBefore,
  }) async => const CpsatResultDto(
    scheduled: [],
    dropped: [],
    warnings: [],
    solveStatus: 'OPTIMAL',
    solveTimeMs: 1,
  );

  @override
  Future<DayScheduleDto> getDaySchedule(DateTime day) async =>
      const DayScheduleDto(
        date: '2026-11-30',
        bookedSlots: [],
        freeGaps: [],
        totalBookedMinutes: 0,
      );
}

void main() {
  group('diffSchedules', () {
    test('nothing changed: nothing reported', () {
      final a = snap(t(30, 13), dayBefore());
      final b = snap(t(30, 13, 5), dayBefore());
      expect(diffSchedules(a, b, isOpen: open), isEmpty);
    });

    test('a session that simply ended is not reported', () {
      final a = snap(t(30, 13), dayBefore());
      // 16:05: Essay is over and no longer "upcoming".
      final b = snap(t(30, 16, 5), dayBefore().skip(1).toList());
      expect(diffSchedules(a, b, isOpen: open), isEmpty);
    });

    test('a stretch: Essay extended, Reading and Report moved', () {
      final a = snap(t(30, 13), dayBefore());
      final b = snap(t(30, 16, 10), [
        slot('Essay', t(30, 14), t(30, 16, 30)),
        slot('Reading', t(30, 19), t(30, 20)),
        slot('Report', DateTime(2026, 12, 3, 10), DateTime(2026, 12, 3, 12)),
      ]);
      final changes = diffSchedules(a, b, isOpen: open);
      expect(
        {for (final c in changes) c.taskId: c.kind},
        {
          'Essay': ScheduleChangeKind.extended,
          'Reading': ScheduleChangeKind.moved,
          'Report': ScheduleChangeKind.moved,
        },
      );
      // Ordered by when each change happens.
      expect(changes.map((c) => c.taskId), ['Essay', 'Reading', 'Report']);
    });

    test('newly placed task', () {
      final a = snap(t(30, 13), dayBefore());
      final b = snap(t(30, 13, 1), [
        ...dayBefore(),
        slot('Gym prep', t(30, 18), t(30, 18, 30)),
      ]);
      final changes = diffSchedules(a, b, isOpen: open);
      expect(changes.single.kind, ScheduleChangeKind.placed);
      expect(changes.single.after!.firstStart, t(30, 18));
    });

    test('a task losing its sessions is "dropped" only while still open', () {
      final a = snap(t(30, 13), dayBefore());
      final b = snap(t(30, 13, 1), dayBefore().take(2).toList());
      expect(
        diffSchedules(a, b, isOpen: (id) => id != 'Report'),
        isEmpty,
        reason: 'Report was finished or dropped: losing its time is expected',
      );
      final changes = diffSchedules(a, b, isOpen: open);
      expect(changes.single.kind, ScheduleChangeKind.dropped);
      expect(changes.single.taskId, 'Report');
    });

    test('a split differently from the same start counts as moved', () {
      final a = snap(t(30, 13), [slot('Essay', t(30, 14), t(30, 16))]);
      final b = snap(t(30, 13, 1), [
        slot('Essay', t(30, 14), t(30, 15, 30)),
        slot('Essay', t(30, 15, 45), t(30, 16, 15)),
      ]);
      // Same start, later end: reads as more time.
      expect(
        diffSchedules(a, b, isOpen: open).single.kind,
        ScheduleChangeKind.extended,
      );
    });

    test('adopt: a change the user made is taken as seen', () {
      final a = snap(t(30, 13), dayBefore());
      final b = snap(t(30, 13, 1), [
        slot('Essay', t(30, 14), t(30, 16)),
        slot('Reading', t(30, 20), t(30, 21)), // dragged by the user
        dayBefore()[2],
      ]);
      expect(
        diffSchedules(a.adopt(b, {'Reading'}), b, isOpen: open),
        isEmpty,
      );
    });
  });

  group('ScheduleSlotStore change tracking', () {
    test('first check only records a starting point', () async {
      final repo = _FakeSchedule()..upcoming = dayBefore();
      final store = ScheduleSlotStore(repo, clock: () => t(30, 13));
      await store.checkForChanges();
      expect(store.changes, isEmpty);
    });

    test('a server-side stretch shows up, and "seen" clears it', () async {
      var now = t(30, 13);
      final repo = _FakeSchedule()..upcoming = dayBefore();
      final store = ScheduleSlotStore(repo, clock: () => now);
      await store.checkForChanges();

      // The user didn't answer the 16:00 check: the server stretched Essay
      // and re-planned the rest.
      now = t(30, 16, 10);
      repo.upcoming = [
        slot('Essay', t(30, 14), t(30, 16, 30)),
        slot('Reading', t(30, 19), t(30, 20)),
        dayBefore()[2],
      ];
      var notified = 0;
      store.addListener(() => notified++);
      await store.checkForChanges(refreshDays: false);
      expect(store.changes.map((c) => c.kind), [
        ScheduleChangeKind.extended,
        ScheduleChangeKind.moved,
      ]);
      expect(notified, greaterThan(0));

      // The same server state again: nothing new, so no extra rebuild.
      final before = notified;
      await store.checkForChanges(refreshDays: false);
      expect(notified, before);
      expect(store.changes, hasLength(2));

      store.acknowledgeChanges();
      expect(store.changes, isEmpty);
      await store.checkForChanges(refreshDays: false);
      expect(store.changes, isEmpty, reason: 'seen is now the server state');
    });

    test('tasks the user moved on purpose are not reported', () async {
      final repo = _FakeSchedule()..upcoming = dayBefore();
      final store = ScheduleSlotStore(repo, clock: () => t(30, 13));
      await store.checkForChanges();
      repo.upcoming = [
        dayBefore()[0],
        slot('Reading', t(30, 20), t(30, 21)),
        dayBefore()[2],
      ];
      await store.checkForChanges(expected: {'Reading'}, refreshDays: false);
      expect(store.changes, isEmpty);
    });

    test('userChanged: own move is quiet, a server move alongside is not',
        () async {
      final repo = _FakeSchedule()..upcoming = dayBefore();
      final store = ScheduleSlotStore(repo, clock: () => t(30, 13));
      await store.checkForChanges();
      repo.upcoming = [
        dayBefore()[0],
        slot('Reading', t(30, 20), t(30, 21)), // the user picked 8 PM
        slot('Report', DateTime(2026, 12, 3, 10), DateTime(2026, 12, 3, 12)),
      ];
      await store.userChanged({'Reading'});
      expect(store.changes.single.taskId, 'Report');
    });

    test('proposals: kept, or answered by acting on the task', () async {
      final repo = _FakeSchedule()..upcoming = dayBefore();
      final store = ScheduleSlotStore(repo, clock: () => t(30, 13));
      store.propose({'Essay', 'Reading'});
      expect(store.isProposed('Essay'), isTrue);
      store.settle({'Essay'});
      expect(store.proposed, {'Reading'});
      await store.userChanged({'Reading'});
      expect(store.proposed, isEmpty);
    });

    test('a task placed as it is added is quiet', () async {
      final repo = _FakeSchedule()..upcoming = dayBefore();
      final store = ScheduleSlotStore(repo, clock: () => t(30, 13));
      await store.checkForChanges();
      repo.upcoming = [
        ...dayBefore(),
        slot('Gym prep', t(30, 18), t(30, 18, 30)),
      ];
      await store.planDay(taskIds: ['Gym prep'], quiet: {'Gym prep'});
      expect(store.changes, isEmpty);
    });
  });

  group('wording', () {
    final now = t(30, 13);
    test('relative days', () {
      expect(describeWhen(t(30, 16), now: now), 'Today 4:00 PM');
      expect(describeWhen(DateTime(2026, 12, 1, 9, 30), now: now),
          'Tomorrow 9:30 AM');
      expect(describeWhen(DateTime(2026, 12, 4, 10), now: now),
          'Fri 4 Dec, 10:00 AM');
    });

    test('summaries', () {
      final a = snap(now, dayBefore());
      final b = snap(t(30, 13, 1), [
        dayBefore()[0],
        slot('Reading', t(30, 19), t(30, 20)),
      ]);
      final changes = diffSchedules(a, b, isOpen: open);
      expect(summarizeChanges(changes, now: now),
          '2 changes to your plan · 1 needs a new time');
      expect(summarizeChanges([changes.first], now: now),
          'Reading moved to Today 7:00 PM');
    });
  });
}

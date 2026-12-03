import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:saarthi/core/api/api_client.dart';
import 'package:saarthi/core/api/dto/commitment_dto.dart';
import 'package:saarthi/core/calendar/calendar_source.dart';
import 'package:saarthi/core/calendar/calendar_sync.dart';
import 'package:saarthi/core/calendar/calendar_sync_store.dart';
import 'package:saarthi/core/data/models/sleep_pattern.dart';
import 'package:saarthi/core/data/repositories/schedule_repository.dart';
import 'package:saarthi/core/data/stores/commitment_store.dart';

/// 3 Dec 2026, 10:00 in India.
final now = DateTime(2026, 12, 3, 10);

/// An instant given as an IST wall clock.
DateTime ist(int day, int hour, [int minute = 0, int month = 12]) =>
    DateTime.utc(
      2026,
      month,
      day,
      hour,
      minute,
    ).subtract(const Duration(hours: 5, minutes: 30));

DeviceEvent ev(
  String title,
  DateTime start,
  DateTime end, {
  bool allDay = false,
  bool blocks = true,
}) => DeviceEvent(
  title: title,
  start: start,
  end: end,
  isAllDay: allDay,
  blocksTime: blocks,
);

FixedCommitmentDto saved(String id, int day, int start, int end) =>
    FixedCommitmentDto(
      id: id,
      title: FixedCommitmentDto.calendarBlockTitle,
      recurrence: CommitmentRecurrence.oneTime,
      specificDate: DateTime(2026, 12, day),
      startMinute: start,
      endMinute: end,
      isActive: true,
      fromCalendar: true,
    );

/// A commitments backend held in memory.
class _MemoryRepository extends ScheduleRepository {
  _MemoryRepository([List<FixedCommitmentDto>? rows])
    : rows = rows ?? [],
      super(ApiClient.withTokenProvider(() async => null));

  final List<FixedCommitmentDto> rows;
  int creates = 0;
  int deletes = 0;
  var _next = 0;

  @override
  Future<List<FixedCommitmentDto>> listCommitments() async => [...rows];

  @override
  Future<FixedCommitmentDto> createCommitment(
    FixedCommitmentCreateRequest r,
  ) async {
    creates++;
    final json = {...r.toJson(), 'id': 'new${_next++}', 'is_active': true};
    final c = FixedCommitmentDto.fromJson(json);
    rows.add(c);
    return c;
  }

  @override
  Future<void> deleteCommitment(String id) async {
    deletes++;
    rows.removeWhere((c) => c.id == id);
  }
}

class _FakeSource implements CalendarSource {
  CalendarAccess state = CalendarAccess.notAsked;
  CalendarAccess answer = CalendarAccess.granted;
  List<DeviceEvent> list = [];
  List<DeviceCalendarInfo> cals = const [
    DeviceCalendarInfo(id: 'me', name: 'me@gmail.com', account: 'me@gmail.com'),
    DeviceCalendarInfo(
      id: 'hol',
      name: 'Holidays in India',
      account: 'me@gmail.com',
      readOnly: true,
    ),
  ];
  Set<String>? askedFor;

  @override
  Future<CalendarAccess> access() async => state;

  @override
  Future<CalendarAccess> requestAccess() async {
    if (state == CalendarAccess.notAsked) state = answer;
    return state;
  }

  @override
  Future<List<DeviceCalendarInfo>> calendars() async => cals;

  @override
  Future<List<DeviceEvent>> events(
    DateTime from,
    DateTime to,
    Set<String> calendarIds,
  ) async {
    askedFor = calendarIds;
    return list;
  }

  @override
  Future<void> openSettings() async {}
}

void main() {
  group('busy blocks', () {
    test('all-day, cancelled and free events block nothing', () {
      final blocks = busyBlocksFrom([
        ev('Birthday', ist(4, 0), ist(5, 0), allDay: true),
        ev('Cancelled', ist(4, 9), ist(4, 10), blocks: false),
        ev('Lab', ist(4, 14), ist(4, 16)),
      ], nowIst: now);
      expect(blocks.map((b) => b.key), ['2026-12-4|840|960']);
      expect(blocks.single.label, 'Lab');
    });

    test('times are IST, whatever zone the event was made in', () {
      // 09:00 in London is 14:30 in India.
      final blocks = busyBlocksFrom([
        ev('Call', DateTime.utc(2026, 12, 4, 9), DateTime.utc(2026, 12, 4, 10)),
      ], nowIst: now);
      expect(blocks.single.key, '2026-12-4|870|930');
    });

    test('an event past midnight is split per day', () {
      final blocks = busyBlocksFrom([
        ev('Night shift', ist(4, 22), ist(5, 6)),
      ], nowIst: now);
      expect(blocks.map((b) => b.key), [
        '2026-12-4|1320|1440',
        '2026-12-5|0|360',
      ]);
    });

    test('overlapping and touching events merge', () {
      final blocks = busyBlocksFrom([
        ev('Standup', ist(4, 9, 30), ist(4, 10)),
        ev('Lab', ist(4, 9), ist(4, 9, 45)),
        ev('Review', ist(4, 10), ist(4, 11)),
        ev('Gym', ist(4, 18), ist(4, 19)),
      ], nowIst: now);
      expect(blocks.map((b) => b.key), [
        '2026-12-4|540|660',
        '2026-12-4|1080|1140',
      ]);
      expect(blocks.first.label, '3 events');
    });

    test(
      "today's finished events are dropped; one still running is kept whole",
      () {
        final blocks = busyBlocksFrom([
          ev('Done', ist(3, 8), ist(3, 9)),
          ev('Running', ist(3, 9, 30), ist(3, 11)),
          ev('Yesterday', ist(2, 9), ist(2, 10)),
        ], nowIst: now);
        expect(blocks.map((b) => b.key), ['2026-12-3|570|660']);
      },
    );

    test('nothing past the fortnight', () {
      final blocks = busyBlocksFrom([
        ev('Late', ist(17, 9), ist(17, 10)),
        ev('Last day', ist(16, 9), ist(16, 10)),
      ], nowIst: now);
      expect(blocks.map((b) => b.key), ['2026-12-16|540|600']);
    });
  });

  group('sync plan', () {
    final wanted = [
      BusyBlock(date: DateTime(2026, 12, 4), startMinute: 540, endMinute: 600),
      BusyBlock(date: DateTime(2026, 12, 5), startMinute: 600, endMinute: 660),
    ];

    test('adds what is missing and removes what is gone', () {
      final plan = planCalendarSync(
        wanted: wanted,
        saved: [saved('a', 4, 540, 600), saved('b', 6, 60, 120)],
        nowIst: now,
      );
      expect(plan.create.map((b) => b.key), ['2026-12-5|600|660']);
      expect(plan.deleteIds, ['b']);
    });

    test('past blocks stay until they are two weeks old', () {
      final plan = planCalendarSync(
        wanted: const [],
        saved: [
          saved('ended', 3, 480, 540),
          saved('old', 2, 0, 60),
          FixedCommitmentDto(
            id: 'ancient',
            title: FixedCommitmentDto.calendarBlockTitle,
            recurrence: CommitmentRecurrence.oneTime,
            specificDate: DateTime(2026, 11, 1),
            startMinute: 0,
            endMinute: 60,
            isActive: true,
            fromCalendar: true,
          ),
        ],
        nowIst: now,
      );
      expect(plan.create, isEmpty);
      expect(plan.deleteIds, ['ancient']);
    });

    test('duplicates from two phones are cleaned up', () {
      final plan = planCalendarSync(
        wanted: wanted.take(1).toList(),
        saved: [saved('a', 4, 540, 600), saved('a2', 4, 540, 600)],
        nowIst: now,
      );
      expect(plan.create, isEmpty);
      expect(plan.deleteIds, ['a2']);
    });

    test("the user's own commitments are never touched", () {
      final plan = planCalendarSync(
        wanted: const [],
        saved: [
          FixedCommitmentDto(
            id: 'mine',
            title: 'Busy (calendar)',
            recurrence: CommitmentRecurrence.weekly,
            weekday: 3,
            startMinute: 540,
            endMinute: 600,
            isActive: true,
          ),
        ],
        nowIst: now,
      );
      expect(plan.isEmpty, isTrue);
    });
  });

  test('main calendars are on by default, holidays are not', () {
    expect(defaultCalendarIds(_FakeSource().cals), {'me'});
  });

  test('a calendar block is never mistaken for sleep or a weekly slot', () {
    final row = FixedCommitmentDto.fromJson({
      'id': 'x',
      'title': FixedCommitmentDto.calendarBlockTitle,
      'recurrence': 'one_time',
      'specific_date': '2026-12-04',
      'start_minute': 0,
      'end_minute': 60,
    });
    expect(row.fromCalendar, isTrue);
    expect(SleepPattern.isSleep(row.withTitle('Sleep')), isFalse);
  });

  group('store', () {
    late _MemoryRepository repo;
    late CommitmentStore commitments;
    late _FakeSource source;
    late CalendarSyncStore sync;
    var reloads = 0;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      repo = _MemoryRepository([
        FixedCommitmentDto(
          id: 'class',
          title: 'Maths',
          recurrence: CommitmentRecurrence.weekly,
          weekday: 3,
          startMinute: 540,
          endMinute: 600,
          isActive: true,
        ),
      ]);
      reloads = 0;
      commitments = CommitmentStore(repo, onChanged: () async => reloads++);
      source = _FakeSource()
        ..list = [
          ev('Lab', ist(4, 14), ist(4, 16)),
          ev('Dentist', ist(5, 9), ist(5, 10)),
        ];
      sync = CalendarSyncStore(
        source: source,
        commitments: commitments,
        currentUid: () => 'u1',
        nowIst: () => now,
      );
      await commitments.load();
    });

    test(
      'pairing saves the times, shows the titles, and reloads once',
      () async {
        expect(await sync.pair(), CalendarAccess.granted);
        expect(source.askedFor, {'me'});
        expect(repo.creates, 2);
        expect(reloads, 1);
        expect(
          repo.rows.where((c) => c.fromCalendar).map((c) => c.title).toSet(),
          {FixedCommitmentDto.calendarBlockTitle},
        );
        final shown = commitments.forDate(DateTime(2026, 12, 4));
        expect(shown.map((c) => c.title), ['Lab']);
        expect(commitments.hasAny, isTrue); // Maths, not the calendar
      },
    );

    test(
      'a second sync changes nothing; an edited event is replaced',
      () async {
        await sync.pair();
        await sync.sync();
        expect(repo.creates, 2);
        expect(repo.deletes, 0);

        source.list = [ev('Lab', ist(4, 15), ist(4, 16))];
        await sync.sync();
        expect(repo.deletes, 2);
        expect(repo.creates, 3);
        expect(commitments.calendarBlocks.map(commitmentKey), [
          '2026-12-4|900|960',
        ]);
      },
    );

    test('a refused permission saves nothing', () async {
      source.answer = CalendarAccess.denied;
      expect(await sync.pair(), CalendarAccess.denied);
      expect(sync.paired, isFalse);
      expect(repo.creates, 0);
    });

    test('unpairing deletes every calendar block and keeps the rest', () async {
      await sync.pair();
      expect(await sync.unpair(), isTrue);
      expect(sync.paired, isFalse);
      expect(repo.rows.map((c) => c.id), ['class']);
    });

    test('only calendar blocks count towards onboarding', () async {
      repo.rows.clear();
      await commitments.load();
      await sync.pair();
      expect(commitments.commitments, isNotEmpty);
      expect(commitments.hasAny, isFalse);
    });
  });
}

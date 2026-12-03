import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:saarthi/core/api/api_client.dart';
import 'package:saarthi/core/api/dto/notification_dto.dart';
import 'package:saarthi/core/data/repositories/notification_repository.dart';
import 'package:saarthi/core/data/repositories/schedule_repository.dart';
import 'package:saarthi/core/data/repositories/task_repository.dart';

Map<String, dynamic> _task({String status = 'draft'}) => {
  'id': 't1',
  'title': 'Gym',
  'description': null,
  'category': 'health',
  'energy_requirement': 'medium',
  'estimated_duration': 60,
  'actual_duration': null,
  'priority': 5,
  'deadline': null,
  'status': status,
  'procrastination_count': 0,
  'reschedule_count': 1,
  'skip_count': 0,
  'created_at': '2026-11-28T10:00:00+05:30',
  'updated_at': '2026-11-28T10:00:00+05:30',
  'started_at': null,
  'completed_at': null,
  'has_active_slot': false,
};

/// A client that answers one request with [status] and [body], and records it.
(ApiClient, List<http.Request>) _client(int status, Object body) {
  final seen = <http.Request>[];
  final mock = MockClient((req) async {
    seen.add(req);
    return http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});
  });
  return (
    ApiClient.withTokenProvider(() async => 't', httpClient: mock, baseUrl: 'http://x'),
    seen,
  );
}

void main() {
  group('reschedule', () {
    test('a reason is sent on the wire and the draft comes back', () async {
      final (api, seen) = _client(200, {
        'task': _task(),
        'penalty': -5.0,
        'next': '/schedule/cpsat',
      });
      final r = await TaskRepository(api)
          .rescheduleWithReason('t1', RescheduleReason.notFeeling);

      expect(jsonDecode(seen.single.body), {'reason': 'not_feeling'});
      expect(seen.single.url.path, '/tasks/t1/reschedule');
      expect(r.penalty, -5.0);
      expect(r.needsPlanning, isTrue);
      expect(r.task.title, 'Gym');
    });

    test('a taken time becomes a MoveConflict naming what is there', () async {
      final (api, _) = _client(409, {
        'detail': {
          'message': 'That time is already taken',
          'conflicts': [
            {'kind': 'fixed commitment', 'title': 'Physics class'},
          ],
        },
      });
      expect(
        () => TaskRepository(api).moveTo('t1', DateTime(2026, 11, 29, 10)),
        throwsA(
          isA<MoveConflict>().having(
            (e) => e.clashesWith,
            'clashesWith',
            ['Physics class'],
          ),
        ),
      );
    });

    test('a time is sent as an IST wall clock', () async {
      final (api, seen) = _client(200, {'task': _task(status: 'scheduled')});
      await TaskRepository(api).moveTo('t1', DateTime(2026, 11, 29, 10, 30));
      expect(
        jsonDecode(seen.single.body)['new_start'],
        startsWith('2026-11-29T10:30:00'),
      );
    });
  });

  group('abandon', () {
    test('surfaces the server\'s question instead of acting', () async {
      final (api, _) = _client(200, {
        'needs_answer': true,
        'question': "Was 'Gym' added by mistake?",
      });
      final r = await TaskRepository(api).abandon('t1');
      expect(r.question, "Was 'Gym' added by mistake?");
      expect(r.task, isNull);
    });

    test('sends the answer when there is one', () async {
      final (api, seen) = _client(200, {
        'needs_answer': false,
        'task': _task(status: 'abandoned'),
      });
      final r = await TaskRepository(api).abandon('t1', mistaken: false);
      expect(jsonDecode(seen.single.body), {'mistaken': false});
      expect(r.question, isNull);
    });
  });

  test('notification rows parse, unknown kinds included', () async {
    final (api, seen) = _client(200, [
      {
        'id': 'n1',
        'task_id': 't1',
        'kind': 'completion_check',
        'title': "Did you finish 'Gym'?",
        'body': null,
        'due_at': '2026-11-28T18:00:00+05:30',
        'actions': ['done', 'snooze'],
        'status': 'pending',
        'response': null,
        'responded_at': null,
        'created_at': '2026-11-28T18:00:00+05:30',
      },
      {
        'id': 'n2',
        'task_id': null,
        'kind': 'something_new',
        'title': 'Hi',
        'due_at': '2026-11-28T18:00:00+05:30',
        'actions': [],
        'status': 'seen',
      },
    ]);
    final rows = await NotificationRepository(api).list(NotificationScope.due);
    expect(seen.single.url.queryParameters, {'scope': 'due'});
    expect(rows.first.kind, ServerNotificationKind.completionCheck);
    expect(rows.first.dueAt, DateTime(2026, 11, 28, 18));
    expect(rows.last.kind, ServerNotificationKind.unknown);
    expect(rows.last.status.isOpen, isTrue);
  });

  group('schedule', () {
    test('a push-back plan sends the task and not_before', () async {
      final (api, seen) = _client(200, {
        'scheduled': [], 'dropped': [], 'warnings': [],
        'solve_status': 'OPTIMAL', 'solve_time_ms': 1,
      });
      await ScheduleRepository(api).planSchedule(
        taskIds: ['t1'],
        notBefore: DateTime(2026, 11, 30),
      );
      final body = jsonDecode(seen.single.body) as Map<String, dynamic>;
      expect(body['task_ids'], ['t1']);
      expect(body['not_before'], startsWith('2026-11-30T00:00:00'));
    });

    test('plan everything is still a bare POST', () async {
      final (api, seen) = _client(200, {
        'scheduled': [], 'dropped': [], 'warnings': [],
        'solve_status': 'OPTIMAL', 'solve_time_ms': 1,
      });
      await ScheduleRepository(api).planSchedule();
      expect(seen.single.body, isEmpty);
    });

    test('suggested times parse as IST wall clocks', () async {
      final (api, _) = _client(200, {
        'task_id': 't1',
        'suggestions': [
          {
            'slot_start': '2026-11-29T15:00:00+05:30',
            'slot_end': '2026-11-29T16:00:00+05:30',
            'score': 68.8,
            'energy_level': 'high',
            'reasoning': '15:00 is a high-energy window',
          },
        ],
      });
      // Pinned: a real clock past 14:45 that day drops the pick as imminent.
      final s = await ScheduleRepository(api)
          .suggestTimes('t1', now: DateTime(2026, 11, 29, 9));
      expect(s.single.start, DateTime(2026, 11, 29, 15));
      expect(s.single.score, 68.8);
    });

    test('dragging onto a class is a MoveConflict', () async {
      final (api, _) = _client(409, {
        'detail': {
          'message': 'That time is already taken',
          'conflicts': [
            {'kind': 'task', 'title': 'Essay'},
          ],
        },
      });
      expect(
        () => ScheduleRepository(api).moveSlot(
          slotId: 's1',
          newStart: DateTime(2026, 11, 29, 15),
          newEnd: DateTime(2026, 11, 29, 16),
        ),
        throwsA(isA<MoveConflict>()),
      );
    });
  });

  group('suggestions adapt to the server', () {
    Map<String, dynamic> pick(String start) => {
      'slot_start': start,
      'slot_end': start.replaceFirst(RegExp(r'T(\d\d)'), 'T23'),
      'score': 60,
      'energy_level': 'high',
      'reasoning': '',
    };

    test('past and imminent times are dropped on the phone', () async {
      final (api, _) = _client(200, {
        'suggestions': [
          pick('2026-11-29T08:00:00+05:30'), // already gone
          pick('2026-11-29T12:10:00+05:30'), // within 15 minutes
          pick('2026-11-29T15:00:00+05:30'),
        ],
      });
      final s = await ScheduleRepository(api).suggestTimes(
        't1',
        now: DateTime(2026, 11, 29, 12),
      );
      expect(s.map((x) => x.start), [DateTime(2026, 11, 29, 15)]);
    });

    test('from asks for that day and keeps only times from it on', () async {
      final (api, seen) = _client(200, {
        'suggestions': [
          pick('2026-11-29T18:00:00+05:30'),
          pick('2026-11-30T09:00:00+05:30'),
        ],
      });
      final s = await ScheduleRepository(api).suggestTimes(
        't1',
        from: DateTime(2026, 11, 30),
        now: DateTime(2026, 11, 29, 12),
      );
      expect(seen.single.url.queryParameters, {'date': '2026-11-30'});
      expect(s.map((x) => x.start), [DateTime(2026, 11, 30, 9)]);
    });
  });
}

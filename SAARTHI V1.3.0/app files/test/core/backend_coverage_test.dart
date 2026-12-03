import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:saarthi/core/api/api_client.dart';
import 'package:saarthi/core/api/dto/energy_curve_dto.dart';
import 'package:saarthi/core/api/dto/slot_dto.dart';
import 'package:saarthi/core/api/dto/task_dto.dart';
import 'package:saarthi/core/data/repositories/notification_repository.dart';
import 'package:saarthi/core/data/repositories/task_repository.dart';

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

CpsatResultDto _plan(String status, [List<String> warnings = const []]) =>
    CpsatResultDto.fromJson({
      'scheduled': [],
      'dropped': [],
      'warnings': warnings,
      'solve_status': status,
      'solve_time_ms': 3,
    });

void main() {
  group('plan results', () {
    test('a multi-pass status counts as solved', () {
      expect(_plan('FEASIBLE + OPTIMAL').solved, isTrue);
      expect(_plan('OPTIMAL').solved, isTrue);
      expect(_plan('INFEASIBLE').solved, isFalse);
      expect(_plan('OPTIMAL + INFEASIBLE').solved, isFalse);
    });

    test('only per-task warnings are shown, without the quotes', () {
      final p = _plan('OPTIMAL', [
        "'Essay': will finish past its deadline.",
        'No schedulable tasks found.',
      ]);
      expect(p.taskWarnings, ['Essay: will finish past its deadline.']);
    });
  });

  group('do it at a set time', () {
    test('fixed_start is sent as an IST wall clock', () {
      final json = TaskCreateRequest(
        title: 'Gym',
        category: TaskCategory.health,
        energyRequirement: EnergyLevel.medium,
        estimatedDuration: 60,
        fixedStart: DateTime(2026, 11, 30, 18),
      ).toJson();
      expect(json['fixed_start'], startsWith('2026-11-30T18:00:00'));
    });

    test('without it, the planner picks (no key at all)', () {
      final json = TaskCreateRequest(
        title: 'Gym',
        category: TaskCategory.health,
        energyRequirement: EnergyLevel.medium,
        estimatedDuration: 60,
        fixedStart: DateTime(2026, 11, 30, 18),
      ).withoutFixedStart().toJson();
      expect(json.containsKey('fixed_start'), isFalse);
    });

    test('a taken time is a MoveConflict, and nothing is saved', () async {
      final (api, _) = _client(409, {
        'detail': {
          'message': 'That time is already taken',
          'conflicts': [
            {'kind': 'fixed commitment', 'title': 'Physics class'},
          ],
          'next': '/suggestion',
        },
      });
      expect(
        () => TaskRepository(api).createTask(
          TaskCreateRequest(
            title: 'Gym',
            category: TaskCategory.health,
            energyRequirement: EnergyLevel.medium,
            estimatedDuration: 60,
            fixedStart: DateTime(2026, 11, 30, 18),
          ),
        ),
        throwsA(
          isA<MoveConflict>().having((e) => e.clashesWith, 'with', [
            'Physics class',
          ]),
        ),
      );
    });
  });

  test('a reminder goes to /notifications with done and snooze', () async {
    final (api, seen) = _client(201, {
      'id': 'n1',
      'task_id': 't1',
      'kind': 'reminder',
      'title': 'Call the bank',
      'due_at': '2026-11-30T18:00:00+05:30',
      'actions': ['done', 'snooze'],
      'status': 'pending',
    });
    await NotificationRepository(api).createReminder(
      title: 'Call the bank',
      dueAt: DateTime(2026, 11, 30, 18),
      taskId: 't1',
    );
    final body = jsonDecode(seen.single.body) as Map<String, dynamic>;
    expect(seen.single.url.path, '/notifications');
    expect(body['kind'], 'reminder');
    expect(body['task_id'], 't1');
    expect(body['actions'], ['done', 'snooze']);
    expect(body['due_at'], startsWith('2026-11-30T18:00:00'));
  });

  group('energy curve', () {
    Map<String, double> flat(double v) => {for (var h = 0; h < 24; h++) '$h': v};

    test('reads hour keys sent as strings', () {
      final c = EnergyCurveDto.fromJson({
        'static_energy': flat(0.5),
        'personal_energy': flat(0.5),
        'personal_on': true,
      });
      expect(c.typical.length, 24);
      expect(c.isLearned, isFalse);
    });

    test('best hours follow the learned curve, inside waking hours', () {
      final today = flat(0.3)..['20'] = 0.9..['21'] = 0.95..['2'] = 1.0;
      final c = EnergyCurveDto.fromJson({
        'static_energy': flat(0.3),
        'personal_energy': today,
        'personal_on': true,
      });
      expect(c.isLearned, isTrue);
      expect(c.bestStartHour, 20, reason: '2 AM is outside waking hours');
    });
  });
}

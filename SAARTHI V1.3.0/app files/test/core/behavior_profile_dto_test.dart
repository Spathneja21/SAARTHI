import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/dto/behavior_profile_dto.dart';
import 'package:saarthi/core/api/dto/task_dto.dart';

Map<String, dynamic> _wire({
  int created = 10,
  int completed = 6,
  int abandoned = 1,
  num rate = 0.6,
  num estimationError = 12.4,
  num procrastination = 0.8,
  num reschedule = 1.2,
  num skip = 0.3,
  int? peakStart = 14,
  String? category = 'admin',
  String? lastUpdated = '2026-09-25T00:30:00+05:30',
}) =>
    {
      'user_id': 'u-1',
      'total_tasks_created': created,
      'total_tasks_completed': completed,
      'total_tasks_abandoned': abandoned,
      'completion_rate': rate,
      'avg_estimation_error_minutes': estimationError,
      'avg_procrastination_count': procrastination,
      'avg_reschedule_count': reschedule,
      'avg_skip_count': skip,
      'peak_focus_hour_start': peakStart,
      'peak_focus_hour_end': peakStart == null ? null : peakStart + 2,
      'most_procrastinated_category': category,
      'last_updated': lastUpdated,
    };

void main() {
  group('no profile', () {
    test('the "not built yet" body parses to null, not an empty profile', () {
      // The endpoint answers 200 with this, not a 404.
      final json = {
        'message': 'No profile yet. Hit POST /analytics/profile/build first.',
      };
      expect(BehaviorProfileDto.fromJsonOrNull(json), isNull);
    });

    test('a real profile is recognised by user_id, not by absent message', () {
      expect(BehaviorProfileDto.fromJsonOrNull(_wire()), isNotNull);
    });
  });

  group('number coercion', () {
    test('a whole rate arriving as an int still parses as a double', () {
      // SQLAlchemy Float columns serialise 1.0 as a bare 1.
      final p = BehaviorProfileDto.fromJson(_wire(rate: 1));
      expect(p.completionRate, 1.0);
    });

    test('whole averages arriving as ints parse as doubles', () {
      final p = BehaviorProfileDto.fromJson(
        _wire(procrastination: 0, estimationError: 3),
      );
      expect(p.avgProcrastinationCount, 0.0);
      expect(p.avgEstimationErrorMinutes, 3.0);
    });
  });

  group('peak focus window', () {
    test('a midnight peak still gets an end hour', () {
      // The backend writes `(peak_hour + 2) if peak_hour else None`, and 0 is
      // falsy in Python — so it sends a start with no end. Derived here.
      final json = _wire(peakStart: 0)..['peak_focus_hour_end'] = null;
      final p = BehaviorProfileDto.fromJson(json);

      expect(p.peakFocusHourStart, 0);
      expect(p.peakFocusEndHour, 2);
      expect(p.hasPeakFocus, isTrue);
    });

    test('a late peak wraps past midnight instead of exceeding 23', () {
      final p = BehaviorProfileDto.fromJson(_wire(peakStart: 23));
      // The backend would store 25 here.
      expect(p.peakFocusEndHour, 1);
    });

    test('no completions means no window', () {
      final p = BehaviorProfileDto.fromJson(_wire(peakStart: null));
      expect(p.hasPeakFocus, isFalse);
      expect(p.peakFocusEndHour, isNull);
    });
  });

  group('most procrastinated category', () {
    test('is not trusted when nothing has actually been put off', () {
      // The backend's query is ORDER BY sum(...) DESC LIMIT 1, which returns a
      // row even when every category sums to zero.
      final p = BehaviorProfileDto.fromJson(
        _wire(procrastination: 0, category: 'admin'),
      );
      expect(p.mostProcrastinatedCategory, TaskCategory.admin);
      expect(p.hasProcrastinationSignal, isFalse);
    });

    test('is reported when there is a real signal', () {
      final p = BehaviorProfileDto.fromJson(
        _wire(procrastination: 0.8, category: 'admin'),
      );
      expect(p.hasProcrastinationSignal, isTrue);
    });

    test('an unknown category is rejected rather than silently mapped', () {
      // TaskCategory.fromWire falls back to deepWork, which would otherwise
      // name a category the user never sees.
      final p = BehaviorProfileDto.fromJson(_wire(category: 'gardening'));
      expect(p.mostProcrastinatedCategory, isNull);
      expect(p.hasProcrastinationSignal, isFalse);
    });

    test('a null category is handled', () {
      final p = BehaviorProfileDto.fromJson(_wire(category: null));
      expect(p.mostProcrastinatedCategory, isNull);
      expect(p.hasProcrastinationSignal, isFalse);
    });
  });

  group('emptiness', () {
    test('no tasks means every figure below is a seeded default', () {
      final p = BehaviorProfileDto.fromJson(_wire(
        created: 0,
        completed: 0,
        abandoned: 0,
        rate: 0,
        estimationError: 0,
        procrastination: 0,
        reschedule: 0,
        skip: 0,
        peakStart: null,
        category: null,
      ));
      expect(p.isEmpty, isTrue);
      expect(p.hasNoFriction, isTrue);
    });

    test('any friction at all clears hasNoFriction', () {
      final p = BehaviorProfileDto.fromJson(
        _wire(procrastination: 0, reschedule: 0, skip: 0.1),
      );
      expect(p.hasNoFriction, isFalse);
    });
  });

  test('last_updated keeps IST wall-clock fields', () {
    final p = BehaviorProfileDto.fromJson(_wire());
    // 00:30 IST must read back as 00:30, not shifted into the device zone.
    expect(p.lastUpdated!.hour, 0);
    expect(p.lastUpdated!.minute, 30);
  });

  test('a missing timestamp does not fail the whole parse', () {
    final p = BehaviorProfileDto.fromJson(_wire(lastUpdated: null));
    expect(p.lastUpdated, isNull);
    expect(p.totalTasksCreated, 10);
  });
}

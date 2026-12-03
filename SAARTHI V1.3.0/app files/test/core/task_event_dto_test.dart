import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/dto/task_dto.dart';
import 'package:saarthi/core/api/dto/task_event_dto.dart';

Map<String, dynamic> _wire(String eventType, {String? from, String? to}) => {
      'event_type': eventType,
      'from_status': from,
      'to_status': to,
      'hour_of_day': 9,
      'day_of_week': 1,
      'occurred_at': '2026-09-25T09:15:00+05:30',
    };

void main() {
  group('labels', () {
    // The regression. The backend builds every event type as
    // `f"task_{to_status.value}"`, so the wire carries `task_completed` and
    // never a bare `completed`. Matching the bare forms meant every single row
    // fell through to the fallback and rendered lowercase.
    test('the task_ prefix the backend actually sends is handled', () {
      const cases = {
        'task_created': 'Created',
        'task_scheduled': 'Scheduled',
        'task_in_progress': 'Started',
        'task_paused': 'Paused',
        'task_completed': 'Completed',
        'task_partially_done': 'Partly done',
        'task_postponed': 'Postponed',
        'task_skipped': 'Skipped',
        'task_abandoned': 'Abandoned',
      };
      for (final entry in cases.entries) {
        expect(
          TaskEventDto.fromJson(_wire(entry.key)).label,
          entry.value,
          reason: '${entry.key} should read as "${entry.value}"',
        );
      }
    });

    test('an unprefixed type still works, in case the backend drops it', () {
      expect(TaskEventDto.fromJson(_wire('completed')).label, 'Completed');
    });

    test('an unknown type is tidied rather than hidden', () {
      // A type added server-side later should be visible and readable, not
      // dropped and not rendered as raw snake_case.
      expect(
        TaskEventDto.fromJson(_wire('task_snoozed_twice')).label,
        'Snoozed twice',
      );
    });

    test('no label is ever left lowercase or underscored', () {
      for (final type in [
        'task_created',
        'task_in_progress',
        'task_partially_done',
        'task_something_new',
      ]) {
        final label = TaskEventDto.fromJson(_wire(type)).label;
        expect(label, isNot(contains('_')));
        expect(label[0], label[0].toUpperCase());
      }
    });
  });

  group('parsing', () {
    test('statuses decode and the timestamp keeps IST wall-clock', () {
      final e = TaskEventDto.fromJson(
        _wire('task_completed', from: 'in_progress', to: 'completed'),
      );

      expect(e.fromStatus, TaskStatus.inProgress);
      expect(e.toStatus, TaskStatus.completed);
      expect(e.occurredAt.hour, 9);
      expect(e.occurredAt.minute, 15);
    });

    test('a first event with no prior status parses', () {
      final e = TaskEventDto.fromJson(_wire('task_created', to: 'draft'));

      expect(e.fromStatus, isNull);
      expect(e.toStatus, TaskStatus.draft);
    });
  });
}

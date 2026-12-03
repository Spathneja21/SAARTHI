import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/dto/voice_dto.dart';

/// A response as `POST /voice/parse` actually returned it, for
/// "Remind me to do physics revision on Monday at 5 PM before Wednesday".
Map<String, dynamic> _addWire() => {
      'intent': 'add_task',
      'raw_text':
          'Remind me to do physics revision on Monday at 5 PM before Wednesday',
      'task_name': 'physics revision',
      'duration_minutes': 120,
      'priority': 5,
      'deadline': '2026-10-28T23:59:00+05:30',
      'spoken_at': '2026-10-26T17:00:00+05:30',
      'day': '2026-10-26',
      'heard': {
        'date': 'monday',
        'time': '5 PM',
        'deadline': 'wednesday',
        'priority': 'high',
      },
      'matches': <dynamic>[],
      'reply': 'Adding physics revision, due Wednesday.',
    };

void main() {
  test('a full add_task response parses', () {
    final r = VoiceParseResult.fromJson(_addWire());

    expect(r.intent, VoiceIntent.addTask);
    expect(r.taskName, 'physics revision');
    expect(r.durationMinutes, 120);
    expect(r.priority, 5);
    expect(r.heard.deadline, 'wednesday');
    expect(r.heard.time, '5 PM');
    expect(r.matches, isEmpty);
    expect(r.reply, 'Adding physics revision, due Wednesday.');
  });

  test('times read as IST wall clock, whatever the device timezone', () {
    final r = VoiceParseResult.fromJson(_addWire());

    // Fields, not instants: the editor shows these numbers directly.
    expect(r.deadline, DateTime(2026, 10, 28, 23, 59));
    expect(r.spokenAt, DateTime(2026, 10, 26, 17, 0));
    expect(r.day, DateTime(2026, 10, 26));
  });

  test('a delete response carries its matches, best first', () {
    final r = VoiceParseResult.fromJson({
      'intent': 'delete_task',
      'raw_text': 'move task 7 to saturday',
      'task_name': 'task 7',
      'duration_minutes': null,
      'priority': null,
      'deadline': null,
      'spoken_at': null,
      'day': null,
      'heard': {'date': null, 'time': null, 'deadline': null, 'priority': null},
      'matches': [
        {'task_id': 'a1', 'title': 'Task 7', 'score': 1},
        {'task_id': 'b2', 'title': 'Task 37', 'score': 0.92},
      ],
      'reply': 'Delete Task 7?',
    });

    expect(r.intent.needsTask, isTrue);
    expect(r.matches.map((m) => m.title), ['Task 7', 'Task 37']);
    // JSON sends 1, not 1.0, for an exact match; it must still be a double.
    expect(r.matches.first.score, 1.0);
    expect(r.deadline, isNull);
    expect(r.day, isNull);
  });

  test('an intent the app does not know yet reads as unknown', () {
    expect(VoiceIntent.fromWire('set_reminder'), VoiceIntent.unknown);
  });

  test('only commands about an existing task need a match', () {
    expect(
      VoiceIntent.values.where((i) => i.needsTask),
      [
        VoiceIntent.deleteTask,
        VoiceIntent.completeTask,
        VoiceIntent.rescheduleTask,
      ],
    );
  });
}

import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/dto/ml_status_dto.dart';
import 'package:saarthi/core/api/dto/slot_dto.dart';

Map<String, dynamic> _slotJson({
  Object? score = 77.1,
  Object? completion = 0.92,
  Object? risk = 0.1,
  bool includeScores = true,
}) =>
    {
      'slot_id': 's1',
      'task_id': 't1',
      'title': 'Write report',
      'category': 'deep_work',
      'priority': 7,
      'start': '2026-09-30T10:00:00+05:30',
      'end': '2026-09-30T11:00:00+05:30',
      'created_by': 'ai',
      'status': 'scheduled',
      'estimated_duration': 60,
      'deadline': null,
      if (includeScores) ...{
        'behavioral_score': score,
        'completion_prob': completion,
        'procrastination_risk': risk,
      },
    };

void main() {
  group('ScheduledSlotDto planner scores', () {
    test('parses the scores /schedule/day now returns', () {
      final slot = ScheduledSlotDto.fromJson(_slotJson());
      expect(slot.behavioralScore, 77.1);
      expect(slot.completionProbability, 0.92);
      expect(slot.procrastinationRisk, 0.1);
      expect(slot.hasPlacementInsight, isTrue);
      expect(slot.isHighRisk, isFalse);
    });

    test('integers on the wire still parse as doubles', () {
      final slot = ScheduledSlotDto.fromJson(
        _slotJson(score: 80, completion: 1, risk: 0),
      );
      expect(slot.behavioralScore, 80.0);
      expect(slot.completionProbability, 1.0);
      expect(slot.procrastinationRisk, 0.0);
    });

    test('a placeholder completion arrives as null and stays null', () {
      // Without an app-trained model the backend stores no completion figure;
      // defaulting it to 0.5 here would re-create the fake prediction.
      final slot = ScheduledSlotDto.fromJson(_slotJson(completion: null));
      expect(slot.completionProbability, isNull);
      expect(slot.hasPlacementInsight, isTrue);
    });

    test('an older backend without the fields still parses', () {
      final slot = ScheduledSlotDto.fromJson(_slotJson(includeScores: false));
      expect(slot.behavioralScore, isNull);
      expect(slot.procrastinationRisk, isNull);
      expect(slot.hasPlacementInsight, isFalse);
      expect(slot.isHighRisk, isFalse);
    });

    test('high risk starts at the backend cut-off', () {
      expect(ScheduledSlotDto.fromJson(_slotJson(risk: 0.6)).isHighRisk, isTrue);
      expect(ScheduledSlotDto.fromJson(_slotJson(risk: 0.59)).isHighRisk, isFalse);
    });
  });

  group('MlStatusDto', () {
    test('fallback status', () {
      final s = MlStatusDto.fromJson({
        'model_source': 'fallback',
        'resolved_tasks': 3,
        'min_samples': 50,
        'completion_model': null,
        'procrastination_model': null,
      });
      expect(s.isPersonal, isFalse);
      expect(s.resolvedTasks, 3);
      expect(s.minSamples, 50);
      expect(s.trainedOnSamples, isNull);
    });

    test('personal status reads the sample count from the model metadata', () {
      final s = MlStatusDto.fromJson({
        'model_source': 'personal',
        'resolved_tasks': 64,
        'min_samples': 50,
        'completion_model': {'samples': 60, 'auc': 0.81, 'trained_at': 'x'},
        'procrastination_model': {'samples': 60, 'auc': 0.79, 'trained_at': 'x'},
      });
      expect(s.isPersonal, isTrue);
      expect(s.trainedOnSamples, 60);
    });
  });
}

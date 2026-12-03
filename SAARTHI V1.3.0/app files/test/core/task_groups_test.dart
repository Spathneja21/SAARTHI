import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/dto/task_dto.dart';
import 'package:saarthi/core/data/attention.dart';
import 'package:saarthi/features/home/widgets/week_agenda.dart';
import 'package:saarthi/features/tasks/tasks_screen.dart';

import 'attention_test.dart' as a;

void main() {
  test('Tasks screen groups: asked, coming up, not placed, done this week', () {
    final upcoming = a.ahead([
      a.slot('Essay', DateTime(2026, 12, 1, 10), DateTime(2026, 12, 1, 11)),
      a.slot('Gym', DateTime(2026, 11, 30, 19), DateTime(2026, 11, 30, 20)),
    ]);
    final tasks = [
      a.task('Essay'),
      a.task('Gym'),
      a.task('Draft', status: TaskStatus.draft, hasSlot: false),
      a.task('Held', status: TaskStatus.paused),
      TaskDto(
        id: 'Old win',
        title: 'Old win',
        category: TaskCategory.admin,
        energyRequirement: EnergyLevel.low,
        estimatedDuration: 30,
        priority: 5,
        status: TaskStatus.completed,
        procrastinationCount: 0,
        rescheduleCount: 0,
        skipCount: 0,
        createdAt: DateTime(2026, 11, 1),
        updatedAt: DateTime(2026, 11, 29),
        completedAt: DateTime(2026, 11, 29, 9),
      ),
    ];
    final attention = needsAttention(
      tasks: tasks,
      due: const [],
      upcoming: upcoming,
      todaySlots: const [],
      now: a.now,
    );
    final g = TaskGroups.of(
      tasks: tasks,
      attention: attention,
      upcoming: upcoming,
      now: a.now,
    );
    expect(g.attention.map((i) => i.task.id), ['Held']);
    expect(g.comingUp.map((e) => e.$1.id), ['Gym', 'Essay']);
    expect(g.notPlaced.map((t) => t.id), ['Draft']);
    expect(g.recentlyDone.map((t) => t.id), ['Old win']);
  });

  test('week agenda groups sessions by day, in order', () {
    final days = groupByDay([
      a.slot('B', DateTime(2026, 12, 2, 9), DateTime(2026, 12, 2, 10)),
      a.slot('A', DateTime(2026, 11, 30, 19), DateTime(2026, 11, 30, 20)),
      a.slot('C', DateTime(2026, 12, 2, 8), DateTime(2026, 12, 2, 9)),
    ]);
    expect(days.map((d) => d.$1), [DateTime(2026, 11, 30), DateTime(2026, 12, 2)]);
    expect(days[1].$2.map((s) => s.title), ['C', 'B']);
    expect(agendaDayLabel(DateTime(2026, 12, 1), a.now), 'Tomorrow');
  });
}

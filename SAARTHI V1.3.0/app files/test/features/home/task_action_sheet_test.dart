import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/dto/slot_dto.dart';
import 'package:saarthi/core/api/dto/task_dto.dart';
import 'package:saarthi/features/home/widgets/task_action_sheet.dart';

ScheduledSlotDto _slot({
  double? score = 77.4,
  double? completion = 0.92,
  double? risk = 0.1,
  TaskStatus status = TaskStatus.scheduled,
}) => ScheduledSlotDto(
  slotId: 's1',
  taskId: 't1',
  title: 'Write report',
  category: TaskCategory.deepWork,
  priority: 7,
  start: DateTime(2026, 9, 30, 10),
  end: DateTime(2026, 9, 30, 11),
  createdBy: 'ai',
  status: status,
  estimatedDuration: 60,
  behavioralScore: score,
  completionProbability: completion,
  procrastinationRisk: risk,
);

Future<void> _pump(
  WidgetTester tester, {
  ScheduledSlotDto? slot,
  TaskStatus status = TaskStatus.scheduled,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TaskActionSheet(
          title: 'Write report',
          category: TaskCategory.deepWork,
          status: status,
          estimatedDuration: 60,
          slot: slot,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('explains a placement with a trained model behind it', (
    tester,
  ) async {
    await _pump(tester, slot: _slot());

    expect(find.text('Why this time'), findsOneWidget);
    expect(find.text('Fit 77/100'), findsOneWidget);
    expect(find.text('92% likely to get done in this slot'), findsOneWidget);
    expect(find.text('Low risk of being put off'), findsOneWidget);
  });

  testWidgets('never shows the placeholder completion as a prediction', (
    tester,
  ) async {
    // Before the app has trained its own model the backend sends null here.
    await _pump(tester, slot: _slot(completion: null, risk: 0.3));

    expect(find.text('Why this time'), findsOneWidget);
    expect(find.textContaining('likely to get done'), findsNothing);
    expect(find.text('Some risk of being put off'), findsOneWidget);
  });

  testWidgets('warns about a session likely to be put off', (tester) async {
    await _pump(tester, slot: _slot(risk: 0.75));

    expect(find.textContaining('Likely to be put off'), findsOneWidget);
  });

  testWidgets('no panel for tasks opened outside the timeline', (tester) async {
    await _pump(tester);

    expect(find.text('Why this time'), findsNothing);
  });

  testWidgets('no panel for a hand-booked slot with no planner scores', (
    tester,
  ) async {
    await _pump(tester, slot: _slot(score: null, completion: null, risk: null));

    expect(find.text('Why this time'), findsNothing);
  });

  testWidgets('no panel once the task is done', (tester) async {
    await _pump(
      tester,
      slot: _slot(status: TaskStatus.completed),
      status: TaskStatus.completed,
    );

    expect(find.text('Why this time'), findsNothing);
  });

  // 1 Dec: with every action and the "Why this time" panel, the sheet was
  // taller than the phone, so it covered the whole screen and swiping down
  // only scrolled it. There was no way back to the timeline.
  testWidgets('a long sheet leaves room above and drags closed by its title', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 667); // iPhone SE
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TaskAction? chosen = TaskAction.edit;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => chosen = await TaskActionSheet.show(
                context,
                title: 'Write report',
                category: TaskCategory.deepWork,
                status: TaskStatus.scheduled,
                estimatedDuration: 60,
                slot: _slot(),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final sheetTop = tester.getTopLeft(find.byType(TaskActionSheet)).dy;
    expect(sheetTop, greaterThanOrEqualTo(667 * 0.15 - 1));
    // The last action is reachable by scrolling; the title doesn't move.
    final titleBefore = tester.getTopLeft(find.text('Write report'));
    await tester.scrollUntilVisible(find.text('Delete task'), 100);
    expect(tester.getTopLeft(find.text('Write report')), titleBefore);

    await tester.drag(find.text('Write report'), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(find.byType(TaskActionSheet), findsNothing);
    expect(chosen, isNull);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/dto/slot_dto.dart';
import 'package:saarthi/core/data/repositories/task_repository.dart';
import 'package:saarthi/features/home/widgets/move_task_sheet.dart';

SlotSuggestionDto _s(DateTime start) => SlotSuggestionDto(
  start: start,
  end: start.add(const Duration(hours: 1)),
  score: 70,
  energyLevel: 'high',
  reasoning: 'high-energy window',
);

/// Opens the sheet from a button and records what it returns.
Future<List<MoveChoice?>> _open(
  WidgetTester tester, {
  Future<List<SlotSuggestionDto>> Function()? suggestions,
  MoveSheetMode mode = MoveSheetMode.move,
}) async {
  final results = <MoveChoice?>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => results.add(
            await MoveTaskSheet.show(
              context,
              title: 'Gym',
              now: DateTime(2026, 11, 29, 9),
              loadSuggestions: suggestions,
              mode: mode,
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return results;
}

void main() {
  testWidgets('a suggested time is one tap, and pins the task there', (
    tester,
  ) async {
    final results = await _open(
      tester,
      suggestions: () async => [_s(DateTime(2026, 11, 30, 15))],
    );
    expect(find.text('Suggested times'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('suggestion-0')));
    await tester.pumpAndSettle();

    final choice = results.single as MoveToTime;
    expect(choice.start, DateTime(2026, 11, 30, 15));
  });

  testWidgets('a reason hands the task back to the planner', (tester) async {
    final results = await _open(tester, suggestions: () async => []);
    expect(find.text('Suggested times'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('move-reason-not_feeling')));
    await tester.pumpAndSettle();

    expect(
      (results.single as MoveWithReason).reason,
      RescheduleReason.notFeeling,
    );
  });

  testWidgets('Later asks why first, and offers no suggested times', (
    tester,
  ) async {
    var asked = false;
    final results = await _open(
      tester,
      mode: MoveSheetMode.later,
      suggestions: () async {
        asked = true;
        return [_s(DateTime(2026, 11, 29, 15))];
      },
    );
    expect(find.text('Later — why not now?'), findsOneWidget);
    expect(find.text('Suggested times'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('move-reason-new_task')));
    await tester.pumpAndSettle();
    expect((results.single as MoveWithReason).reason, RescheduleReason.newTask);
    expect(asked, isFalse, reason: 'Later never fetches suggestions');
  });

  testWidgets('Not today offers times, and no reasons', (tester) async {
    final results = await _open(
      tester,
      mode: MoveSheetMode.notToday,
      suggestions: () async => [_s(DateTime(2026, 11, 30, 10))],
    );
    expect(find.text('Not today — when instead?'), findsOneWidget);
    expect(find.byKey(const ValueKey('move-reason-not_feeling')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('suggestion-0')));
    await tester.pumpAndSettle();
    expect((results.single as MoveToTime).start, DateTime(2026, 11, 30, 10));
  });

  testWidgets('after Later, keeping the planner\'s time returns nothing', (
    tester,
  ) async {
    final results = await _open(
      tester,
      mode: MoveSheetMode.pickLater,
      suggestions: () async => [_s(DateTime(2026, 11, 29, 18))],
    );
    expect(find.text('Pick a later time?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('move-keep')));
    await tester.pumpAndSettle();
    expect(results.single, isNull);
  });

  testWidgets('a missed session is given a time, nothing else', (tester) async {
    final results = await _open(
      tester,
      mode: MoveSheetMode.session,
      suggestions: () async => [_s(DateTime(2026, 11, 29, 16))],
    );
    expect(find.text('New time for “Gym”'), findsOneWidget);
    expect(find.byKey(const ValueKey('move-pick-time')), findsOneWidget);
    // No reasons and no "leave it without a time": the rest of the task is
    // still planned, only this session needs a slot.
    expect(find.byKey(const ValueKey('move-leave-unplaced')), findsNothing);
    expect(find.textContaining('Why move it?'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('suggestion-0')));
    await tester.pumpAndSettle();
    expect((results.single as MoveToTime).start, DateTime(2026, 11, 29, 16));
  });
}

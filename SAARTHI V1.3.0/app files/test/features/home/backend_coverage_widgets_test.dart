import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/dto/energy_curve_dto.dart';
import 'package:saarthi/core/api/dto/task_dto.dart';
import 'package:saarthi/features/home/widgets/energy_curve_card.dart';
import 'package:saarthi/features/home/widgets/reminder_dialog.dart';
import 'package:saarthi/features/home/widgets/task_editor_dialog.dart';

void main() {
  testWidgets('"Do it at a set time" sends a fixed start', (tester) async {
    final sent = <TaskCreateRequest>[];
    final start = DateTime.now().add(const Duration(days: 1));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskEditorDialog.create(
            initialDate: DateTime.now(),
            initialTitle: 'Gym',
            initialFixedStart: start, // as voice does for "at 6 PM"
            onCreate: sent.add,
          ),
        ),
      ),
    );
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const ValueKey('fixed-time-switch')),
          )
          .value,
      isTrue,
    );
    await tester.tap(find.text('Create'));
    expect(sent.single.fixedStart, start);
  });

  testWidgets('with the switch off, the planner picks', (tester) async {
    final sent = <TaskCreateRequest>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskEditorDialog.create(
            initialDate: DateTime.now(),
            initialTitle: 'Gym',
            onCreate: sent.add,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Create'));
    expect(sent.single.fixedStart, isNull);
  });

  testWidgets('the energy chart reads an hour when tapped', (tester) async {
    final curve = EnergyCurveDto(
      typical: List.filled(24, 0.5),
      today: [for (var h = 0; h < 24; h++) h == 10 || h == 11 ? 0.9 : 0.4],
      personalOn: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: EnergyCurveCard(
              curve: curve,
              now: DateTime(2026, 11, 29, 9),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Best 10 AM–12 PM'), findsOneWidget);
    expect(find.textContaining('Your best Sunday hours'), findsOneWidget);
    // The readout starts on the current hour, never an instruction.
    expect(find.text('9 AM (now) · you 40% · typical 50%'), findsOneWidget);

    await tester.tapAt(
      tester.getTopLeft(find.byType(CustomPaint).last) + const Offset(400, 60),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('energy-readout')), findsOneWidget);
    expect(find.textContaining('(now)'), findsNothing);
  });

  testWidgets('an unlearned curve shows one line and says where you finish', (
    tester,
  ) async {
    final curve = EnergyCurveDto(
      typical: List.filled(24, 0.5),
      today: List.filled(24, 0.5),
      personalOn: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: EnergyCurveCard(
              curve: curve,
              now: DateTime(2026, 11, 29, 9),
              focusStart: 16,
              focusEnd: 18,
            ),
          ),
        ),
      ),
    );
    expect(find.text('Typical day'), findsOneWidget);
    expect(find.text('Typical'), findsNothing, reason: 'no hidden second line');
    expect(
      find.textContaining("finished most between 4 PM and 6 PM"),
      findsOneWidget,
    );
    expect(find.text('You finish most, 4 PM–6 PM'), findsOneWidget);
  });

  testWidgets('a reminder needs words, then returns them with the time', (
    tester,
  ) async {
    ReminderRequest? got;
    final now = DateTime(2026, 11, 29, 9);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                got = await ReminderDialog.show(context, now: now),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('reminder-save')))
          .onPressed,
      isNull,
    );
    await tester.enterText(
      find.byKey(const ValueKey('reminder-title')),
      'Call the bank',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('reminder-save')));
    await tester.pumpAndSettle();
    expect(got!.title, 'Call the bank');
    expect(got!.at, DateTime(2026, 11, 29, 10));
  });
}

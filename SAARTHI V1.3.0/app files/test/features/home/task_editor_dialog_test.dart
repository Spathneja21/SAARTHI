import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/dto/task_dto.dart';
import 'package:saarthi/features/home/widgets/task_editor_dialog.dart';

TaskDto _task() {
  final now = DateTime(2026, 9, 24, 9);
  return TaskDto(
    id: 'task-1',
    title: 'Write the report',
    category: TaskCategory.deepWork,
    energyRequirement: EnergyLevel.high,
    estimatedDuration: 90,
    priority: 4,
    deadline: DateTime(2026, 9, 25, 14),
    status: TaskStatus.scheduled,
    procrastinationCount: 0,
    rescheduleCount: 0,
    skipCount: 0,
    createdAt: now,
    updatedAt: now,
  );
}

Future<TaskUpdateRequest?> _pumpAndSave(
  WidgetTester tester, {
  String? newTitle,
}) async {
  TaskUpdateRequest? captured;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TaskEditorDialog.edit(
          task: _task(),
          onUpdate: (r) => captured = r,
        ),
      ),
    ),
  );
  await tester.pump();

  if (newTitle != null) {
    await tester.enterText(find.byType(TextField).first, newTitle);
    await tester.pump();
  }

  await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
  await tester.pump();
  return captured;
}

void main() {
  testWidgets('edit mode prefills from the task', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskEditorDialog.edit(task: _task(), onUpdate: (_) {}),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Edit task'), findsOneWidget);
    expect(find.text('Write the report'), findsOneWidget);
    // The create-mode labels must not leak into edit mode.
    expect(find.text('Create task'), findsNothing);
    expect(find.widgetWithText(ElevatedButton, 'Create'), findsNothing);
  });

  testWidgets('saving an untouched form produces an empty patch',
      (tester) async {
    final request = await _pumpAndSave(tester);

    expect(request, isNotNull);
    // This is what stops the app firing a request the backend answers with 422,
    // and what lets the caller say "nothing changed" instead.
    expect(request!.isEmpty, isTrue);
  });

  testWidgets('only the changed field is sent', (tester) async {
    final request = await _pumpAndSave(tester, newTitle: 'Write the summary');

    expect(request, isNotNull);
    final json = request!.toJson();
    expect(json, {'title': 'Write the summary'});
    // Untouched values must be absent, not resent: a patch carrying every field
    // would overwrite anything changed elsewhere while this dialog was open.
    expect(json.containsKey('priority'), isFalse);
    expect(json.containsKey('estimated_duration'), isFalse);
    expect(json.containsKey('deadline'), isFalse);
  });

  // ── Pre-filled from a voice command ─────────────────────────────────────────

  testWidgets('spoken values reach the create request', (tester) async {
    TaskCreateRequest? captured;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskEditorDialog.create(
            initialDate: DateTime(2026, 10, 23),
            initialTitle: 'database assignment',
            initialDuration: 120,
            initialPriority: 5,
            initialDeadline: DateTime(2026, 10, 24, 15),
            note: 'Heard: “add database assignment tomorrow at 3 PM”',
            onCreate: (r) => captured = r,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('database assignment'), findsOneWidget);
    expect(find.textContaining('Heard:'), findsOneWidget);

    await tester.tap(find.widgetWithText(ElevatedButton, 'Create'));
    await tester.pump();

    expect(captured, isNotNull);
    expect(captured!.title, 'database assignment');
    expect(captured!.estimatedDuration, 120);
    // Voice's "high" (5 on its 1–5 scale) is saved as High, 8 of 10.
    expect(captured!.priority, 8);
    // The spoken time, not the form's usual 14:00.
    expect(captured!.deadline, DateTime(2026, 10, 24, 15));
  });

  test('spoken durations snap onto the slider', () {
    expect(TaskEditorDialog.snapDuration(40), 45);
    expect(TaskEditorDialog.snapDuration(120), 120);
    expect(TaskEditorDialog.snapDuration(5), 15);
    expect(TaskEditorDialog.snapDuration(600), 600);
    expect(TaskEditorDialog.snapDuration(900), 720);
  });

  test('priority levels: stored numbers read by range, saved as 2/5/8', () {
    expect([1, 3, 4, 6, 7, 10].map(PriorityLevel.fromStored), [
      PriorityLevel.low,
      PriorityLevel.low,
      PriorityLevel.medium,
      PriorityLevel.medium,
      PriorityLevel.high,
      PriorityLevel.high,
    ]);
    expect([2, 3, 5].map(PriorityLevel.fromVoice), [
      PriorityLevel.low,
      PriorityLevel.medium,
      PriorityLevel.high,
    ]);
    expect(PriorityLevel.values.map((p) => p.value), [2, 5, 8]);
  });

  testWidgets('changing priority sends the new level', (tester) async {
    TaskUpdateRequest? captured;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskEditorDialog.edit(task: _task(), onUpdate: (r) => captured = r),
        ),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('priority-levels')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('priority-levels')),
        matching: find.text('High'),
      ),
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
    await tester.pump();
    expect(captured!.toJson(), {'priority': 8});
  });

  testWidgets('turning the deadline off clears it', (tester) async {
    TaskUpdateRequest? captured;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskEditorDialog.edit(task: _task(), onUpdate: (r) => captured = r),
        ),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('deadline-switch')));
    await tester.tap(find.byKey(const ValueKey('deadline-switch')));
    await tester.pump();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
    await tester.pump();
    final json = captured!.toJson();
    expect(json.keys, ['deadline']);
    expect(json['deadline'], isNull);
  });

  testWidgets('a new task without a deadline, with notes', (tester) async {
    TaskCreateRequest? captured;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskEditorDialog.create(
            initialDate: DateTime(2026, 10, 23),
            initialTitle: 'Read',
            onCreate: (r) => captured = r,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('deadline-switch')));
    await tester.tap(find.byKey(const ValueKey('deadline-switch')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('notes-field')));
    await tester.enterText(find.byKey(const ValueKey('notes-field')), 'Ch. 4');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Create'));
    await tester.pump();
    expect(captured!.deadline, isNull);
    expect(captured!.priority, 5);
    expect(captured!.toJson()['description'], 'Ch. 4');
    expect(captured!.toJson().containsKey('deadline'), isFalse);
  });

  testWidgets('a voice reschedule sends only the new deadline', (tester) async {
    TaskUpdateRequest? captured;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TaskEditorDialog.edit(
            task: _task(),
            initialDeadline: DateTime(2026, 9, 26, 19),
            onUpdate: (r) => captured = r,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
    await tester.pump();

    expect(captured, isNotNull);
    expect(captured!.toJson().keys, ['deadline']);
  });
}

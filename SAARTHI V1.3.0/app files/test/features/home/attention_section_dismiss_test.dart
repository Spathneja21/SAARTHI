import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/dto/task_dto.dart';
import 'package:saarthi/core/data/attention.dart';
import 'package:saarthi/core/data/schedule_diff.dart';
import 'package:saarthi/features/home/widgets/attention_section.dart';

TaskDto _task(String id) => TaskDto(
  id: id,
  title: id,
  category: TaskCategory.deepWork,
  energyRequirement: EnergyLevel.medium,
  estimatedDuration: 60,
  priority: 5,
  deadline: DateTime(2026, 12, 4, 18),
  status: TaskStatus.scheduled,
  procrastinationCount: 0,
  rescheduleCount: 0,
  skipCount: 0,
  createdAt: DateTime(2026, 11, 20),
  updatedAt: DateTime(2026, 11, 20),
  hasActiveSlot: false,
);

void main() {
  testWidgets('each row has a ×, except a proposal', (tester) async {
    final dismissed = <String>[];
    final unplaced = AttentionItem(
      task: _task('Essay'),
      kind: AttentionKind.unplaced,
    );
    final proposal = AttentionItem(
      task: _task('Gym'),
      kind: AttentionKind.proposed,
      nextSession: SessionSpan(
        DateTime(2026, 12, 4, 9),
        DateTime(2026, 12, 4, 10),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AttentionSection(
              items: [proposal, unplaced],
              onAction: (_, _) {},
              onDismiss: (i) => dismissed.add(i.task.id),
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(ValueKey('dismiss-${unplaced.key}')), findsOneWidget);
    expect(find.byKey(ValueKey('dismiss-${proposal.key}')), findsNothing);
    await tester.tap(find.byKey(ValueKey('dismiss-${unplaced.key}')));
    expect(dismissed, ['Essay']);
  });
}

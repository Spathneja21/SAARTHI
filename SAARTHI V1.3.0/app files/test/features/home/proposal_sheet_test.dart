import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/data/schedule_diff.dart';
import 'package:saarthi/features/home/widgets/proposal_sheet.dart';

Proposal essay({DateTime? deadline}) => Proposal(
  taskId: 'e',
  title: 'Essay',
  sessions: [SessionSpan(DateTime(2026, 12, 1, 16), DateTime(2026, 12, 1, 17))],
  deadline: deadline,
);

void main() {
  test('late only when a session ends after the deadline', () {
    expect(essay(deadline: DateTime(2026, 12, 2)).late, isFalse);
    expect(essay(deadline: DateTime(2026, 12, 1, 16, 30)).late, isTrue);
    expect(essay().late, isFalse);
  });

  testWidgets('Keep and Change answer the sheet', (tester) async {
    ProposalAnswer? answer;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answer = await ProposalSheet.show(
              context,
              proposals: [essay(deadline: DateTime(2026, 12, 1, 16, 30))],
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Saarthi suggests'), findsOneWidget);
    expect(find.textContaining('After its deadline'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('proposal-change-e')));
    await tester.pumpAndSettle();
    expect(answer, isA<ChangeOne>());

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('proposal-keep')));
    await tester.pumpAndSettle();
    expect(answer, isA<KeepAll>());
  });
}

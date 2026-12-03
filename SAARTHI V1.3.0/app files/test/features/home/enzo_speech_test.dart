import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/features/home/widgets/enzo_speech.dart';

void main() {
  Future<EnzoSays> pump(WidgetTester tester) async {
    final says = EnzoSays();
    addTearDown(says.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomLeft,
            child: EnzoSpeechBubble(says: says),
          ),
        ),
      ),
    );
    return says;
  }

  testWidgets('Enzo says it, then goes quiet on his own', (tester) async {
    final says = await pump(tester);
    var spoke = 0, quiet = 0;
    says.onSpeak = () => spoke++;
    says.onQuiet = () => quiet++;
    says.say('Task completed.');
    await tester.pumpAndSettle();
    expect(find.text('Task completed.'), findsOneWidget);
    expect(spoke, 1);

    await tester.pump(EnzoSays.holdFor('Task completed.', hasAction: false));
    await tester.pumpAndSettle();
    expect(find.text('Task completed.'), findsNothing);
    expect(quiet, 1);
  });

  testWidgets('a tap closes it; its button runs and closes it', (tester) async {
    final says = await pump(tester);
    says.say('Moved Gym.');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('enzo-bubble')));
    await tester.pumpAndSettle();
    expect(find.text('Moved Gym.'), findsNothing);

    var undone = false;
    says.say(
      'Dropped Gym.',
      actionLabel: 'Undo',
      onAction: () => undone = true,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('enzo-bubble-action')));
    await tester.pumpAndSettle();
    expect(undone, isTrue);
    expect(find.text('Dropped Gym.'), findsNothing);
  });

  testWidgets('a new line replaces the one showing', (tester) async {
    final says = await pump(tester);
    says.say('Planned 3 tasks.');
    await tester.pumpAndSettle();
    says.say('Task updated.');
    await tester.pumpAndSettle();
    expect(find.text('Planned 3 tasks.'), findsNothing);
    expect(find.text('Task updated.'), findsOneWidget);
    says.dismiss();
    await tester.pumpAndSettle();
  });
}

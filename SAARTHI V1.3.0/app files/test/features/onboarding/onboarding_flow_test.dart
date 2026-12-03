import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:saarthi/core/api/api_client.dart';
import 'package:saarthi/core/data/repositories/schedule_repository.dart';
import 'package:saarthi/core/data/stores/commitment_store.dart';
import 'package:saarthi/features/avatar/saarthi_avatar.dart';
import 'package:saarthi/features/onboarding/onboarding_flow.dart';

/// Onboarding with Enzo: he peeks in on the name page, introduces himself on
/// the next, and the information pages can be tapped through.
void main() {
  Future<void> pumpFlow(WidgetTester tester) async {
    // No token: the store's load fails quietly, which is all these need.
    final store = CommitmentStore(
      ScheduleRepository(ApiClient.withTokenProvider(() async => null)),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: const MaterialApp(home: OnboardingFlow()),
      ),
    );
  }

  /// Leaves the flow and lets every pending timer (typing, auto-advance,
  /// Enzo's script) run out, so none is left behind at the end of the test.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  }

  testWidgets('Enzo peeks in, then introduces himself after the name', (
    tester,
  ) async {
    await pumpFlow(tester);
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.byType(SaarthiAvatar), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Shabd');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    // "Done" closes the keyboard rather than leaving it up over the next page.
    expect(tester.testTextInput.isVisible, isFalse);

    // Slide over, Enzo hops in, the text types out at a readable pace.
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      find.textContaining("I'll plan your days", findRichText: true),
      findsNothing,
    );
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      find.textContaining("I'm Enzo.", findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('Hi Shabd!', findRichText: true),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    // A tap moves on without waiting for the auto-advance.
    await tester.tapAt(tester.getCenter(find.byType(PageView)));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text("Let's get you started."), findsOneWidget);

    await leave(tester);
  });

  testWidgets('the intro waits until its words are read before moving on', (
    tester,
  ) async {
    await pumpFlow(tester);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.enterText(find.byType(TextField), 'Shabd');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    // Typing (about 4 s) plus most of the reading time: still on the intro.
    for (var i = 0; i < 65; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text("Let's get you started."), findsNothing);
    expect(
      find.textContaining("Let's begin.", findRichText: true),
      findsOneWidget,
    );
    // Then it moves on by itself.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text("Let's get you started."), findsOneWidget);
    await leave(tester);
  });

  testWidgets('an empty name gets a shake and keeps the user on the page', (
    tester,
  ) async {
    await pumpFlow(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.showKeyboard(find.byType(TextField));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Please enter your name to continue.'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
    await leave(tester);
  });

  testWidgets('with Reduce Motion the whole introduction still plays out', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    await pumpFlow(tester);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField), 'Ashu');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      find.textContaining("I'm Enzo.", findRichText: true),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await leave(tester);
  });
}

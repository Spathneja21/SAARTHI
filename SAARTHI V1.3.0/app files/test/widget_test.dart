import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:saarthi/core/api/api_client.dart';
import 'package:saarthi/core/data/repositories/schedule_repository.dart';
import 'package:saarthi/core/data/stores/commitment_store.dart';
import 'package:saarthi/features/avatar/saarthi_avatar.dart';
import 'package:saarthi/shared/theme/accents.dart';
import 'package:saarthi/shared/theme/typography.dart';
import 'package:saarthi/features/splash/splash_reader.dart';
import 'package:saarthi/features/splash/splash_screen.dart';

/// The splash on its own, signed out. The whole app (SaarthiApp) can't be
/// pumped in a test: it starts Firebase and every store.
void main() {
  Widget splash({bool reduceMotion = false}) {
    final store = CommitmentStore(
      ScheduleRepository(ApiClient.withTokenProvider(() async => null)),
    );
    return ChangeNotifierProvider.value(
      value: store,
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: SplashScreen(currentUser: () => null),
        ),
      ),
    );
  }

  group('the splash: Enzo reads', () {
    testWidgets('the words scroll past, with SAARTHI among them', (
      tester,
    ) async {
      // A phone's screen (iPhone 17 Pro, in points).
      tester.view
        ..physicalSize = const Size(402, 874)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(splash());
      await tester.pump(const Duration(milliseconds: 500));
      // The list repeats, so a word can be on screen more than once.
      expect(find.text('Planning'), findsWidgets);
      expect(find.text('SAARTHI'), findsWidgets);
      expect(find.byType(SaarthiAvatar), findsOneWidget);
      // Through the double take and the light-up, without errors.
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('SAARTHI'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('with Reduce Motion, SAARTHI is lit straight away', (
      tester,
    ) async {
      await tester.pumpWidget(splash(reduceMotion: true));
      await tester.pump();
      final lit = tester
          .widgetList<Text>(find.text('SAARTHI'))
          .where((t) => t.style?.color == kNowAccent);
      expect(lit, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });

    test('he flicks on to Progress, then comes back to SAARTHI', () {
      const t = ReaderTimeline.total;
      final passed = ReaderTimeline.scrollAt(ReaderTimeline.back.$1);
      // On to "Progress", three words past SAARTHI.
      expect(passed, ReaderTimeline.saarthi + 3);
      expect(ReaderTimeline.words[passed.toInt()], 'Progress');
      expect(ReaderTimeline.scrollAt(t), ReaderTimeline.saarthi);
      expect(ReaderTimeline.scrollAt(0), 0);
      expect(ReaderTimeline.lightAt(ReaderTimeline.surprised), 0);
      expect(ReaderTimeline.lightAt(t), 1);
    });

    testWidgets('the longest word nearly fills the width', (tester) async {
      for (final width in [375.0, 402.0, 430.0]) {
        final size = ReaderScene.fittedSize(width);
        final p = TextPainter(
          text: TextSpan(
            text: 'Consistency',
            style: AppType.hero(size: size),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final margin = (width - p.width) / 2;
        expect(margin, greaterThan(0));
        expect(margin, lessThan(30));
      }
    });
  });
}

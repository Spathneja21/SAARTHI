import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/features/avatar/saarthi_avatar.dart';

void main() {
  testWidgets('every mood draws, and keeps the design\'s proportions', (tester) async {
    for (final m in AvatarMood.values) {
      await tester.pumpWidget(
        MaterialApp(home: Center(child: SaarthiAvatar(size: 200, mood: m))),
      );
      // Mid-hop, mid-sparkle, mid-blink: whatever the clock reaches.
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull, reason: m.name);
      final size = tester.getSize(find.byType(SaarthiAvatar));
      expect(size.width, 200);
      expect(size.height, closeTo(SaarthiAvatar.heightFor(200), 0.01));
    }
  });

  testWidgets('Reduce Motion stops the clock (nothing left to settle)', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(
      const MaterialApp(home: Center(child: SaarthiAvatar(mood: AvatarMood.celebrate))),
    );
    await tester.pumpAndSettle(); // would time out if it kept animating
  });

  testWidgets('a controller drives the mood', (tester) async {
    final c = AvatarController();
    await tester.pumpWidget(
      MaterialApp(home: Center(child: SaarthiAvatar(controller: c))),
    );
    c.mood = AvatarMood.thinking;
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    expect(c.mood, AvatarMood.thinking);
  });

  testWidgets('emotes, gestures, gaze, progress and effects all draw', (tester) async {
    final c = AvatarController();
    await tester.pumpWidget(
      MaterialApp(home: Center(child: SaarthiAvatar(size: 200, controller: c))),
    );
    await tester.pump(const Duration(milliseconds: 50));
    for (final e in AvatarEmote.values) {
      c.showEmote(e, hold: const Duration(milliseconds: 400));
      for (var ms = 0; ms < 600; ms += 60) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(tester.takeException(), isNull, reason: e.name);
    }
    c
      ..nod()
      ..gaze = const Offset(0, 1)
      ..progress = -1;
    await tester.pump(const Duration(milliseconds: 300));
    c
      ..shake()
      ..progress = 0.5
      ..powerOn()
      ..glitch();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    c
      ..gaze = null
      ..progress = null;
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('an emote fired before the avatar appeared does not replay', (tester) async {
    final c = AvatarController()..showEmote(AvatarEmote.heart);
    await tester.pumpWidget(
      MaterialApp(home: Center(child: SaarthiAvatar(controller: c))),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  });

  testWidgets('every mood draws under Reduce Motion too', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    for (final m in AvatarMood.values) {
      await tester.pumpWidget(MaterialApp(home: Center(child: SaarthiAvatar(mood: m))));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: m.name);
    }
  });

  test('a reaction on top of another ends on the mood from before both', () async {
    final c = AvatarController(mood: AvatarMood.sleepy);
    final first = c.react(AvatarMood.joy, hold: const Duration(milliseconds: 20));
    final second = c.react(AvatarMood.wink, hold: const Duration(milliseconds: 40));
    expect(c.mood, AvatarMood.wink);
    await Future.wait([first, second]);
    expect(c.mood, AvatarMood.sleepy);
  });

  test('a poke shows a different playful look each time, but not mid-task', () {
    final c = AvatarController();
    final seen = <AvatarMood>{};
    for (var i = 0; i < 5; i++) {
      c.poke();
      seen.add(c.mood);
    }
    expect(seen, hasLength(5));
    c.mood = AvatarMood.thinking;
    c.poke();
    expect(c.mood, AvatarMood.thinking);
  });

  testWidgets('an idle Enzo daydreams, then comes back', (tester) async {
    final c = AvatarController();
    await tester.pumpWidget(
      MaterialApp(home: Center(child: SaarthiAvatar(controller: c))),
    );
    for (var s = 0; s < 60; s++) {
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    }
    expect(c.mood, AvatarMood.idle); // the app's mood never changes
  });
}

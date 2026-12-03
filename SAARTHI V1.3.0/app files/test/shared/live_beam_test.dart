import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/shared/widgets/live_beam.dart';

const _from = Color(0xFFFFAA40);
const _to = Color(0xFF9C40FF);

Widget _app({required bool reduceMotion, bool active = true}) => MediaQuery(
  data: MediaQueryData(disableAnimations: reduceMotion),
  child: MaterialApp(
    home: LiveBeam(
      radius: 14,
      active: active,
      child: const SizedBox(width: 100, height: 40),
    ),
  ),
);

final _beam = find.byKey(const ValueKey('live-beam'));

void main() {
  testWidgets('draws the beam normally', (tester) async {
    await tester.pumpWidget(_app(reduceMotion: false));
    expect(_beam, findsOneWidget);
    // Unmount before the test ends so the endless lap does not outlive it.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('draws no beam with Reduce Motion on', (tester) async {
    await tester.pumpWidget(_app(reduceMotion: true));
    expect(_beam, findsNothing);
    expect(find.byType(SizedBox), findsWidgets); // content is untouched
  });

  testWidgets('an inactive beam settles: no clock left running',
      (tester) async {
    await tester.pumpWidget(_app(reduceMotion: false, active: false));
    // Would time out if the lap kept ticking while invisible.
    await tester.pumpAndSettle();
  });

  group('gradient, matching Magic UI (from → to → transparent)', () {
    test('the head is colorFrom', () {
      expect(beamColorAt(1, _from, _to), _from);
    });

    test('the middle is colorTo', () {
      expect(beamColorAt(0.5, _from, _to), _to);
    });

    test('the tail fades to nothing', () {
      expect(beamColorAt(0, _from, _to).a, 0);
      expect(beamColorAt(0.25, _from, _to).a, closeTo(0.5, 0.01));
    });
  });
}

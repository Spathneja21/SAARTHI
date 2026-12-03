import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/shared/widgets/theme_toggle.dart';

void main() {
  Future<List<bool>> pumpToggle(WidgetTester tester, {required bool isDark}) async {
    final changes = <bool>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: ThemeToggle(isDark: isDark, onChanged: changes.add),
        ),
      ),
    ));
    return changes;
  }

  testWidgets('tapping in light mode asks for dark', (tester) async {
    final changes = await pumpToggle(tester, isDark: false);
    await tester.tap(find.byType(ThemeToggle));
    expect(changes, [true]);
  });

  testWidgets('tapping in dark mode asks for light', (tester) async {
    final changes = await pumpToggle(tester, isDark: true);
    await tester.tap(find.byType(ThemeToggle));
    expect(changes, [false]);
  });

  testWidgets('is exposed to screen readers as a toggle', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpToggle(tester, isDark: true);
    expect(
      tester.getSemantics(find.byType(ThemeToggle)),
      matchesSemantics(
        label: 'Dark mode',
        isButton: true,
        hasToggledState: true,
        isToggled: true,
        hasTapAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('the knob springs to the right in dark mode', (tester) async {
    await pumpToggle(tester, isDark: false);
    final knob = find.byWidgetPredicate((w) =>
        w is AnimatedContainer &&
        (w.decoration is BoxDecoration) &&
        (w.decoration as BoxDecoration).shape == BoxShape.circle);
    final lightX = tester.getTopLeft(knob).dx;

    await pumpToggle(tester, isDark: true);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(knob).dx, greaterThan(lightX));
  });
}

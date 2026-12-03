import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/dto/commitment_dto.dart';
import 'package:saarthi/shared/widgets/jelly_slider.dart';

Widget _host(Widget child) => MaterialApp(
      home: Scaffold(
        body: Center(child: SizedBox(width: 300, child: child)),
      ),
    );

void main() {
  testWidgets('tapping near the right end picks a value near the max',
      (tester) async {
    double? picked;
    await tester.pumpWidget(_host(JellySlider(
      value: 60,
      min: 15,
      max: 480,
      divisions: 31,
      color: Colors.blue,
      semanticLabel: 'Duration',
      onChanged: (v) => picked = v,
    )));

    final box = tester.getRect(find.byType(JellySlider));
    await tester.tapAt(Offset(box.right - 6, box.center.dy));
    expect(picked, 480);
  });

  testWidgets('values snap to the divisions', (tester) async {
    final seen = <double>[];
    await tester.pumpWidget(_host(JellySlider(
      value: 15,
      min: 15,
      max: 480,
      divisions: 31,
      color: Colors.blue,
      semanticLabel: 'Duration',
      onChanged: seen.add,
    )));

    final box = tester.getRect(find.byType(JellySlider));
    await tester.dragFrom(Offset(box.left + 20, box.center.dy), const Offset(120, 0));
    expect(seen, isNotEmpty);
    for (final v in seen) {
      expect((v - 15) % 15, 0, reason: '$v is not on a 15-minute step');
    }
  });

  testWidgets('a disabled slider ignores touches', (tester) async {
    await tester.pumpWidget(_host(const JellySlider(
      value: 3,
      min: 1,
      max: 5,
      divisions: 4,
      color: Colors.blue,
      semanticLabel: 'Priority',
      onChanged: null,
    )));
    final box = tester.getRect(find.byType(JellySlider));
    await tester.tapAt(Offset(box.right - 6, box.center.dy));
    // Nothing to assert on beyond "did not throw": there is no callback.
    expect(tester.takeException(), isNull);
  });

  testWidgets('screen readers can step it up and down', (tester) async {
    final handle = tester.ensureSemantics();
    double value = 3;
    await tester.pumpWidget(StatefulBuilder(
      builder: (context, setState) => _host(JellySlider(
        value: value,
        min: 1,
        max: 5,
        divisions: 4,
        color: Colors.blue,
        semanticLabel: 'Priority',
        valueLabel: (v) => '${v.round()} of 5',
        onChanged: (v) => setState(() => value = v),
      )),
    ));

    expect(
      tester.getSemantics(find.byType(JellySlider)),
      matchesSemantics(
        label: 'Priority',
        value: '3 of 5',
        increasedValue: '4 of 5',
        decreasedValue: '2 of 5',
        isSlider: true,
        hasIncreaseAction: true,
        hasDecreaseAction: true,
      ),
    );

    tester.semantics.performAction(
      find.semantics.byLabel('Priority'),
      SemanticsAction.increase,
    );
    await tester.pump();
    expect(value, 4);
    handle.dispose();
  });

  testWidgets('works inside an AlertDialog, which measures intrinsic width',
      (tester) async {
    // A LayoutBuilder-based slider throws here; this is the fixed-slot dialog.
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => AlertDialog(
          content: JellySlider(
            value: 60,
            min: 15,
            max: 720,
            divisions: 47,
            color: Colors.blue,
            semanticLabel: 'Duration',
            onChanged: (_) {},
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(JellySlider)).width, greaterThan(100));
  });

  test('a weekly slot given as start + duration can end exactly at midnight',
      () {
    final req = FixedCommitmentCreateRequest.weeklyFor(
      title: 'Late shift',
      dartWeekday: 1,
      start: const TimeOfDay(hour: 22, minute: 0),
      durationMinutes: 120,
    );
    expect(req.startMinute, 1320);
    expect(req.endMinute, 1440);
  });
}

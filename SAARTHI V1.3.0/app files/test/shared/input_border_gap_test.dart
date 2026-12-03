import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/shared/theme/shapes.dart';

const _size = Size(300, 56);
const _line = Color(0xFF0000FF);

/// Paints [border] the way the text field does when its label has floated up
/// to sit on the top edge, and returns the pixels.
Future<ByteData> _render(InputBorder border) async {
  final recorder = ui.PictureRecorder();
  border.paint(
    Canvas(recorder),
    Offset.zero & _size,
    gapStart: 16, // where the label starts (the field's horizontal padding)
    gapExtent: 60, // the label's width
    gapPercentage: 1, // fully floated
    textDirection: TextDirection.ltr,
  );
  final image = await recorder.endRecording().toImage(
    _size.width.toInt(),
    _size.height.toInt(),
  );
  return (await image.toByteData())!;
}

/// Alpha of the most opaque pixel in the top 4 rows at column [x], so the
/// check does not depend on exactly which row the 2px line lands on.
int _topEdgeAlpha(ByteData pixels, int x) {
  var most = 0;
  for (var y = 0; y < 4; y++) {
    final alpha = pixels.getUint8((y * _size.width.toInt() + x) * 4 + 3);
    if (alpha > most) most = alpha;
  }
  return most;
}

void main() {
  final border = AppShapes.inputBorder(
    14,
    side: const BorderSide(color: _line, width: 2),
  );

  // The label floats inside the filled box (1 Dec): the decorator lays it out
  // as a filled field, and the outline is never cut, even if a gap is passed.
  test('the label floats inside the box; the outline is drawn whole', () async {
    expect(border.isOutline, isFalse);
    final pixels = await _render(border);
    expect(
      _topEdgeAlpha(pixels, 45),
      greaterThan(200),
      reason: 'where an outline field would cut a gap for the label',
    );
    expect(_topEdgeAlpha(pixels, 200), greaterThan(200));
  });

  // The text field never keeps the border it is given: it calls copyWith on
  // focus and lerps between borders while animating. Each must keep the rule.
  test('copies and animation steps keep the whole outline', () async {
    final focused = border.copyWith(
      borderSide: const BorderSide(color: _line, width: 2),
    );
    final midAnimation = ShapeBorder.lerp(border, focused, 0.5)! as InputBorder;
    for (final b in [focused, midAnimation, border.scale(1)]) {
      expect(b.isOutline, isFalse, reason: '${b.runtimeType}');
      final pixels = await _render(b);
      expect(
        _topEdgeAlpha(pixels, 45),
        greaterThan(200),
        reason: '${b.runtimeType}',
      );
    }
  });
}

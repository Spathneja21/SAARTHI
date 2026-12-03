import 'package:flutter/material.dart';

/// Apple-style continuous-curvature corners for every rounded box in the app.
///
/// iOS draws rounded rectangles as superellipses ("squircles"): curvature ramps
/// in gradually instead of jumping from a straight edge into a circular arc,
/// which is why a plain `BorderRadius.circular` reads as slightly off next to
/// system UI. Flutter paints that same shape with [RoundedSuperellipseBorder],
/// the one the Cupertino widgets use.
///
/// Everything rounded goes through here — decorations, Material component
/// shapes, ink splashes, clips and text fields — so the corner is consistent
/// across the app and defined in exactly one place.
abstract final class AppShapes {
  /// A continuous-curvature rounded rectangle, for any `shape:` parameter and
  /// for `InkWell.customBorder`, so the splash follows the same corner.
  static RoundedSuperellipseBorder squircle(
    double radius, {
    BorderSide side = BorderSide.none,
  }) => RoundedSuperellipseBorder(
    borderRadius: BorderRadius.circular(radius),
    side: side,
  );

  /// The squircle counterpart of a rounded `BoxDecoration`.
  ///
  /// `BoxDecoration` can only draw circular-arc corners, so rounded boxes use a
  /// `ShapeDecoration` instead. It paints fills, gradients, a uniform border
  /// ([side]) and shadows the same way.
  static ShapeDecoration decoration({
    required double radius,
    Color? color,
    Gradient? gradient,
    BorderSide side = BorderSide.none,
    List<BoxShadow>? shadows,
  }) => ShapeDecoration(
    shape: squircle(radius, side: side),
    color: color,
    gradient: gradient,
    shadows: shadows,
  );

  /// A text-field border with the same corner. The decorator substitutes its
  /// own colour and width per state, so [side] only sets the resting look.
  static ShapedInputBorder inputBorder(
    double radius, {
    BorderSide side = const BorderSide(),
  }) => GappedShapedInputBorder(shape: squircle(radius), borderSide: side);
}

/// A [ShapedInputBorder] whose gap for the floating label actually works.
///
/// Flutter's own (3.47) cuts the gap by subtracting a thin rectangle from the
/// *filled* outline and then stroking the result, which strokes the edges of
/// the cut as well, so a line still runs straight through the floated label.
/// It also places the cut without adding the border's left offset.
///
/// This one strokes the whole outline and clips the gap out of the canvas
/// instead, so nothing is drawn behind the label.
///
/// The text field never keeps the border it is given: it calls [copyWith] when
/// focus changes and lerps between borders while animating. Every one of those
/// is overridden to return this class, or the broken painting would come back
/// the moment a field is tapped.
class GappedShapedInputBorder extends ShapedInputBorder {
  const GappedShapedInputBorder({
    super.borderSide,
    required super.shape,
    super.gapPadding,
  });

  /// Not an outline, as far as the text field's layout goes: the label stays
  /// inside the filled box when it floats, as in a filled field, instead of
  /// jumping into a gap cut in the border, half over the background (1 Dec,
  /// Shabd: the idle field was a filled box and the focused one an outline,
  /// so focusing a field changed its whole style). Focus now only changes the
  /// border's colour and width.
  @override
  bool get isOutline => false;

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0.0,
    double gapPercentage = 0.0,
    TextDirection? textDirection,
  }) {
    final outline = shape.getOuterPath(
      rect.deflate(borderSide.width / 2),
      textDirection: textDirection,
    );
    final stroke = borderSide.toPaint();
    // The label sits inside the box ([isOutline] is false), so the outline is
    // always drawn whole; the decorator still passes a gap while the label
    // animates, which would otherwise nick the top edge.
    if (!isOutline ||
        gapStart == null ||
        gapExtent <= 0 ||
        gapPercentage == 0) {
      canvas.drawPath(outline, stroke);
      return;
    }

    // The same gap geometry as OutlineInputBorder: the label's width plus
    // padding either side, growing with the float animation.
    final extent = (gapExtent + gapPadding * 2) * gapPercentage;
    final start = switch (textDirection ?? TextDirection.ltr) {
      TextDirection.rtl => gapStart + gapPadding - extent,
      TextDirection.ltr => gapStart - gapPadding,
    };
    final left = rect.left + (start < 0 ? 0 : start);
    // Tall enough to take out the whole stroke where it crosses the top edge.
    final reach = borderSide.width + 1;
    final gap = Rect.fromLTRB(
      left,
      rect.top - reach,
      left + extent,
      rect.top + reach,
    );

    canvas.save();
    canvas.clipPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(rect.inflate(reach)),
        Path()..addRect(gap),
      ),
    );
    canvas.drawPath(outline, stroke);
    canvas.restore();
  }

  @override
  GappedShapedInputBorder copyWith({
    BorderSide? borderSide,
    ShapeBorder? shape,
    double? gapPadding,
  }) {
    return GappedShapedInputBorder(
      borderSide: borderSide ?? this.borderSide,
      shape: shape ?? this.shape,
      gapPadding: gapPadding ?? this.gapPadding,
    );
  }

  @override
  GappedShapedInputBorder scale(double t) {
    return GappedShapedInputBorder(
      borderSide: borderSide.scale(t),
      shape: shape.scale(t),
      gapPadding: gapPadding * t,
    );
  }

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) {
    if (a is ShapedInputBorder) {
      return GappedShapedInputBorder(
        borderSide: BorderSide.lerp(a.borderSide, borderSide, t),
        shape: ShapeBorder.lerp(a.shape, shape, t)!,
        gapPadding: a.gapPadding,
      );
    }
    return super.lerpFrom(a, t);
  }

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) {
    if (b is ShapedInputBorder) {
      return GappedShapedInputBorder(
        borderSide: BorderSide.lerp(borderSide, b.borderSide, t),
        shape: ShapeBorder.lerp(shape, b.shape, t)!,
        gapPadding: b.gapPadding,
      );
    }
    return super.lerpTo(b, t);
  }
}

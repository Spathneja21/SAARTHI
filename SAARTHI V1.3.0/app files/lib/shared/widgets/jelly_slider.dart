import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A glossy "jelly" slider: a white-rimmed pill whose filled part looks like
/// candy, with a shine streak along the top and a darker band along the bottom.
///
/// Ported from the Uiverse "kawaii" range input (by FColombati). The CSS paints
/// the unfilled part with a row of box-shadows trailing the thumb; here it is
/// drawn directly, so the look is the same without that trick. Sizes follow the
/// original's proportions: the rim is a quarter of the track's height, and the
/// shine sits where the original puts it, in units of half the track height.
class JellySlider extends StatefulWidget {
  const JellySlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.color,
    required this.semanticLabel,
    this.divisions,
    this.valueLabel,
  });

  final double value;
  final double min;
  final double max;

  /// Number of discrete steps, as for [Slider.divisions]. Null is continuous.
  final int? divisions;

  /// Null disables the slider.
  final ValueChanged<double>? onChanged;

  /// The filled colour; the tint, shine and shading are all derived from it.
  final Color color;

  /// What the slider controls, for screen readers ("Duration").
  final String semanticLabel;

  /// How a value reads aloud ("1 hour 30 minutes"). Defaults to the number.
  final String Function(double value)? valueLabel;

  /// Height of the coloured track inside the rim.
  static const double trackHeight = 20;

  /// The white rim around the track.
  static const double rimWidth = 5;

  @override
  State<JellySlider> createState() => _JellySliderState();
}

class _JellySliderState extends State<JellySlider> {
  static const _r = JellySlider.trackHeight / 2;

  bool get _enabled => widget.onChanged != null && widget.max > widget.min;

  double get _fraction => widget.max > widget.min
      ? ((widget.value - widget.min) / (widget.max - widget.min)).clamp(
          0.0,
          1.0,
        )
      : 0.0;

  double _snap(double v) {
    final d = widget.divisions;
    if (d == null || d <= 0) return v;
    final step = (widget.max - widget.min) / d;
    return widget.min + ((v - widget.min) / step).round() * step;
  }

  double get _step {
    final d = widget.divisions;
    return (d != null && d > 0)
        ? (widget.max - widget.min) / d
        : (widget.max - widget.min) / 20;
  }

  /// Maps a touch to a value: the thumb's centre follows the finger, and it
  /// travels from one rounded end of the track to the other.
  void _update(double localX) {
    if (!_enabled) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final trackWidth = box.size.width - 2 * JellySlider.rimWidth;
    final travel = trackWidth - 2 * _r;
    final x = localX - JellySlider.rimWidth - _r;
    final t = travel <= 0 ? 0.0 : (x / travel).clamp(0.0, 1.0);
    final next = _snap(widget.min + t * (widget.max - widget.min));
    if (next != widget.value) {
      // A tick per step, the way iOS pickers feel under the thumb.
      HapticFeedback.selectionClick();
      widget.onChanged!(next);
    }
  }

  String _label(double v) => widget.valueLabel?.call(v) ?? v.toStringAsFixed(0);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final rim = isDark ? theme.colorScheme.surface : Colors.white;
    final base = _enabled ? widget.color : widget.color.withValues(alpha: 0.4);

    final up = (widget.value + _step).clamp(widget.min, widget.max);
    final down = (widget.value - _step).clamp(widget.min, widget.max);

    return Semantics(
      slider: true,
      label: widget.semanticLabel,
      value: _label(widget.value),
      increasedValue: _label(up),
      decreasedValue: _label(down),
      onIncrease: _enabled ? () => widget.onChanged!(_snap(up)) : null,
      onDecrease: _enabled ? () => widget.onChanged!(_snap(down)) : null,
      // No LayoutBuilder: dialogs such as AlertDialog measure their content's
      // intrinsic width, which LayoutBuilder cannot report. The bar simply
      // fills the width it is given, and touches read the laid-out size.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // Screen readers use the increase/decrease actions above; the raw
        // drag would otherwise surface as confusing scroll/tap actions.
        excludeFromSemantics: true,
        onTapDown: (d) => _update(d.localPosition.dx),
        onHorizontalDragStart: (d) => _update(d.localPosition.dx),
        onHorizontalDragUpdate: (d) => _update(d.localPosition.dx),
        // Pads the 30pt bar up to a comfortable touch height.
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: rim,
              shape: const StadiumBorder(),
              shadows: const [
                BoxShadow(color: Color(0x11000000), blurRadius: 16),
                BoxShadow(
                  color: Color(0x11000000),
                  blurRadius: 8,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.all(JellySlider.rimWidth),
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: _fraction),
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOutCubic,
                builder: (context, t, _) => CustomPaint(
                  painter: _JellyPainter(
                    fraction: t,
                    base: base,
                    tint: Color.lerp(base, rim, 0.7)!,
                    shine: Color.lerp(base, Colors.white, 0.4)!,
                    shade: Color.lerp(base, Colors.black, 0.12)!,
                  ),
                  child: const SizedBox(
                    width: double.infinity,
                    height: JellySlider.trackHeight,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _JellyPainter extends CustomPainter {
  _JellyPainter({
    required this.fraction,
    required this.base,
    required this.tint,
    required this.shine,
    required this.shade,
  });

  final double fraction;
  final Color base;
  final Color tint;
  final Color shine;
  final Color shade;

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final r = h / 2;
    // The original's unit: its track is 2em tall.
    final em = h / 2;
    final track = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(r),
    );
    canvas.save();
    canvas.clipRRect(track);

    // Unfilled: the pale tint.
    canvas.drawRRect(track, Paint()..color = tint);

    // Filled: the candy, ending in the thumb's rounded end.
    final thumbCentre = r + fraction * (size.width - 2 * r);
    final fill = RRect.fromLTRBR(0, 0, thumbCentre + r, h, Radius.circular(r));
    canvas.drawRRect(fill, Paint()..color = base);
    // Darker band along the bottom (the CSS's 70% → 80% gradient).
    canvas.drawRRect(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            shade.withValues(alpha: 0),
            shade.withValues(alpha: 0),
            shade,
          ],
          stops: const [0, 0.7, 0.8],
        ).createShader(fill.outerRect),
    );

    // Shine: a dot and a streak fixed at the track's left, showing only where
    // the fill reaches, and stopping short of the thumb's top edge as the CSS
    // thumb covers it.
    final thumbLeft = thumbCentre - r;
    final shineEnd = thumbLeft + 0.75 * em;
    final shinePaint = Paint()..color = shine;
    final y = 0.6 * em;
    final dotR = 0.2 * em;
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, 0, shineEnd.clamp(0.0, size.width), h));
    canvas.drawCircle(Offset(0.75 * em, y), dotR, shinePaint);
    canvas.drawRRect(
      RRect.fromLTRBR(
        1.25 * em - dotR,
        y - dotR,
        5 * em + dotR,
        y + dotR,
        Radius.circular(dotR),
      ),
      shinePaint,
    );
    canvas.restore();

    // The thumb's own glint, which travels with it.
    canvas.drawCircle(Offset(thumbLeft + 0.75 * em, y), dotR, shinePaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_JellyPainter old) =>
      old.fraction != fraction ||
      old.base != base ||
      old.tint != tint ||
      old.shine != shine ||
      old.shade != shade;
}

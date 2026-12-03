import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import '../theme/shapes.dart';

/// A short line of light that travels round the edge of a squircle — the
/// app's sign that something is happening right now.
///
/// A Flutter port of Magic UI's `BorderBeam` (magicui.design, border-beam):
/// a crisp [beamLength]-long segment, [strokeWidth] wide, moving along the
/// border at constant speed. Its head is [colorFrom], it passes through
/// [colorTo], and its tail fades to nothing. No blur and no glow — that is
/// what keeps it clean. The defaults are Magic UI's.
///
/// Kept for things that are live: the session in progress, the microphone
/// while it listens. Put on everything, it would stop meaning anything.
///
/// [radius] must be the corner radius of the box being wrapped, so the beam
/// follows that box's corners rather than cutting across them.
///
/// Turning [active] off fades the beam out rather than cutting it, so it can
/// follow state changes directly.
///
/// With Reduce Motion on (iOS Settings → Accessibility → Motion) there is no
/// beam at all: a light circling forever is exactly the motion that setting
/// exists to remove.
class LiveBeam extends StatefulWidget {
  const LiveBeam({
    super.key,
    required this.radius,
    required this.active,
    required this.child,
    this.colorFrom = const Color(0xFFFFAA40),
    this.colorTo = const Color(0xFF789DC9), // Palette.sky
    this.lap = const Duration(seconds: 6),
    this.beamLength = 50,
    this.strokeWidth = 1,
  });

  final double radius;
  final bool active;
  final Widget child;

  /// The colour at the head of the beam.
  final Color colorFrom;

  /// The colour the beam passes through before fading out at its tail.
  final Color colorTo;

  /// How long one trip round the edge takes.
  final Duration lap;

  /// Length of the lit segment, in logical pixels, measured along the edge.
  final double beamLength;

  final double strokeWidth;

  @override
  State<LiveBeam> createState() => _LiveBeamState();
}

class _LiveBeamState extends State<LiveBeam>
    with SingleTickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(
    vsync: this,
    duration: widget.lap,
  );
  bool _reduceMotion = false;

  /// Runs the clock only while the beam can be seen, so an inactive beam (or
  /// one hidden by Reduce Motion) costs nothing per frame.
  void _sync() {
    if (widget.active && !_reduceMotion) {
      if (!_progress.isAnimating) _progress.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) _progress.stop();
    _sync();
  }

  @override
  void didUpdateWidget(LiveBeam old) {
    super.didUpdateWidget(old);
    if (old.lap != widget.lap) {
      _progress.duration = widget.lap;
      if (_progress.isAnimating) _progress.repeat();
    }
    _sync();
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_reduceMotion) return widget.child;
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: widget.active ? 1 : 0,
              duration: const Duration(milliseconds: 300),
              // Stop the clock once the beam has faded out, not before, so it
              // keeps moving while it disappears.
              onEnd: () {
                if (!widget.active) _progress.stop();
              },
              child: CustomPaint(
                key: const ValueKey('live-beam'),
                painter: _BeamPainter(
                  progress: _progress,
                  radius: widget.radius,
                  beamLength: widget.beamLength,
                  strokeWidth: widget.strokeWidth,
                  colorFrom: widget.colorFrom,
                  colorTo: widget.colorTo,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The beam's colour at [t] along its length: 0 is the tail, 1 the head.
///
/// Magic UI's gradient runs head → middle → tail as from → to → transparent,
/// so the front half blends [from] into [to] and the back half fades [to] out.
@visibleForTesting
Color beamColorAt(double t, Color from, Color to) {
  if (t >= 0.5) return Color.lerp(to, from, (t - 0.5) * 2)!;
  return to.withValues(alpha: to.a * t * 2);
}

class _BeamPainter extends CustomPainter {
  _BeamPainter({
    required this.progress,
    required this.radius,
    required this.beamLength,
    required this.strokeWidth,
    required this.colorFrom,
    required this.colorTo,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final double radius;
  final double beamLength;
  final double strokeWidth;
  final Color colorFrom;
  final Color colorTo;

  /// Enough pieces that the gradient reads as smooth on a 50px beam.
  static const _slices = 24;

  @override
  void paint(Canvas canvas, Size size) {
    // Centre the stroke on the box's own edge, inset by half its width so it
    // is not clipped by the box's bounds.
    final inset = strokeWidth / 2;
    final rect = (Offset.zero & size).deflate(inset);
    final outline = AppShapes.squircle(
      math.max(0, radius - inset),
    ).getOuterPath(rect);
    // One pass only: the iterable computeMetrics returns is consumed as it is
    // walked, so checking isEmpty and then reading first finds nothing.
    final metrics = outline.computeMetrics().iterator;
    if (!metrics.moveNext()) return;
    final edge = metrics.current;
    final total = edge.length;
    if (total == 0) return;

    final length = math.min(beamLength, total);
    final head = progress.value * total;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.butt;

    for (var i = 0; i < _slices; i++) {
      final from = head - length + length * i / _slices;
      final to = head - length + length * (i + 1) / _slices;
      paint.color = beamColorAt((i + 0.5) / _slices, colorFrom, colorTo);
      _strokeSpan(canvas, edge, from, to, total, paint);
    }
  }

  /// Strokes the part of [edge] between distances [from] and [to], wrapping
  /// past the path's starting point — the beam crosses it once every lap.
  void _strokeSpan(
    Canvas canvas,
    PathMetric edge,
    double from,
    double to,
    double total,
    Paint paint,
  ) {
    final a = from % total;
    final b = to % total;
    if (a <= b) {
      canvas.drawPath(edge.extractPath(a, b), paint);
    } else {
      canvas.drawPath(edge.extractPath(a, total), paint);
      canvas.drawPath(edge.extractPath(0, b), paint);
    }
  }

  @override
  bool shouldRepaint(_BeamPainter old) =>
      old.radius != radius ||
      old.beamLength != beamLength ||
      old.strokeWidth != strokeWidth ||
      old.colorFrom != colorFrom ||
      old.colorTo != colorTo;
}

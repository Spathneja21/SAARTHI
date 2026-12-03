import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/palette.dart';

/// The app's static backdrop: a soft radial glow from the top-left corner,
/// a few skewed streaks of sky that fade out, fine grain, and a dot grid.
///
/// A Flutter port of the "elegant dark pattern" web background Shabd chose
/// (30 Nov 2026), in the app's palette: night with sky streaks in dark mode,
/// mist with sky streaks in light mode. It replaces the animated
/// FluidMorphBackground. Nothing moves, so it paints once per size and
/// brightness and never again.
class PatternBackground extends StatelessWidget {
  const PatternBackground({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _PatternPainter(dark ? _Look.dark : _Look.light),
        ),
      ),
    );
  }
}

/// The colours one theme paints with.
class _Look {
  const _Look({
    required this.base,
    required this.glow,
    required this.streak,
    required this.streakOpacity,
    required this.dot,
    required this.grain,
  });

  /// Where the glow has faded out (bottom right).
  final Color base;

  /// The top-left corner.
  final Color glow;
  final Color streak;
  final double streakOpacity;
  final Color dot;
  final Color grain;

  static const dark = _Look(
    base: Color(0xFF1A1E29),
    glow: Color(0xFF3A4358),
    streak: Palette.sky,
    streakOpacity: 0.2,
    dot: Color(0x1AFFFFFF), // white at 10%
    grain: Color(0x0FFFFFFF),
  );

  static const light = _Look(
    base: Color(0xFFD9E0EB),
    glow: Color(0xFFFFFFFF),
    streak: Palette.sky,
    streakOpacity: 0.3,
    dot: Color(0x1F33548A), // navy at 12%
    grain: Color(0x0A1F2A3F),
  );
}

/// Each streak's horizontal mask, as (opacity, position) stops. Taken from
/// the original's five layers.
const _streakMasks = <List<(double, double)>>[
  [(0, 0), (1, .20), (0, .36), (1, .55), (.13, .67), (1, .78), (0, .97)],
  [(0, .11), (1, .25), (.55, .41), (.13, .67), (1, .78), (0, .97)],
  [
    (0, .09),
    (1, .20),
    (.55, .28),
    (.424, .40),
    (1, .48),
    (.267, .54),
    (.13, .78),
    (1, .88),
    (0, .97),
  ],
  [
    (0, 0),
    (1, .17),
    (.55, .26),
    (1, .35),
    (0, .47),
    (.13, .69),
    (1, .79),
    (0, .97),
  ],
  [
    (0, 0),
    (1, .20),
    (.55, .27),
    (1, .42),
    (0, .48),
    (.13, .67),
    (1, .74),
    (1, .82),
    (.47, .88),
    (0, .97),
  ],
];

/// How much wider than the screen the streak bands are spread.
const _streakScale = 1.4;

/// Where the top band sits in the masks; the skew pivot puts it at the
/// top-left corner.
const _topBand = 0.88;

class _PatternPainter extends CustomPainter {
  const _PatternPainter(this.look);

  final _Look look;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = look.base);

    // The glow and the streaks, faded out together towards the bottom right.
    canvas.saveLayer(rect, Paint());
    _cornerGradient(
      canvas,
      size,
      rx: 1,
      ry: 1,
      colors: [look.glow, look.base],
      stops: const [0, 1],
    );
    for (final mask in _streakMasks) {
      _streak(canvas, size, mask);
    }
    _cornerGradient(
      canvas,
      size,
      rx: 1.25,
      ry: 1,
      colors: const [
        Color(0xFF000000),
        Color(0x39000000), // 22.4%
        Color(0x00000000),
      ],
      stops: const [0, .883, 1],
      blendMode: BlendMode.dstIn,
    );
    canvas.restore();

    _grain(canvas, size);
    _dots(canvas, size);
  }

  /// An elliptical radial gradient centred on the top-left corner, with radii
  /// [rx] × width and [ry] × height (CSS `radial-gradient(rx ry at 0% 0%)`).
  void _cornerGradient(
    Canvas canvas,
    Size size, {
    required double rx,
    required double ry,
    required List<Color> colors,
    required List<double> stops,
    BlendMode blendMode = BlendMode.srcOver,
  }) {
    canvas.save();
    canvas.scale(rx * size.width, ry * size.height);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, 1 / rx, 1 / ry),
      Paint()
        ..blendMode = blendMode
        ..shader = ui.Gradient.radial(Offset.zero, 1, colors, stops),
    );
    canvas.restore();
  }

  /// One streak: sky fading downwards, cut into bands by [mask], skewed 45°.
  ///
  /// Skewed about the centre, as in the original, the streaks stopped short
  /// of the top-left corner on a tall phone, at a hard diagonal edge. So
  /// (1 Dec) the bands are [_streakScale] times wider, the skew pivots high
  /// enough that the top band runs out through the corner, and the layer is
  /// drawn wide enough that no edge shows.
  void _streak(Canvas canvas, Size size, List<(double, double)> mask) {
    final rect = Offset.zero & size;
    final bandsWidth = size.width * _streakScale;
    final pivotY = size.width * (_streakScale * _topBand - 0.1);
    canvas.saveLayer(
      rect,
      Paint()..color = Color.fromRGBO(0, 0, 0, look.streakOpacity),
    );
    canvas.translate(0, pivotY);
    canvas.transform(
      Float64List.fromList([
        1, 0, 0, 0, //
        1, 1, 0, 0, // skewX(45°): x' = x + y
        0, 0, 1, 0,
        0, 0, 0, 1,
      ]),
    );
    canvas.translate(0, -pivotY);
    // Covers the screen after the skew, whichever way the screen is shaped.
    final layer = Rect.fromLTRB(
      -size.height,
      0,
      size.width + size.height,
      size.height,
    );
    canvas.drawRect(
      layer,
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height), [
          look.streak,
          look.streak.withValues(alpha: 0),
        ]),
    );
    canvas.drawRect(
      layer,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(bandsWidth, 0),
          [for (final (a, _) in mask) Color.fromRGBO(0, 0, 0, a)],
          [for (final (_, p) in mask) p],
        ),
    );
    canvas.restore();
  }

  /// Fine grain, the same every time (seeded), so it reads as texture rather
  /// than noise.
  void _grain(Canvas canvas, Size size) {
    final random = Random(7);
    final count = (size.width * size.height / 40).round();
    final points = List.generate(
      count,
      (_) => Offset(
        random.nextDouble() * size.width,
        random.nextDouble() * size.height,
      ),
    );
    canvas.drawPoints(
      ui.PointMode.points,
      points,
      Paint()
        ..color = look.grain
        ..strokeWidth = 1,
    );
  }

  /// A dot every 20 px.
  void _dots(Canvas canvas, Size size) {
    const step = 20.0;
    final points = [
      for (var y = 1.0; y < size.height; y += step)
        for (var x = 1.0; x < size.width; x += step) Offset(x, y),
    ];
    canvas.drawPoints(
      ui.PointMode.points,
      points,
      Paint()
        ..color = look.dot
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_PatternPainter old) => old.look != look;
}

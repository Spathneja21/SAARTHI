import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../shared/theme/accents.dart';
import '../../shared/theme/typography.dart';
import '../avatar/saarthi_avatar.dart';

/// The launch scene (Shabd, 3–4 Dec): Enzo reads. A tight list of the words
/// Saarthi stands for, repeating in order, scrolls up the screen at one
/// steady pace, past SAARTHI, and stops dead on "Progress" (its second time
/// on screen: the list starts with one above "Planning"). Enzo realises he
/// went past it: a double take, a quick flick back, and SAARTHI lifts out of
/// the list in orange while the rest vanish. Then Enzo shrinks into his
/// corner on Home. It replaced the old word wall and its "falling flower".
///
/// Timed in seconds by [ReaderTimeline], drawn for one moment by
/// [ReaderScene]; the splash screen runs the clock.
abstract final class ReaderTimeline {
  /// The old word wall's order: SAARTHI in the middle of the list.
  static const words = [
    'Planning',
    'Focus',
    'Discipline',
    'Momentum',
    'Balance',
    'Priorities',
    'SAARTHI',
    'Consistency',
    'Clarity',
    'Progress',
    'Growth',
  ];
  static const saarthi = 6;

  static const total = 6.0;
  static const fadeIn = (0.0, 0.3);

  /// The read: from "Planning" on the middle line to "Progress", three
  /// words past SAARTHI.
  static const read = (0.35, 0.35 + readTime);

  /// One steady pace for the whole read (Shabd, 4 Dec): 5.4 words a
  /// second, after a short ramp to get going.
  static const pace = 5.4, ramp = 0.15;
  static const readTime = overshoot / pace + ramp / 2;
  static const overshoot = 9.0;

  /// The double take as it stops, then a flick back to SAARTHI.
  static const surprised = 0.35 + readTime;

  /// The flick back is quick (Shabd, 4 Dec): he knows where it is.
  static const back = (2.4, 2.82);

  /// SAARTHI lights up; Enzo is pleased.
  static const light = (2.82, 3.12);
  static const happy = 2.87, nod = 2.99;

  /// At the end Enzo shrinks and slides from the bottom centre into his
  /// corner on Home, so Home takes over without him moving.
  static const settle = (5.45, 5.95);

  static double progress((double, double) w, double t) =>
      ((t - w.$1) / (w.$2 - w.$1)).clamp(0.0, 1.0);

  /// Where the list is at [t], in lines: 0 puts "Planning" on the middle
  /// line, [saarthi] puts SAARTHI there.
  static double scrollAt(double t) {
    if (t < back.$1) return overshoot * cruise(progress(read, t));
    return overshoot +
        (saarthi - overshoot) * fling(progress(back, t), friction: 6);
  }

  /// How far the list has travelled, 0–1, at [p] (0–1) of the way through
  /// the read: up to [pace] over [ramp], then that pace all the way, and a
  /// dead stop on "Progress" when Enzo realises.
  static double cruise(double p) {
    if (p <= 0) return 0;
    if (p >= 1) return 1;
    const a = ramp / readTime; // the share of the read spent ramping up
    const v = 1 / (1 - a / 2);
    return p < a ? v * p * p / (2 * a) : v * (p - a / 2);
  }

  /// How far a flicked list has travelled, 0–1, at [p] (0–1) of the way
  /// through its glide. A phone's scroll physics: a brief push from the
  /// finger, then fast and slowing under friction, settling gently onto
  /// the end.
  static double fling(double p, {double friction = 3.4}) {
    const push = 0.06; // the finger's drag before it lets go
    if (p <= 0) return 0;
    if (p < push) return 0.02 * Curves.easeIn.transform(p / push);
    final q = (p - push) / (1 - push);
    // Friction: lower is a softer push and a longer glide.
    final k = friction;
    return 0.02 + 0.98 * (1 - math.exp(-k * q)) / (1 - math.exp(-k));
  }

  /// 0–1: SAARTHI turning orange and the rest vanishing completely.
  static double lightAt(double t) =>
      Curves.easeOut.transform(progress(light, t));
}

/// One moment of the launch scene, at [t] seconds.
class ReaderScene extends StatelessWidget {
  const ReaderScene({super.key, required this.t, required this.enzo});

  final double t;
  final AvatarController enzo;

  /// How far the longest word stays from each edge.
  static const edge = 16.0;

  /// Enzo's place and size on Home (`HomeScreen._fabInset`, `_enzoSize`),
  /// where he ends up, so he doesn't move when Home takes over. Until then
  /// he's [enzoBig], at the bottom centre (Shabd, 4 Dec).
  static const enzoInset = 26.0, enzoSize = 84.0, enzoBig = 168.0;

  /// How much higher than his Home spot he sits while reading.
  static const enzoRaise = 70.0;

  /// How tightly the words sit, as a multiple of the type size: tighter
  /// than the old word wall (1.06).
  static const lineSpacing = 0.98;

  /// How much larger SAARTHI grows when it's chosen: up to a third, but
  /// never wider than the screen allows.
  static double saarthiScale(double size, double width) {
    final p = TextPainter(
      text: TextSpan(
        text: ReaderTimeline.words[ReaderTimeline.saarthi],
        style: AppType.wordmark(size: size),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    return math.min(1.35, (width - 2 * edge) / p.width);
  }

  /// The type size that makes the longest word fill [width] but for [edge]
  /// either side.
  static double fittedSize(double width) {
    const probe = 100.0;
    var widest = 0.0;
    for (final w in ReaderTimeline.words) {
      final p = TextPainter(
        text: TextSpan(
          text: w,
          style: AppType.hero(size: probe),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      widest = math.max(widest, p.width);
    }
    return probe * (width - 2 * edge) / widest;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth, h = constraints.maxHeight;
        final size = fittedSize(w);
        final line = size * lineSpacing;
        final middle = h * 0.4;
        final scroll = ReaderTimeline.scrollAt(t);
        final light = ReaderTimeline.lightAt(t);
        final lift = ReaderTimeline.progress(ReaderTimeline.light, t);
        final faint = theme.colorScheme.primary.withValues(alpha: 0.2);
        final ink = theme.colorScheme.onSurface;
        final count = ReaderTimeline.words.length;

        final words = <Widget>[];
        final above = (middle / line).ceil() + 1;
        final below = ((h - middle) / line).ceil() + 1;
        for (var i = scroll.floor() - above; i <= scroll.ceil() + below; i++) {
          final offset = i - scroll;
          // The list repeats in order: after Growth comes Planning again.
          final index = ((i % count) + count) % count;
          // Only the SAARTHI he reads is orange; repeats are plain.
          final isSaarthi = i == ReaderTimeline.saarthi;
          final near = (1 - (offset.abs() - 0.35) / 0.8).clamp(0.0, 1.0);
          var color = isSaarthi
              ? Color.lerp(kNowAccent.withValues(alpha: 0.3), ink, near)!
              : Color.lerp(faint, ink, near)!;
          var scale = 1.0, rise = 0.0;
          if (light > 0) {
            final read = i == ReaderTimeline.saarthi;
            color = read
                ? Color.lerp(color, kNowAccent, light)!
                : Color.lerp(color, faint.withValues(alpha: 0), light)!;
            if (read) {
              // Lifted off the list: larger and raised, with a little
              // spring as it settles. (A text shadow drew a grey box
              // behind it under the edge fade, so none.)
              final pop = Curves.easeOutBack.transform(lift);
              scale = 1 + (saarthiScale(size, w) - 1) * pop;
              rise = line * 0.35 * pop;
            }
          }
          final y = middle + offset * line - rise;
          words.add(
            Positioned(
              left: 0,
              right: 0,
              top: y - line / 2,
              height: line,
              child: Center(
                child: Transform.scale(
                  scale: scale,
                  child: Text(
                    ReaderTimeline.words[index],
                    maxLines: 1,
                    softWrap: false,
                    // Sized to the screen's width already: the system text
                    // size would push the longest word off the edges.
                    textScaler: TextScaler.noScaling,
                    // The SAARTHI he reads is the wordmark; repeats and the
                    // other words are the display face.
                    style:
                        (isSaarthi
                                ? AppType.wordmark(size: size, color: color)
                                : AppType.hero(size: size, color: color))
                            .copyWith(height: 1),
                  ),
                ),
              ),
            ),
          );
        }

        final settle = Curves.easeInOutCubic.transform(
          ReaderTimeline.progress(ReaderTimeline.settle, t),
        );
        final enzoNow = enzoBig + (enzoSize - enzoBig) * settle;

        return Opacity(
          opacity: Curves.easeOut.transform(
            ReaderTimeline.progress(ReaderTimeline.fadeIn, t),
          ),
          child: Stack(
            children: [
              // Soft top and bottom edges, so words slide in and out.
              Positioned.fill(
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (rect) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x00000000),
                      Color(0xFF000000),
                      Color(0xFF000000),
                      Color(0x00000000),
                    ],
                    // The words run on to the bottom, behind Enzo (Shabd,
                    // 4 Dec), fading only at the very edges.
                    stops: [0.03, 0.14, 0.86, 0.99],
                  ).createShader(rect),
                  child: Stack(children: words),
                ),
              ),
              Positioned(
                left:
                    (w - enzoBig) / 2 +
                    (enzoInset - (w - enzoBig) / 2) * settle,
                bottom: safeBottom + enzoInset + enzoRaise * (1 - settle),
                child: SaarthiAvatar(
                  size: enzoNow,
                  controller: enzo,
                  semanticLabel: '',
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

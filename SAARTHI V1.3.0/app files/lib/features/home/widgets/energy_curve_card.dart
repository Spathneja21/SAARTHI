import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../../core/api/dto/energy_curve_dto.dart';
import '../../../shared/widgets/surface_panel.dart';

/// "Your energy by hour": the curve the planner places tasks with, against
/// the typical one every user starts from, and the hours the user actually
/// finishes most in (from the behaviour profile) shaded behind them. Tap or
/// drag across it to read an hour.
class EnergyCurveCard extends StatefulWidget {
  const EnergyCurveCard({
    super.key,
    required this.curve,
    required this.now,
    this.focusStart,
    this.focusEnd,
  });

  final EnergyCurveDto curve;

  /// The peak-focus window (start hour, end hour exclusive), when known.
  final int? focusStart;
  final int? focusEnd;

  /// For the weekday in the title and the "now" tick; IST wall clock.
  final DateTime now;

  @override
  State<EnergyCurveCard> createState() => _EnergyCurveCardState();
}

class _EnergyCurveCardState extends State<EnergyCurveCard> {
  /// The hour being read; starts on now, so the readout is never empty.
  late int _hour = widget.now.hour;

  static String _h(int hour) =>
      DateFormat('h a').format(DateTime(2000, 1, 1, hour % 24));

  void _pick(Offset local, double width) {
    final x =
        (local.dx - _ChartPainter.leftInset) /
        (width - _ChartPainter.leftInset);
    setState(() => _hour = (x * 23).round().clamp(0, 23));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = widget.curve;
    final you = theme.colorScheme.primary;
    final typical = theme.colorScheme.onSurface.withValues(alpha: 0.35);
    final best = c.bestStartHour;
    final weekday = DateFormat('EEEE').format(widget.now);
    final h = _hour;
    final learned = c.isLearned;
    final hasFocus = widget.focusStart != null && widget.focusEnd != null;
    final atNow = h == widget.now.hour ? ' (now)' : '';
    return SurfacePanel(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  'Your energy by hour',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                'Best ${_h(best)}–${_h(best + 2)}',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: you,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            learned
                ? 'Your best $weekday hours, learned from what you finish '
                      'and drop. Saarthi plans hard tasks into them.'
                : hasFocus
                // Until the curve is learned, it and the hours the user
                // really finishes in can disagree; say so, it's the finding.
                ? 'Still learning, so Saarthi plans with the typical day. '
                      'You\'ve finished most between '
                      '${_h(widget.focusStart!)} and ${_h(widget.focusEnd!)}: '
                      'expect your curve to move toward it.'
                : 'Still learning: this is the typical day. It shifts as '
                      'you finish or drop tasks.',
            style: mutedStyle(theme, size: 12.5),
          ),
          const SizedBox(height: 16),
          // The reading for the touched hour, in the text ink, never the
          // series colour.
          SizedBox(
            height: 18,
            child: Text(
              learned
                  ? '${_h(h)}$atNow · you ${(c.today[h] * 100).round()}% · '
                        'typical ${(c.typical[h] * 100).round()}%'
                  : '${_h(h)}$atNow · energy ${(c.today[h] * 100).round()}%',
              key: const ValueKey('energy-readout'),
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Semantics(
            label: 'Energy by hour. Best hours ${_h(best)} to ${_h(best + 2)}.',
            child: LayoutBuilder(
              builder: (context, box) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => _pick(d.localPosition, box.maxWidth),
                onHorizontalDragUpdate: (d) =>
                    _pick(d.localPosition, box.maxWidth),
                child: CustomPaint(
                  size: Size(box.maxWidth, 210),
                  painter: _ChartPainter(
                    today: c.today,
                    typical: c.typical,
                    you: you,
                    typicalColor: typical,
                    grid: theme.colorScheme.onSurface.withValues(alpha: 0.08),
                    label: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                    surface: SurfacePanel.fill(theme),
                    showTypical: learned,
                    selected: h,
                    nowHour: widget.now.hour,
                    focusStart: widget.focusStart,
                    focusEnd: widget.focusEnd,
                    textStyle: theme.textTheme.labelSmall!,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              // Two lines only once there are two: until it's learned the
              // user's curve is the typical one, and a second key would name
              // a line that can't be seen.
              if (learned) ...[
                _Key(color: you, label: 'You ($weekday)'),
                _Key(color: typical, label: 'Typical'),
              ] else
                _Key(color: you, label: 'Typical day'),
              if (hasFocus)
                _Key(
                  color: you.withValues(alpha: _ChartPainter.focusAlpha),
                  label:
                      'You finish most, ${_h(widget.focusStart!)}–'
                      '${_h(widget.focusEnd!)}',
                  band: true,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.color, required this.label, this.band = false});
  final Color color;
  final String label;

  /// The swatch is the shaded band itself, scaled down.
  final bool band;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: band ? 10 : 14,
        height: band ? 10 : 3,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      const SizedBox(width: 6),
      Text(label, style: mutedStyle(Theme.of(context), size: 12)),
    ],
  );
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.today,
    required this.typical,
    required this.you,
    required this.typicalColor,
    required this.grid,
    required this.label,
    required this.surface,
    required this.selected,
    required this.nowHour,
    required this.textStyle,
    this.showTypical = true,
    this.focusStart,
    this.focusEnd,
  });

  /// False while the user's curve is still the typical one.
  final bool showTypical;

  /// The shaded peak-focus band's opacity (its legend swatch uses it too).
  static const double focusAlpha = 0.12;

  final int? focusStart;
  final int? focusEnd;

  /// Room for the Low/High labels on the left.
  static const double leftInset = 30;
  static const double _bottomInset = 18;

  final List<double> today;
  final List<double> typical;
  final Color you;
  final Color typicalColor;
  final Color grid;
  final Color label;
  final Color surface;
  final int? selected;
  final int nowHour;
  final TextStyle textStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final plot = Rect.fromLTRB(
      leftInset,
      4,
      size.width,
      size.height - _bottomInset,
    );
    double x(int h) => plot.left + plot.width * h / 23;
    double y(double e) => plot.bottom - plot.height * e.clamp(0.0, 1.0);

    // Recessive grid: low, middle, high.
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final e in [0.0, 0.5, 1.0]) {
      canvas.drawLine(
        Offset(plot.left, y(e)),
        Offset(plot.right, y(e)),
        gridPaint,
      );
    }
    _text(canvas, 'High', Offset(0, y(1) - 6));
    _text(canvas, 'Low', Offset(0, y(0) - 6));
    for (final h in [0, 6, 12, 18, 23]) {
      final t = h == 23
          ? '11p'
          : h == 0
          ? '12a'
          : h == 12
          ? '12p'
          : '${h % 12}${h < 12 ? 'a' : 'p'}';
      final w = _measure(t).width;
      final left = (x(h) - w / 2).clamp(plot.left - 4, size.width - w);
      _text(canvas, t, Offset(left, plot.bottom + 4));
    }

    // The hours the user finishes most in, behind the lines.
    final fs = focusStart, fe = focusEnd;
    if (fs != null && fe != null && fe > fs) {
      canvas.drawRect(
        Rect.fromLTRB(x(fs), plot.top, x(fe.clamp(0, 23)), plot.bottom),
        Paint()..color = you.withValues(alpha: focusAlpha),
      );
    }

    // "Now" tick on the axis.
    final nowX = x(nowHour);
    canvas.drawLine(
      Offset(nowX, plot.bottom),
      Offset(nowX, plot.bottom + 3),
      Paint()
        ..color = label
        ..strokeWidth = 2,
    );

    Path line(List<double> v) {
      final p = Path()..moveTo(x(0), y(v[0]));
      // Straight segments: a smoothed curve invents values between the
      // hourly points.
      for (var h = 1; h < 24; h++) {
        p.lineTo(x(h), y(v[h]));
      }
      return p;
    }

    // Typical first, so the user's line sits on top.
    if (showTypical) {
      canvas.drawPath(
        line(typical),
        Paint()
          ..color = typicalColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
    final youLine = line(today);
    final area = Path.from(youLine)
      ..lineTo(x(23), plot.bottom)
      ..lineTo(x(0), plot.bottom)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [you.withValues(alpha: 0.18), you.withValues(alpha: 0)],
        ).createShader(plot),
    );
    canvas.drawPath(
      youLine,
      Paint()
        ..color = you
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );

    // Crosshair + markers for the touched hour, ringed in the surface colour.
    final s = selected;
    if (s != null) {
      canvas.drawLine(
        Offset(x(s), plot.top),
        Offset(x(s), plot.bottom),
        Paint()
          ..color = label.withValues(alpha: 0.4)
          ..strokeWidth = 1,
      );
      for (final (v, c) in [
        if (showTypical) (typical[s], typicalColor),
        (today[s], you),
      ]) {
        final o = Offset(x(s), y(v));
        canvas.drawCircle(o, 5, Paint()..color = surface);
        canvas.drawCircle(o, 4, Paint()..color = c.withValues(alpha: 1));
      }
    }
  }

  TextPainter _measure(String t) => TextPainter(
    text: TextSpan(
      text: t,
      style: textStyle.copyWith(color: label, fontSize: 11),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  void _text(Canvas canvas, String t, Offset at) =>
      _measure(t).paint(canvas, at);

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.selected != selected ||
      old.you != you ||
      !identical(old.today, today) ||
      old.nowHour != nowHour ||
      old.focusStart != focusStart ||
      old.focusEnd != focusEnd;
}

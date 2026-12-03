import 'dart:async';

import 'package:flutter/material.dart';

import '../../../shared/theme/palette.dart';

/// One thing Enzo says: a short confirmation ("Task completed."), and
/// sometimes a button ("Undo", "Details").
class EnzoLine {
  const EnzoLine(this.text, {this.actionLabel, this.onAction, this.duration});

  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// How long it stays; worked out from the length when null.
  final Duration? duration;
}

/// Home's messages, said by Enzo from his corner instead of a bar at the
/// bottom of the screen. One at a time: a new line replaces the current
/// one, like a snackbar.
class EnzoSays extends ChangeNotifier {
  EnzoLine? _line;
  int _serial = 0;
  Timer? _timer;

  EnzoLine? get line => _line;

  /// Changes with every new line, even one with the same text, so the bubble
  /// can animate in again.
  int get serial => _serial;

  /// Called when a line appears, so Enzo can look up at it and nod.
  VoidCallback? onSpeak;

  /// Called when it goes, so Enzo can look away again.
  VoidCallback? onQuiet;

  void say(
    String text, {
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
  }) {
    _timer?.cancel();
    _line = EnzoLine(
      text,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
    );
    _serial++;
    _timer = Timer(
      duration ?? holdFor(text, hasAction: actionLabel != null),
      dismiss,
    );
    onSpeak?.call();
    notifyListeners();
  }

  void dismiss() {
    _timer?.cancel();
    if (_line == null) return;
    _line = null;
    onQuiet?.call();
    notifyListeners();
  }

  /// Long enough to read: about 3 s plus a little per word, longer when
  /// there's a button to reach for.
  static Duration holdFor(String text, {required bool hasAction}) {
    final words = text.split(RegExp(r'\s+')).length;
    final ms = (2800 + words * 220).clamp(3000, 7000);
    return Duration(milliseconds: hasAction ? ms + 3000 : ms);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// The speech bubble, placed just above Enzo with its tail pointing down at
/// him. It grows out of his corner, and a tap (or its button) closes it.
class EnzoSpeechBubble extends StatelessWidget {
  const EnzoSpeechBubble({super.key, required this.says, this.maxWidth = 320});

  final EnzoSays says;
  final double maxWidth;

  /// How far the tail sits in from the bubble's left edge: over Enzo's head.
  static const tailInset = 30.0;
  static const tailSize = 10.0;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return ListenableBuilder(
      listenable: says,
      builder: (context, _) {
        final line = says.line;
        return AnimatedSwitcher(
          duration: Duration(milliseconds: reduceMotion ? 0 : 260),
          reverseDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
          switchInCurve: Curves.easeOutBack,
          switchOutCurve: Curves.easeIn,
          // Grows out of Enzo, in the bottom-left corner.
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween(begin: 0.6, end: 1.0).animate(animation),
              alignment: Alignment.bottomLeft,
              child: child,
            ),
          ),
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.bottomLeft,
            children: [...previous, ?current],
          ),
          child: line == null
              ? const SizedBox.shrink(key: ValueKey('enzo-quiet'))
              : _Bubble(
                  key: ValueKey('enzo-says-${says.serial}'),
                  line: line,
                  maxWidth: maxWidth,
                  onClose: says.dismiss,
                ),
        );
      },
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    super.key,
    required this.line,
    required this.maxWidth,
    required this.onClose,
  });

  final EnzoLine line;
  final double maxWidth;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final fill = isDark ? Palette.nightSurface : Colors.white;
    final ink = isDark ? Palette.mist : Palette.ink;
    final shadow = BoxShadow(
      color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.12),
      blurRadius: 18,
      offset: const Offset(0, 6),
    );
    return Semantics(
      liveRegion: true,
      container: true,
      label: 'Enzo says: ${line.text}',
      child: GestureDetector(
        key: const ValueKey('enzo-bubble'),
        onTap: onClose,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [shadow],
                ),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    12,
                    line.actionLabel == null ? 16 : 6,
                    12,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: ExcludeSemantics(
                          child: Text(
                            line.text,
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: ink,
                              fontWeight: FontWeight.w500,
                              height: 1.3,
                            ),
                          ),
                        ),
                      ),
                      if (line.actionLabel != null) ...[
                        const SizedBox(width: 4),
                        TextButton(
                          key: const ValueKey('enzo-bubble-action'),
                          onPressed: () {
                            onClose();
                            line.onAction?.call();
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: isDark
                                ? Palette.skyBright
                                : Palette.navy,
                            textStyle: const TextStyle(
                              fontWeight: FontWeight.w700,
                            ),
                            minimumSize: const Size(48, 40),
                          ),
                          child: Text(line.actionLabel!),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              // The tail, pointing down at Enzo.
              Padding(
                padding: const EdgeInsets.only(
                  left: EnzoSpeechBubble.tailInset,
                ),
                child: CustomPaint(
                  size: const Size(
                    EnzoSpeechBubble.tailSize * 2,
                    EnzoSpeechBubble.tailSize,
                  ),
                  painter: _TailPainter(fill),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TailPainter extends CustomPainter {
  const _TailPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // Starts 1 px up, under the bubble, so no seam shows.
    final path = Path()
      ..moveTo(0, -1)
      ..lineTo(size.width, -1)
      ..quadraticBezierTo(size.width * 0.35, size.height * 0.4, 2, size.height)
      ..quadraticBezierTo(size.width * 0.2, size.height * 0.45, 0, -1)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_TailPainter old) => old.color != color;
}

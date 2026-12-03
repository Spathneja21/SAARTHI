import 'dart:async';

import 'package:flutter/material.dart';

import '../../../shared/theme/palette.dart';

/// A button in Enzo's bubble.
class EnzoAction {
  const EnzoAction(this.label, this.onPressed, {this.primary = false});

  final String label;
  final VoidCallback onPressed;

  /// The one to press: filled, rather than a text button.
  final bool primary;
}

/// One thing Enzo says: a short confirmation ("Task completed."), and
/// sometimes a button ("Undo", "Details"), or a few ("No", "Yes").
class EnzoLine {
  const EnzoLine(
    this.text, {
    this.actionLabel,
    this.onAction,
    this.duration,
    this.actions = const [],
  });

  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// How long it stays; worked out from the length when null.
  final Duration? duration;

  /// Buttons on a row of their own under the text, for a question.
  final List<EnzoAction> actions;
}

/// Home's messages, said by Enzo from his corner instead of a bar at the
/// bottom of the screen. One at a time: a new line replaces the current
/// one, like a snackbar.
class EnzoSays extends ChangeNotifier {
  EnzoLine? _line;
  int _serial = 0;
  Timer? _timer;
  bool _held = false;

  /// True while a line from [hold] is showing.
  bool get held => _held && _line != null;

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
    _held = false;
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

  /// A line that stays until something replaces it: what Enzo is hearing
  /// while he's held, or a question waiting on its [actions]. A held line
  /// replacing another held line updates in place, without popping in
  /// again, so a live transcript reads smoothly.
  void hold(String text, {List<EnzoAction> actions = const []}) {
    _timer?.cancel();
    final fresh = !held;
    _held = true;
    _line = EnzoLine(text, actions: actions);
    if (fresh) {
      _serial++;
      onSpeak?.call();
    }
    notifyListeners();
  }

  void dismiss() {
    _timer?.cancel();
    _held = false;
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
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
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
                          if (line.actionLabel != null &&
                              line.actions.isEmpty) ...[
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
                      // A question's answers, on a row of their own.
                      if (line.actions.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final a in line.actions)
                              _ActionButton(
                                key: ValueKey('enzo-action-${a.label}'),
                                action: a,
                                isDark: isDark,
                              ),
                          ],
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

class _ActionButton extends StatelessWidget {
  const _ActionButton({super.key, required this.action, required this.isDark});

  final EnzoAction action;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final accent = isDark ? Palette.skyBright : Palette.navy;
    const minimum = Size(64, 40);
    const text = TextStyle(fontWeight: FontWeight.w700);
    return action.primary
        ? FilledButton(
            onPressed: action.onPressed,
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: isDark ? Palette.ink : Colors.white,
              minimumSize: minimum,
              textStyle: text,
            ),
            child: Text(action.label),
          )
        : TextButton(
            onPressed: action.onPressed,
            style: TextButton.styleFrom(
              foregroundColor: accent,
              minimumSize: minimum,
              textStyle: text,
            ),
            child: Text(action.label),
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

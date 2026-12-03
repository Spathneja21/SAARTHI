import 'package:flutter/material.dart';

import '../../../shared/widgets/typewriter_block.dart';
import '../widgets/enzo_stage.dart';

/// Enzo introduces himself. He is drawn by the flow's [EnzoStage], centred
/// above this text; the page only says the words, starting where he ends.
class IntroPage extends StatefulWidget {
  const IntroPage({super.key, required this.nameListenable, this.onTyped});

  final TextEditingController nameListenable;

  /// Called once the last line has typed out, so the flow can give the
  /// words time to be read before it moves on.
  final VoidCallback? onTyped;

  /// About the pace of someone typing quickly: each character, and a beat
  /// between lines.
  static const perCharacter = Duration(milliseconds: 38);
  static const lineBreakPause = 10;

  @override
  State<IntroPage> createState() => _IntroPageState();
}

class _IntroPageState extends State<IntroPage> {
  // Fixed when the page is built (the name is in by then). A new list on
  // every rebuild would restart the typing.
  late final List<String> _lines = [
    'Hi ${_displayName(widget.nameListenable.text)}!',
    "I'm Enzo.",
    "I'll plan your days around what you can't move. Let's begin.",
  ];

  static String _displayName(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? 'there' : trimmed;
  }

  Duration get _typingTime {
    final chars = _lines.fold<int>(0, (n, l) => n + l.length);
    final steps = chars + (_lines.length - 1) * (1 + IntroPage.lineBreakPause);
    return IntroPage.perCharacter * steps;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final titleStyle = theme.textTheme.displaySmall?.copyWith(
      fontSize: 34,
      fontWeight: FontWeight.w600,
    );
    final nameStyle = titleStyle?.copyWith(color: theme.colorScheme.secondary);
    final bodyStyle = theme.textTheme.bodyLarge?.copyWith(
      fontSize: 18,
      fontWeight: FontWeight.w500,
      height: 1.6,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            24,
            constraints.maxHeight * EnzoStage.textTopFraction,
            24,
            24,
          ),
          child: SizedBox(
            width: double.infinity,
            child: TypewriterBlock(
              lines: _lines,
              lineStyles: [titleStyle, nameStyle, bodyStyle],
              textAlign: TextAlign.center,
              // Starts as Enzo lands in the middle. With Reduce Motion the
              // words are simply there.
              startDelay: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 650),
              duration: reduceMotion ? Duration.zero : _typingTime,
              lineBreakPause: IntroPage.lineBreakPause,
              onCompleted: widget.onTyped,
            ),
          ),
        );
      },
    );
  }
}

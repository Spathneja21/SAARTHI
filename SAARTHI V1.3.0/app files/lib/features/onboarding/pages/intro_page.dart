import 'package:flutter/material.dart';

import '../../../shared/widgets/typewriter_block.dart';
import '../widgets/enzo_stage.dart';

/// Enzo introduces himself. He is drawn by the flow's [EnzoStage], centred
/// above this text; the page only says the words, starting where he ends.
class IntroPage extends StatefulWidget {
  const IntroPage({super.key, required this.nameListenable});

  final TextEditingController nameListenable;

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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
              // Starts as Enzo lands in the middle.
              startDelay: const Duration(milliseconds: 650),
              duration: const Duration(milliseconds: 650),
            ),
          ),
        );
      },
    );
  }
}

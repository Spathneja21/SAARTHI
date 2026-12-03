import 'package:flutter/material.dart';

import '../../../shared/widgets/page_shell.dart';
import '../../../shared/widgets/typewriter_block.dart';
import '../../../shared/theme/shapes.dart';

class NamePage extends StatelessWidget {
  const NamePage({super.key, required this.controller, this.onSubmitted});

  final TextEditingController controller;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleStyle = Theme.of(context).textTheme.displaySmall?.copyWith(
      fontSize: 34,
      fontWeight: FontWeight.w600,
    );
    final subtitleStyle = Theme.of(
      context,
    ).textTheme.titleLarge?.copyWith(fontSize: 22, fontWeight: FontWeight.w600);
    final inputStyle = Theme.of(
      context,
    ).textTheme.bodyLarge?.copyWith(fontSize: 18, fontWeight: FontWeight.w500);

    return PageShell(
      title: 'Hello,',
      titleStyle: titleStyle,
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      titleAlignment: Alignment.center,
      titleTextAlign: TextAlign.center,
      childAlignment: Alignment.center,
      titleWidget: TypewriterBlock(
        lines: const ['HI! There,', 'Tell us your name'],
        lineStyles: [titleStyle, subtitleStyle],
        textAlign: TextAlign.center,
        duration: const Duration(milliseconds: 700),
        cursor: true,
        cursorAfterComplete: true,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const SizedBox(height: 16),
          TextField(
            controller: controller,
            textAlign: TextAlign.center,
            style: inputStyle,
            // "Done", not "next": the name is the only field on the page, so
            // "next" kept focus (and the keyboard) on it while the flow moved
            // on. "Done" lets the keyboard close as the page advances.
            textInputAction: TextInputAction.done,
            textCapitalization: TextCapitalization.words,
            onSubmitted: onSubmitted,
            decoration: InputDecoration(
              hintText: 'Your name',
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 28,
                vertical: 16,
              ),
              border: AppShapes.inputBorder(999, side: BorderSide.none),
              enabledBorder: AppShapes.inputBorder(
                999,
                side: BorderSide(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.05),
                ),
              ),
              focusedBorder: AppShapes.inputBorder(
                999,
                side: BorderSide(color: theme.colorScheme.primary, width: 2),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

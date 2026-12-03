import 'package:flutter/material.dart';

import '../theme/palette.dart';
import '../theme/shapes.dart';
import 'glass_panel.dart' show kPanelRadius;

/// An opaque card: one tone step off the background, a faint edge, no blur
/// and no shadow.
///
/// [GlassPanel] frosts whatever is behind it, and over the pattern background
/// that made every card a slightly different colour and pulled the eye to the
/// streaks instead of the numbers. Screens that are read closely (Insights)
/// and Today sit on this instead; it keeps [kPanelRadius], so both kinds share
/// a grid.
class SurfacePanel extends StatelessWidget {
  const SurfacePanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.borderColor,
  });

  final Widget child;
  final EdgeInsets padding;

  /// Overrides the faint edge, for a card that carries an accent (the session
  /// running now, Needs attention).
  final Color? borderColor;

  /// The card colour for [theme]: white, or the dark surface.
  static Color fill(ThemeData theme) =>
      theme.brightness == Brightness.dark ? Palette.nightSurface : Colors.white;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: AppShapes.decoration(
        radius: kPanelRadius,
        color: fill(theme),
        side: BorderSide(
          color:
              borderColor ??
              theme.colorScheme.onSurface.withValues(
                alpha: theme.brightness == Brightness.dark ? 0.10 : 0.08,
              ),
        ),
      ),
      child: child,
    );
  }
}

/// Secondary text on a [SurfacePanel]: the ink at 68%, which holds 4.5:1 on
/// white and on the dark surface.
TextStyle? mutedStyle(ThemeData theme, {double size = 13}) =>
    theme.textTheme.bodySmall?.copyWith(
      fontSize: size,
      height: 1.4,
      color: theme.colorScheme.onSurface.withValues(alpha: 0.68),
    );

import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme/shapes.dart';

/// Opacity of the frosted panels.
///
/// Raised from the original 0.55. The backdrop behind these panels is not a
/// fixed colour — it used to be animated blue bands, and is now
/// `PatternBackground`'s glow and streaks — and white at 55% over the
/// deepest band settled near `#B6D2F0`.
/// The small muted labels then sat at roughly 2:1 against their own card, under
/// half the 4.5:1 WCAG floor for text this size, and went nearly invisible
/// whenever a dark band drifted under a card. At 0.78 the panels still read as
/// glass while the labels clear the floor against every band the sweep passes
/// through.
///
/// Shared rather than per-page: two screens sitting on the same background must
/// not be able to drift apart, which is exactly how the 2:1 problem arose.
const double kPanelOpacity = 0.78;

/// Corner radius shared by every panel, so stat rows, progress cards and hints
/// all sit on one grid.
const double kPanelRadius = 20.0;

/// The frosted panel every card is built from.
///
/// Extracted because the clip + `BackdropFilter` + translucent
/// `Container` stack was repeated verbatim in each card, which is how the
/// opacity drifted out of step with the background in the first place. One
/// definition means the contrast of every screen moves on a single knob.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    required this.padding,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsets padding;

  /// Overrides the default hairline, for panels that want to carry an accent.
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // The clip and the painted outline must be the same squircle, or the blur
    // shows past the hairline at the corners.
    return ClipRSuperellipse(
      borderRadius: BorderRadius.circular(kPanelRadius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Container(
          width: double.infinity,
          padding: padding,
          decoration: AppShapes.decoration(
            radius: kPanelRadius,
            color: theme.colorScheme.surface.withValues(alpha: kPanelOpacity),
            side: BorderSide(
              color:
                  borderColor ??
                  theme.colorScheme.onSurface.withValues(alpha: 0.12),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

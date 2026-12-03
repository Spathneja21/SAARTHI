import 'package:flutter/material.dart';

/// Saarthi's colours, in one place.
///
/// Based on the "Navy Pier" palette (navy #33548A, sky #789DC9, mist #EAEDF3),
/// with its orange swapped for Enzo's own (#FF8032), so the avatar and the
/// app's one warm accent are the same colour.
///
/// Contrast (WCAG), checked 30 Nov 2026:
/// - ink on mist 12.3:1, ink on white 14.4:1, muted on mist 5.0:1
/// - white on navy 7.6:1 (light-mode buttons)
/// - mist on night 12.5:1, mist on nightSurface 10.6:1
/// - night on sky 5.2:1 (dark-mode buttons; white on sky is only 2.8:1)
/// - night on Enzo orange 5.9:1 (white on it is only 2.5:1)
/// - night on skyBright 8.0:1 (the week strip's selected day in dark mode)
abstract final class Palette {
  // ── The four from the palette ────────────────────────────────────────────
  static const navy = Color(0xFF33548A);
  static const sky = Color(0xFF789DC9);
  static const mist = Color(0xFFEAEDF3);

  /// Enzo's head. The app's only warm colour: "now", and the plan button.
  static const enzo = Color(0xFFFF8032);

  // ── Derived ──────────────────────────────────────────────────────────────
  /// Sky, lighter and a touch more saturated: the selected day in the dark
  /// week strip, where plain sky read dull against the night (1 Dec, Shabd).
  static const skyBright = Color(0xFF9DC1F2);

  /// The warm white inside Enzo's orange (the theme toggle's sun, the
  /// re-plan button's icon).
  static const cream = Color(0xFFFFECCF);

  /// Text in light mode: a deep navy, not black, so it stays in the family.
  static const ink = Color(0xFF1F2A3F);
  static const inkMuted = Color(0xFF55657F);

  /// Dark mode's background: the palette card's own backdrop.
  static const night = Color(0xFF232836);
  static const nightSurface = Color(0xFF2D3445);
  static const mistMuted = Color(0xFFA3AEC2);

  static const errorLight = Color(0xFFD64545);
  static const errorDark = Color(0xFFFF7B72);

  /// The moving background bands, palest first.
  static const bandsLight = [
    Color(0xFFEAEDF3),
    Color(0xFFDCE3EE),
    Color(0xFFC9D5E6),
    Color(0xFFB3C5DD),
    Color(0xFF97B1D3),
    Color(0xFF789DC9),
  ];

  /// Night to navy, so cards and text sit on a dark, quiet field.
  static const bandsDark = [
    Color(0xFF232836),
    Color(0xFF262D3E),
    Color(0xFF293347),
    Color(0xFF2C3A54),
    Color(0xFF2F4565),
    Color(0xFF33548A),
  ];
}

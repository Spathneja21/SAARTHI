import 'package:flutter/material.dart';

import 'palette.dart';

/// The "happening right now" accent.
///
/// Shared rather than written twice, because two things are deliberately the
/// same colour: the line marking the current minute on the timeline, and the
/// "Plan my day" button that sits over it. Duplicating the literal in both
/// files is how they would quietly drift apart the next time either is
/// adjusted.
///
/// It is intentionally the one warm colour in an otherwise navy and blue app,
/// so it reads as "now" against everything else on the screen. It is Enzo's
/// orange, so the avatar and "now" are the same colour.
const Color kNowAccent = Palette.enzo;

/// Text and glyphs on [kNowAccent]: white on it is too faint (2.5:1).
const Color kOnNowAccent = Palette.night;

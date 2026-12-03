import 'package:flutter/material.dart';

import '../../core/api/dto/task_dto.dart';
import 'palette.dart';

/// Colours for task categories: the rail beside a session, chips, charts,
/// and (since 3 Dec 2026) the session cards themselves, filled solid.
///
/// The light set is deep enough for white text (WCAG AA, 4.5:1 or more on
/// every one); the dark set is light enough for ink text (5.5:1 or more).
/// See [onFill].
///
/// Fixed commitments keep the brand navy, so Deep work is teal rather than
/// navy: a planned session must never look like a class that can't move.
/// No orange: that is Enzo's, and "now".
abstract final class CategoryPalette {
  // Retuned 30 Nov 2026 for the navy palette. 3 Dec: Deep work navy → teal,
  // and the ochre deepened (it gave white text only 3.8:1), for solid cards.
  static const Map<TaskCategory, Color> _light = {
    TaskCategory.deepWork: Color(0xFF1D6F80), // teal
    TaskCategory.learning: Color(0xFF6B5FB5), // violet
    TaskCategory.meeting: Color(0xFF8A6416), // ochre
    TaskCategory.personal: Color(0xFF2F7D5B), // sage
    TaskCategory.health: Color(0xFFB8465F), // rose
    TaskCategory.admin: Color(0xFF6B7488), // slate
  };

  /// Lighter variants, so they keep their punch on the dark background.
  static const Map<TaskCategory, Color> _dark = {
    TaskCategory.deepWork: Color(0xFF5FB3C4), // teal
    TaskCategory.learning: Color(0xFFA197E3),
    TaskCategory.meeting: Color(0xFFDDB25A),
    TaskCategory.personal: Color(0xFF6CC29A),
    TaskCategory.health: Color(0xFFE58399),
    TaskCategory.admin: Color(0xFFA3ACBD),
  };

  static Color of(BuildContext context, TaskCategory category) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final map = isDark ? _dark : _light;
    return map[category] ?? Theme.of(context).colorScheme.primary;
  }

  /// Text on a category-coloured fill: white on the deep light-mode set, ink
  /// on the light dark-mode set.
  static Color onFill(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? Palette.ink
      : Colors.white;

  /// A small glyph per category, for compact blocks where the label is elided.
  static IconData iconOf(TaskCategory category) {
    switch (category) {
      case TaskCategory.deepWork:
        return Icons.center_focus_strong_outlined;
      case TaskCategory.learning:
        return Icons.school_outlined;
      case TaskCategory.meeting:
        return Icons.groups_outlined;
      case TaskCategory.personal:
        return Icons.person_outline;
      case TaskCategory.health:
        return Icons.favorite_outline;
      case TaskCategory.admin:
        return Icons.inbox_outlined;
    }
  }
}

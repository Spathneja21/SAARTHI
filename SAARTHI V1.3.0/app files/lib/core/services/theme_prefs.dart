import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Light or dark, remembered on this device. Dark is the default (Shabd,
/// 4 Dec); the toggle on Home switches it, and the choice is kept for the
/// next launch.
abstract final class ThemePrefs {
  static const _key = 'theme_mode_v1';

  /// The saved choice, or dark when there's none.
  static Future<ThemeMode> load() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_key) == 'light' ? ThemeMode.light : ThemeMode.dark;
  }

  /// Saves [mode] whenever it changes from here on.
  static void keep(ValueNotifier<ThemeMode> mode) {
    mode.addListener(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        mode.value == ThemeMode.light ? 'light' : 'dark',
      );
    });
  }
}

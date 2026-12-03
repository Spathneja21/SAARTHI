import 'package:flutter/material.dart';

/// Saarthi's type (chosen 30 Nov 2026; text face changed 1 Dec).
///
/// - **Text:** Geist, bundled (assets/fonts, SIL OFL), for every working
///   role: body, labels, buttons, times. It was the platform's own face
///   (San Francisco on iOS), but San Francisco can't ship on Android, and
///   Roboto there made the two phones look like different apps (Shabd, 1 Dec,
///   seeing Android for the first time). Geist is close to San Francisco in
///   shape and spacing, so the iPhone barely changes. Text roles carry no
///   extra letter-spacing: Material's +0.1 to +0.5 made labels look loose.
/// - **Display:** Bricolage Grotesque, bundled (assets/fonts, SIL OFL), for
///   the few moments that carry the voice: the greeting, page titles, session
///   titles on the timeline, the clock and a screen's lead figure. Its ink
///   traps and slightly hand-drawn forms are the app's warmth, the type
///   equivalent of Enzo.
///
/// Inter (everywhere, often at 800) and Space Grotesk (the clock) are gone:
/// Inter is the default face of generated interfaces, and three faces had no
/// clear jobs.
///
/// Weights: text at 400, emphasis at 500–600, display at 600. Nothing at 800
/// or 900, except the SAARTHI wordmark ([wordmark]). Sizes come from
/// [AppSize].
abstract final class AppType {
  static const String display = 'Bricolage Grotesque';
  static const String text = 'Geist';

  /// The theme's text styles: Geist, with the display roles (`display*`,
  /// `headline*`) in the display face.
  static TextTheme textTheme(TextTheme base) => _textOf(base).copyWith(
    displayLarge: _displayOf(base.displayLarge),
    displayMedium: _displayOf(base.displayMedium),
    displaySmall: _displayOf(base.displaySmall),
    headlineLarge: _displayOf(base.headlineLarge),
    headlineMedium: _displayOf(base.headlineMedium),
    headlineSmall: _displayOf(base.headlineSmall),
  );

  static TextTheme _textOf(TextTheme t) => TextTheme(
    displayLarge: t.displayLarge,
    displayMedium: t.displayMedium,
    displaySmall: t.displaySmall,
    headlineLarge: t.headlineLarge,
    headlineMedium: t.headlineMedium,
    headlineSmall: t.headlineSmall,
    titleLarge: _plain(t.titleLarge),
    titleMedium: _plain(t.titleMedium),
    titleSmall: _plain(t.titleSmall),
    bodyLarge: _plain(t.bodyLarge),
    bodyMedium: _plain(t.bodyMedium),
    bodySmall: _plain(t.bodySmall),
    labelLarge: _plain(t.labelLarge),
    labelMedium: _plain(t.labelMedium),
    labelSmall: _plain(t.labelSmall),
  );

  static TextStyle? _plain(TextStyle? s) =>
      s?.copyWith(fontFamily: text, letterSpacing: 0);

  static TextStyle? _displayOf(TextStyle? s) => s?.copyWith(
    fontFamily: display,
    fontWeight: FontWeight.w600,
    letterSpacing: _tracking(s.fontSize ?? 24),
  );

  /// Tighter as the size grows: -1% of the size at 17, -2.5% from 34.
  static double _tracking(double size) =>
      -size *
      (size >= 34
          ? 0.025
          : size >= 22
          ? 0.02
          : 0.01);

  /// The app bar's title: the Home greeting.
  static TextStyle greeting(Color color) =>
      hero(size: AppSize.title, color: color);

  /// A display moment: a greeting, a page title, a lead figure.
  static TextStyle hero({
    required double size,
    Color? color,
    FontWeight weight = FontWeight.w600,
    List<FontFeature>? features,
  }) => TextStyle(
    fontFamily: display,
    fontSize: size,
    fontWeight: weight,
    letterSpacing: _tracking(size),
    color: color,
    fontFeatures: features,
  );

  /// A session's title on the timeline.
  static TextStyle cardTitle({
    required double size,
    required Color color,
    double height = 1.12,
  }) => TextStyle(
    fontFamily: display,
    fontSize: size,
    fontWeight: FontWeight.w600,
    height: height,
    letterSpacing: _tracking(size),
    color: color,
  );

  /// The SAARTHI wordmark (Shabd, 4 Dec): the display face at its heaviest,
  /// 800, set tight. The one place 800 is used: a name, not a heading.
  static TextStyle wordmark({required double size, Color? color}) => TextStyle(
    fontFamily: display,
    fontSize: size,
    fontWeight: FontWeight.w800,
    letterSpacing: -size * 0.03,
    color: color,
  );

  /// The big clock on Today: the display face, with steady digits.
  static TextStyle clock({
    required double size,
    required Color color,
    double? height,
  }) => hero(
    size: size,
    color: color,
    features: const [FontFeature.tabularFigures()],
  ).copyWith(height: height);
}

/// The type scale. Few sizes, clearly apart (iOS's own steps); a size not
/// here needs a reason.
abstract final class AppSize {
  /// Axis ticks, pills, the smallest metadata. The floor: nothing smaller.
  static const double caption = 11;

  /// Metadata, secondary lines.
  static const double footnote = 13;

  /// Running text and rows.
  static const double body = 15;

  /// Card and section titles.
  static const double headline = 17;

  /// Page titles, the greeting.
  static const double title = 22;

  /// A screen's lead figure.
  static const double large = 34;
}

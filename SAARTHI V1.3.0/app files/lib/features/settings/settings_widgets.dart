import 'package:flutter/material.dart';

import '../../shared/theme/shapes.dart';
import '../../shared/theme/typography.dart';
import '../../shared/widgets/glass_panel.dart' show kPanelRadius;
import '../../shared/widgets/surface_panel.dart';

/// The building blocks of the Settings pages: rows grouped into cards, each
/// card with a short heading above it and, when a row needs explaining, a
/// note below it. The cards are [SurfacePanel]'s fill, edge and corner, so
/// Settings sits on the same grid as Today and Insights.

/// How far the cards sit in from the screen's edges.
const double kSettingsInset = 16;

/// A page of settings: a scrolling column of [SettingsSection]s.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          kSettingsInset,
          4,
          kSettingsInset,
          32 + MediaQuery.paddingOf(context).bottom,
        ),
        children: children,
      ),
    );
  }
}

/// One card of rows, with an optional heading above and a note below.
/// Rows are split by hairlines that start where the text does.
class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    this.title,
    this.footer,
    this.dividerIndent = 60,
    required this.children,
  });

  final String? title;
  final String? footer;

  /// Where the hairlines between rows start: after the icon tile (60), or
  /// at the text (16) in a section of plain switches.
  final double dividerIndent;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final edge = theme.colorScheme.onSurface.withValues(
      alpha: theme.brightness == Brightness.dark ? 0.10 : 0.08,
    );
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        rows.add(
          Divider(height: 1, thickness: 1, indent: dividerIndent, color: edge),
        );
      }
      rows.add(children[i]);
    }
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Semantics(
                header: true,
                child: Text(title!, style: sectionTitleStyle(theme)),
              ),
            ),
          Material(
            color: SurfacePanel.fill(theme),
            shape: AppShapes.squircle(
              kPanelRadius,
              side: BorderSide(color: edge),
            ),
            clipBehavior: Clip.antiAlias,
            // Rows fill the card edge to edge, so their ink is square and the
            // card's corner clips it.
            child: ListTileTheme.merge(
              shape: const RoundedRectangleBorder(),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              minVerticalPadding: 12,
              horizontalTitleGap: 14,
              titleTextStyle: theme.textTheme.bodyLarge?.copyWith(
                fontSize: AppSize.body,
                fontWeight: FontWeight.w500,
                color: theme.colorScheme.onSurface,
              ),
              subtitleTextStyle: mutedStyle(theme, size: AppSize.footnote),
              child: Column(children: rows),
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Text(
                footer!,
                style: mutedStyle(theme, size: AppSize.footnote),
              ),
            ),
        ],
      ),
    );
  }

  /// A section's heading: sentence case at the footnote size, like the rest
  /// of the app's labels (no letter-spaced capitals).
  static TextStyle? sectionTitleStyle(ThemeData theme) =>
      theme.textTheme.labelLarge?.copyWith(
        fontSize: AppSize.footnote,
        fontWeight: FontWeight.w600,
        color: theme.colorScheme.onSurface.withValues(alpha: 0.68),
      );
}

/// A row's icon, in a small tinted tile so the rows line up and scan.
class SettingsIcon extends StatelessWidget {
  const SettingsIcon(this.icon, {super.key, this.color});

  final IconData icon;

  /// Defaults to the theme's primary; the error colour for sign out.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? Theme.of(context).colorScheme.primary;
    return Container(
      width: 30,
      height: 30,
      decoration: AppShapes.decoration(
        radius: 9,
        color: tint.withValues(alpha: 0.12),
      ),
      child: Icon(icon, size: 18, color: tint),
    );
  }
}

/// A row that opens something: icon, title, a line of detail, a chevron.
class SettingsTile extends StatelessWidget {
  const SettingsTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.chevron = true,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool chevron;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      enabled: enabled,
      leading: SettingsIcon(icon),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing:
          trailing ??
          (chevron && onTap != null
              ? Icon(
                  Icons.chevron_right,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.35),
                )
              : null),
      onTap: onTap,
    );
  }
}

/// A switch row. [icon] is optional: inside a section whose heading already
/// says what the rows are about, plain switches read more calmly.
class SettingsSwitchTile extends StatelessWidget {
  const SettingsSwitchTile({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData? icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      secondary: icon == null ? null : SettingsIcon(icon!),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      value: value,
      onChanged: onChanged,
    );
  }
}

/// The sign-out button: a card of its own at the bottom, in the error colour,
/// centred, so it can't be mistaken for a setting.
class SettingsDangerButton extends StatelessWidget {
  const SettingsDangerButton({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SettingsSection(
      children: [
        ListTile(
          title: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: theme.colorScheme.error,
              fontWeight: FontWeight.w600,
            ),
          ),
          onTap: onTap,
        ),
      ],
    );
  }
}

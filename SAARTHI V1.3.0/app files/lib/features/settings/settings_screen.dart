import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/calendar/calendar_source.dart';
import '../../core/calendar/calendar_sync_store.dart';
import '../../core/data/stores/commitment_store.dart';
import '../../core/notifications/notification_prefs.dart';
import '../../shared/theme/typography.dart';
import '../../shared/widgets/surface_panel.dart';
import 'reminder_settings_screen.dart';
import 'settings_widgets.dart';

/// Account and app settings, as an overview: who's signed in, then what the
/// planner works around, reminders, help, and the app's version. Each row
/// opens its own page; sign out sits apart at the bottom.
///
/// [email] and the callbacks are passed in rather than read from Firebase
/// here, so the screen can be tested without it.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.email,
    required this.onSignOut,
    this.onEditFixedSchedule,
    this.onEditSleep,
    this.onOpenCalendar,
  });

  final String? email;
  final VoidCallback onSignOut;

  /// Opens the weekly classes/work editor. Lived in the Home app bar before
  /// the notification bell took its place.
  final VoidCallback? onEditFixedSchedule;

  /// Opens "When do you usually sleep?". The planner keeps that time free.
  final VoidCallback? onEditSleep;

  /// Opens the Google Calendar page. The tile reads `CalendarSyncStore`.
  final VoidCallback? onOpenCalendar;

  @override
  Widget build(BuildContext context) {
    final planning = [
      if (onEditFixedSchedule != null)
        SettingsTile(
          icon: Icons.edit_calendar_outlined,
          title: 'Fixed weekly schedule',
          subtitle: 'Classes, work and anything else that never moves',
          onTap: onEditFixedSchedule,
        ),
      if (onEditSleep != null) _SleepTile(onTap: onEditSleep!),
      if (onOpenCalendar != null) _CalendarTile(onTap: onOpenCalendar!),
    ];
    return SettingsPage(
      title: 'Settings',
      children: [
        _AccountCard(email: email),
        if (planning.isNotEmpty)
          SettingsSection(
            title: 'Planning',
            footer: 'Saarthi keeps these times free when it plans your day.',
            children: planning,
          ),
        const SettingsSection(
          title: 'Notifications',
          children: [_RemindersTile()],
        ),
        const SettingsSection(title: 'Help', children: [_SupportTile()]),
        const SettingsSection(title: 'About', children: [_VersionTile()]),
        const SizedBox(height: 8),
        SettingsDangerButton(label: 'Sign out', onTap: onSignOut),
      ],
    );
  }
}

/// Where testers write for help. Also named in the privacy policy and terms.
const supportEmail = 'saarthi.team01@gmail.com';

/// Who's signed in: the email's first letter in a circle, then the address.
class _AccountCard extends StatelessWidget {
  const _AccountCard({required this.email});

  final String? email;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final address = email ?? 'Unknown';
    final initial = email == null || email!.isEmpty
        ? '?'
        : email!.characters.first.toUpperCase();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: SurfacePanel(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: theme.colorScheme.primary,
              foregroundColor: theme.colorScheme.onPrimary,
              child: Text(initial, style: AppType.hero(size: AppSize.title)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Signed in as', style: mutedStyle(theme)),
                  const SizedBox(height: 2),
                  Text(
                    address,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontSize: AppSize.headline,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens the Reminders page, with how many kinds of reminder are on.
class _RemindersTile extends StatelessWidget {
  const _RemindersTile();

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<NotificationPrefsStore>().prefs;
    return SettingsTile(
      icon: Icons.notifications_outlined,
      title: 'Reminders',
      subtitle: ReminderSettingsScreen.summary(prefs),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const ReminderSettingsScreen()),
      ),
    );
  }
}

/// "Contact support": opens the email app with the address filled in. Where
/// there is no email app (a Simulator, some phones), the address is copied so
/// it can be pasted anywhere.
class _SupportTile extends StatelessWidget {
  const _SupportTile();

  Future<void> _contact(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final mail = Uri(
      scheme: 'mailto',
      path: supportEmail,
      query: 'subject=${Uri.encodeComponent('Saarthi support')}',
    );
    var opened = false;
    try {
      opened = await launchUrl(mail);
    } catch (_) {}
    if (opened) return;
    await Clipboard.setData(const ClipboardData(text: supportEmail));
    messenger.showSnackBar(
      const SnackBar(content: Text('No email app found. Address copied.')),
    );
  }

  @override
  Widget build(BuildContext context) => SettingsTile(
    icon: Icons.mail_outline,
    title: 'Contact support',
    subtitle: supportEmail,
    onTap: () => _contact(context),
  );
}

/// The app's version and build, read from the platform. Left blank where
/// that isn't available (tests).
class _VersionTile extends StatefulWidget {
  const _VersionTile();

  @override
  State<_VersionTile> createState() => _VersionTileState();
}

class _VersionTileState extends State<_VersionTile> {
  String? _version;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() => _version = '${info.version} (${info.buildNumber})');
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SettingsTile(
      icon: Icons.info_outline,
      title: 'Version',
      trailing: Text(
        _version ?? '',
        style: mutedStyle(theme, size: AppSize.body),
      ),
    );
  }
}

class _CalendarTile extends StatelessWidget {
  const _CalendarTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<CalendarSyncStore>();
    final String subtitle;
    if (!store.paired) {
      subtitle = 'Off: connect it to plan around your events';
    } else if (store.access == CalendarAccess.denied) {
      subtitle = 'Calendar access is off in Settings';
    } else {
      final n = store.calendarIds.length;
      subtitle = 'On: planning around $n calendar${n == 1 ? '' : 's'}';
    }
    return SettingsTile(
      icon: Icons.event_outlined,
      title: 'Google Calendar',
      subtitle: subtitle,
      onTap: onTap,
    );
  }
}

class _SleepTile extends StatelessWidget {
  const _SleepTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final sleep = context.watch<CommitmentStore>().sleep;
    String fmt(int m) =>
        TimeOfDay(hour: m ~/ 60, minute: m % 60).format(context);
    final subtitle = sleep == null
        ? 'Not set: Saarthi may plan late at night'
        : '${fmt(sleep.bedMinute)} to ${fmt(sleep.wakeMinute)}'
              '${sleep.hasWeekend ? ', later on weekends' : ''}';
    return SettingsTile(
      icon: Icons.bedtime_outlined,
      title: 'Sleep',
      subtitle: subtitle,
      onTap: onTap,
    );
  }
}

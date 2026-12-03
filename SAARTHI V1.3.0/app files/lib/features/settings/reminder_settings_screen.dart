import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api/backend_time.dart';
import '../../core/notifications/notification_planner.dart';
import '../../core/notifications/notification_prefs.dart';
import '../../core/notifications/notification_service.dart';
import '../../shared/widgets/surface_panel.dart';
import 'settings_widgets.dart';

/// Settings → Reminders: what Saarthi reminds you about and when. Grouped by
/// what a reminder is about: sessions, deadlines, and the day's rhythm.
class ReminderSettingsScreen extends StatelessWidget {
  const ReminderSettingsScreen({super.key});

  static String _leadLabel(int minutes) =>
      minutes == 0 ? 'At start' : '$minutes min';

  /// "6 of 8 on", for the row in Settings that opens this page.
  static String summary(NotificationPrefs p) {
    final on = [
      p.sessionStart,
      p.checkIn,
      p.missedStart,
      p.deadlines,
      p.morningBriefing,
      p.eveningWrapUp,
      p.weeklyRecap,
      p.comeBack,
    ];
    final n = on.where((v) => v).length;
    if (n == 0) return 'All off';
    if (n == on.length) return 'All on';
    return '$n of ${on.length} on';
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<NotificationPrefsStore>();
    final prefs = store.prefs;
    void set(NotificationPrefs next) => store.update(next);
    final theme = Theme.of(context);

    return SettingsPage(
      title: 'Reminders',
      children: [
        // First, so it stays in view: it is how people check reminders work.
        const SettingsSection(
          footer: 'Sends one now, so you can see what a reminder looks like.',
          children: [_TestNotificationTile()],
        ),
        SettingsSection(
          title: 'Sessions',
          dividerIndent: 16,
          children: [
            Column(
              children: [
                SettingsSwitchTile(
                  title: 'Before each session',
                  subtitle: 'A heads-up so you can wrap up and switch',
                  value: prefs.sessionStart,
                  onChanged: (v) => set(prefs.copyWith(sessionStart: v)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<int>(
                      segments: [
                        for (final m in NotificationPrefs.leadChoices)
                          ButtonSegment(value: m, label: Text(_leadLabel(m))),
                      ],
                      selected: {prefs.leadMinutes},
                      showSelectedIcon: false,
                      onSelectionChanged: prefs.sessionStart
                          ? (v) => set(prefs.copyWith(leadMinutes: v.first))
                          : null,
                    ),
                  ),
                ),
              ],
            ),
            SettingsSwitchTile(
              title: 'Check in when a session ends',
              subtitle: 'Mark it done, or get 30 more minutes and a re-plan',
              value: prefs.checkIn,
              onChanged: (v) => set(prefs.copyWith(checkIn: v)),
            ),
            SettingsSwitchTile(
              title: "If I haven't started",
              subtitle: 'A nudge 15 minutes into a session',
              value: prefs.missedStart,
              onChanged: (v) => set(prefs.copyWith(missedStart: v)),
            ),
            ListTile(
              title: const Text('Snooze for'),
              subtitle: const Text('When you tap Snooze on a reminder'),
              trailing: DropdownButton<int>(
                key: const ValueKey('snooze-minutes'),
                value: prefs.snoozeMinutes,
                underline: const SizedBox.shrink(),
                borderRadius: BorderRadius.circular(14),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.primary,
                ),
                items: [
                  for (final m in NotificationPrefs.snoozeChoices)
                    DropdownMenuItem(value: m, child: Text('$m min')),
                ],
                onChanged: (v) {
                  if (v != null) set(prefs.copyWith(snoozeMinutes: v));
                },
              ),
            ),
          ],
        ),
        SettingsSection(
          title: 'Deadlines',
          dividerIndent: 16,
          footer:
              'Deadline reminders that fall in quiet hours wait until they '
              'end. Session reminders still come, since you planned them.',
          children: [
            SettingsSwitchTile(
              title: 'Deadline warnings',
              subtitle: '1 day, 3 hours and 1 hour before, and if one passes',
              value: prefs.deadlines,
              onChanged: (v) => set(prefs.copyWith(deadlines: v)),
            ),
            ListTile(
              key: const ValueKey('quiet-hours'),
              title: const Text('Quiet hours'),
              subtitle: const Text('No deadline reminders during these hours'),
              trailing: _Value(
                prefs.quietStart == prefs.quietEnd
                    ? 'Off'
                    : '${_hour(prefs.quietStart)} – ${_hour(prefs.quietEnd)}',
              ),
              onTap: () => _pickQuietHours(context, prefs, set),
            ),
          ],
        ),
        SettingsSection(
          title: 'Daily rhythm',
          dividerIndent: 16,
          children: [
            _TimedSwitch(
              title: 'Morning briefing',
              subtitle: "What's on today, on days with a plan",
              value: prefs.morningBriefing,
              minutes: prefs.briefingMinutes,
              onChanged: (v) => set(prefs.copyWith(morningBriefing: v)),
              onTime: (m) => set(prefs.copyWith(briefingMinutes: m)),
            ),
            _TimedSwitch(
              title: 'Evening wrap-up',
              subtitle: 'Tick off the day and peek at tomorrow',
              value: prefs.eveningWrapUp,
              minutes: prefs.wrapUpMinutes,
              onChanged: (v) => set(prefs.copyWith(eveningWrapUp: v)),
              onTime: (m) => set(prefs.copyWith(wrapUpMinutes: m)),
            ),
            SettingsSwitchTile(
              title: 'Weekly recap',
              subtitle: 'Sunday evening: what you finished, and when',
              value: prefs.weeklyRecap,
              onChanged: (v) => set(prefs.copyWith(weeklyRecap: v)),
            ),
            SettingsSwitchTile(
              title: "If I haven't opened Saarthi",
              subtitle: 'One nudge after two quiet days',
              value: prefs.comeBack,
              onChanged: (v) => set(prefs.copyWith(comeBack: v)),
            ),
          ],
        ),
      ],
    );
  }

  static String _hour(int h) => formatClock(h * 60);

  Future<void> _pickQuietHours(
    BuildContext context,
    NotificationPrefs prefs,
    void Function(NotificationPrefs) set,
  ) async {
    final from = await showTimePicker(
      context: context,
      helpText: 'QUIET FROM',
      initialTime: TimeOfDay(hour: prefs.quietStart, minute: 0),
    );
    if (from == null || !context.mounted) return;
    final to = await showTimePicker(
      context: context,
      helpText: 'QUIET UNTIL',
      initialTime: TimeOfDay(hour: prefs.quietEnd, minute: 0),
    );
    if (to == null) return;
    // Whole hours: reminders move to the top of the hour the window ends.
    set(prefs.copyWith(quietStart: from.hour, quietEnd: to.hour));
  }
}

/// "8:00 AM" from minutes after midnight.
String formatClock(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12:${m.toString().padLeft(2, '0')} ${h < 12 ? 'AM' : 'PM'}';
}

/// A row's current value on the right, in the primary colour so it reads as
/// something to tap.
class _Value extends StatelessWidget {
  const _Value(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.bodyMedium?.copyWith(
        fontWeight: FontWeight.w600,
        color: theme.colorScheme.primary,
      ),
    );
  }
}

/// A switch with a time of day. While it's on, a second line under it shows
/// the time, and tapping that line changes it.
class _TimedSwitch extends StatelessWidget {
  const _TimedSwitch({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.minutes,
    required this.onChanged,
    required this.onTime,
  });

  final String title;
  final String subtitle;
  final bool value;
  final int minutes;
  final ValueChanged<bool> onChanged;
  final ValueChanged<int> onTime;

  Future<void> _pick(BuildContext context) async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
    );
    if (t != null) onTime(t.hour * 60 + t.minute);
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Column(
      children: [
        SettingsSwitchTile(
          title: title,
          subtitle: subtitle,
          value: value,
          onChanged: onChanged,
        ),
        AnimatedSize(
          duration: Duration(milliseconds: reduceMotion ? 0 : 200),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: value
              ? InkWell(
                  key: ValueKey('$title-time'),
                  onTap: () => _pick(context),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                    child: Row(
                      children: [
                        Text('Time', style: mutedStyle(Theme.of(context))),
                        const Spacer(),
                        _Value(formatClock(minutes)),
                      ],
                    ),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// Sends a reminder now, so the user can see what one looks like, and shows
/// how many are lined up. Asking for permission here is harmless: iOS only
/// prompts the first time, and otherwise just reports what was decided.
class _TestNotificationTile extends StatefulWidget {
  const _TestNotificationTile();

  @override
  State<_TestNotificationTile> createState() => _TestNotificationTileState();
}

class _TestNotificationTileState extends State<_TestNotificationTile> {
  int? _pending;
  Timer? _recount;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Re-count whenever the preferences change. The sync replans after a short
    // pause, so count again once it has had time to finish.
    context.watch<NotificationPrefsStore>();
    _count();
    _recount?.cancel();
    _recount = Timer(const Duration(seconds: 3), _count);
  }

  @override
  void dispose() {
    _recount?.cancel();
    super.dispose();
  }

  Future<void> _count() async {
    final n = await context.read<NotificationService>().pendingCount();
    if (mounted) setState(() => _pending = n);
  }

  Future<void> _sendTest() async {
    final service = context.read<NotificationService>();
    final messenger = ScaffoldMessenger.of(context);
    if (!await service.requestPermission()) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Notifications are off. Allow them in iOS Settings.'),
        ),
      );
      return;
    }
    await service.showNow(
      PlannedNotification(
        id: notificationId(NotificationKind.test, ''),
        when: istNow(),
        kind: NotificationKind.test,
        title: 'Saarthi reminders are on',
        body: 'This is how a reminder will look.',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pending = _pending;
    return SettingsTile(
      icon: Icons.notifications_active_outlined,
      title: 'Send a test notification',
      subtitle: pending == null
          ? ' '
          : pending == 1
          ? '1 reminder lined up'
          : '$pending reminders lined up',
      chevron: false,
      onTap: _sendTest,
    );
  }
}

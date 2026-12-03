import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/calendar/calendar_source.dart';
import '../../core/calendar/calendar_sync_store.dart';
import 'settings_widgets.dart';

/// Settings → Google Calendar: connect the phone's calendar, pick which
/// calendars count, sync now, or disconnect.
class CalendarSettingsScreen extends StatefulWidget {
  const CalendarSettingsScreen({super.key});

  @override
  State<CalendarSettingsScreen> createState() => _CalendarSettingsScreenState();
}

class _CalendarSettingsScreenState extends State<CalendarSettingsScreen> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<CalendarSyncStore>().refreshCalendars();
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connect(CalendarSyncStore store) => _run(() async {
    final access = await store.pair();
    if (!mounted || access == CalendarAccess.granted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Calendar access is off. You can turn it on in Settings.',
        ),
      ),
    );
  });

  Future<void> _disconnect(CalendarSyncStore store) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Stop using your calendar?'),
        content: const Text(
          'Saarthi will stop planning around your calendar events and '
          'delete the event times it saved. Your calendar stays as it is.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep it'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Stop using it'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await _run(() async {
      final ok = await store.unpair();
      if (!mounted || ok) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            store.error ?? "Couldn't remove every event time. Try again.",
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<CalendarSyncStore>();
    final denied = store.access == CalendarAccess.denied;
    if (store.paired && !denied) {
      return SettingsPage(
        title: 'Google Calendar',
        children: _paired(context, store),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Google Calendar')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [..._intro(context, store, denied)],
      ),
    );
  }

  List<Widget> _intro(
    BuildContext context,
    CalendarSyncStore store,
    bool denied,
  ) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.7);
    Widget point(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 22, color: theme.colorScheme.primary),
          const SizedBox(width: 14),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
    final isIos = defaultTargetPlatform == TargetPlatform.iOS;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              denied
                  ? "Saarthi can't see your calendar"
                  : 'Plan around your calendar',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              denied
                  ? 'Calendar access is turned off for Saarthi. Turn it on '
                        'in Settings, then come back here.'
                  : 'Your Google Calendar events show up on your timeline, '
                        'and Saarthi plans your tasks around them.',
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
            const SizedBox(height: 24),
            point(
              Icons.visibility_outlined,
              'Saarthi only reads your calendar. It never adds, changes or '
              'deletes events.',
            ),
            point(
              Icons.lock_outline,
              'Only event times are saved to your Saarthi account, so the '
              'planner can see them. Titles, places and guests stay on this '
              'phone.',
            ),
            point(
              Icons.tune,
              'You choose which calendars count. Holidays and birthdays are '
              'left out, and so are all-day events.',
            ),
            if (isIos)
              point(
                Icons.info_outline,
                'On iPhone, Google Calendar has to be added to the Calendar '
                'app first: Settings → Apps → Calendar → Calendar Accounts → '
                'Add Account → Google.',
              ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: _busy
                  ? const Center(child: CircularProgressIndicator())
                  : ElevatedButton(
                      onPressed: denied
                          ? store.source.openSettings
                          : () => _connect(store),
                      child: Text(
                        denied ? 'Open Settings' : 'Connect my calendar',
                      ),
                    ),
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _paired(BuildContext context, CalendarSyncStore store) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);

    // Grouped by account, the account's own calendars first.
    final groups = <String, List<DeviceCalendarInfo>>{};
    for (final c in store.calendars.where((c) => !c.hidden)) {
      groups.putIfAbsent(c.account ?? 'On this phone', () => []).add(c);
    }

    final String status;
    if (store.syncing) {
      status = 'Syncing…';
    } else if (store.error != null) {
      status = store.error!;
    } else if (store.lastSynced != null) {
      status = 'Synced ${_ago(store.lastSynced!)}';
    } else {
      status = 'Not synced yet';
    }

    final empty = store.calendars.isEmpty;
    return [
      SettingsSection(
        footer:
            'Saarthi checks again whenever you open it. Switch on the '
            'calendars it should plan around.',
        children: [
          ListTile(
            leading: SettingsIcon(
              store.error != null ? Icons.sync_problem : Icons.sync,
              color: store.error != null ? theme.colorScheme.error : null,
            ),
            title: Text(status),
            trailing: TextButton(
              onPressed: store.syncing ? null : store.sync,
              child: const Text('Sync now'),
            ),
          ),
        ],
      ),
      if (empty)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 24, 4, 0),
          child: Text(
            'No calendars on this phone yet.',
            style: theme.textTheme.bodyMedium?.copyWith(color: muted),
          ),
        ),
      // One card per account, under the account's name.
      for (final entry in groups.entries)
        SettingsSection(
          title: entry.key,
          children: [
            for (final c in entry.value)
              SwitchListTile(
                secondary: SizedBox(
                  width: 30,
                  child: Icon(
                    Icons.circle,
                    size: 14,
                    color: c.colorValue == null
                        ? theme.colorScheme.primary
                        : Color(c.colorValue!),
                  ),
                ),
                title: Text(c.name),
                value: store.calendarIds.contains(c.id),
                onChanged: _busy ? null : (on) => store.setCalendar(c.id, on),
              ),
          ],
        ),
      const SizedBox(height: 8),
      SettingsDangerButton(
        label: 'Stop using my calendar',
        onTap: _busy ? () {} : () => _disconnect(store),
      ),
    ];
  }

  static String _ago(DateTime t) {
    final m = DateTime.now().difference(t).inMinutes;
    if (m < 1) return 'just now';
    if (m < 60) return '$m min ago';
    return '${m ~/ 60} h ago';
  }
}

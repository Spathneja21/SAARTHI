import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'notification_planner.dart';

/// A tap on a notification, or on one of its buttons ([action] then non-null).
@immutable
class NotificationTap {
  const NotificationTap(this.target, {this.action});

  final NotificationTarget target;
  final NotificationAction? action;
}

/// Putting notifications on the device and hearing about taps on them.
///
/// An interface so the sync and the UI can be tested with a fake: the plugin
/// talks to platform channels, which plain `flutter test` does not have.
abstract class NotificationService {
  /// Safe to call more than once. Never asks for permission.
  Future<void> init();

  /// Asks the OS for permission. iOS shows its prompt only the first time, so
  /// the app calls this at a moment where the reason is obvious.
  Future<bool> requestPermission();

  /// Makes [planned] the complete set of planned reminders: everything else
  /// pending is removed, except snoozed one-offs the user asked for, which
  /// nothing would recreate. Already-delivered ones stay in Notification Center.
  Future<void> replaceAll(List<PlannedNotification> planned);

  /// Removes every pending reminder, snoozed ones included (sign-out).
  Future<void> clearAll();

  /// Adds one reminder without touching the rest (snooze, "need more time").
  Future<void> schedule(PlannedNotification n);

  /// Shows [n] immediately (the Settings test notification).
  Future<void> showNow(PlannedNotification n);

  Future<int> pendingCount();

  /// Taps while the app is running.
  Stream<NotificationTap> get taps;

  /// The tap that launched the app from closed, if that is how it started.
  Future<NotificationTap?> launchTap();
}

/// The label shown on each button.
const _actionTitles = {
  NotificationAction.start: 'Start',
  // No length in the label: it is a setting, and iOS button titles are fixed
  // when the categories are registered.
  NotificationAction.snooze: 'Snooze',
  NotificationAction.done: 'Done',
  NotificationAction.moreTime: 'Need more time',
  NotificationAction.skip: 'Skip',
  NotificationAction.move: 'Move it',
};

/// iOS attaches buttons through a category registered up front; a reminder
/// names its category. One category per distinct set of buttons.
String? _categoryFor(List<NotificationAction> actions) =>
    actions.isEmpty ? null : actions.map((a) => a.name).join('_');

const _buttonSets = [
  [NotificationAction.start, NotificationAction.snooze],
  [
    NotificationAction.done,
    NotificationAction.moreTime,
    NotificationAction.skip,
  ],
  // Reminders scheduled by earlier versions still carry this set.
  [NotificationAction.start, NotificationAction.skip],
  [NotificationAction.start, NotificationAction.move],
  [NotificationAction.done, NotificationAction.snooze],
  [NotificationAction.move],
];

/// Android channel per kind of reminder, so the user can silence the daily
/// digests in system settings without losing session reminders.
({String id, String name, String description}) _channelFor(
  NotificationKind kind,
) => switch (kind) {
  NotificationKind.dueSoon ||
  NotificationKind.deadlinePassed ||
  NotificationKind.server => (
    id: 'deadlines',
    name: 'Deadlines',
    description: 'Reminders before and at a task\'s deadline',
  ),
  NotificationKind.morningBriefing ||
  NotificationKind.eveningWrapUp ||
  NotificationKind.weeklyRecap ||
  NotificationKind.comeBack ||
  NotificationKind.safetyNet => (
    id: 'digest',
    name: 'Daily briefing',
    description: 'Morning plan, evening wrap-up and weekly recap',
  ),
  _ => (
    id: 'reminders',
    name: 'Sessions',
    description: 'Before, during and after each planned session',
  ),
};

/// Local notifications through flutter_local_notifications.
class LocalNotificationService implements NotificationService {
  LocalNotificationService({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  final _taps = StreamController<NotificationTap>.broadcast();
  late final tz.Location _ist;
  Future<void>? _ready;
  bool _launchConsumed = false;

  @override
  Stream<NotificationTap> get taps => _taps.stream;

  @override
  Future<void> init() => _ready ??= _init();

  Future<void> _init() async {
    tzdata.initializeTimeZones();
    // Reminder times are IST wall clocks, like every time from the backend.
    // Scheduling them in Asia/Kolkata makes them fire at the right instant
    // whatever timezone the phone is set to.
    _ist = tz.getLocation('Asia/Kolkata');

    final darwin = DarwinInitializationSettings(
      // Off: the default would ask for permission the moment the app starts,
      // before the user has any idea why.
      requestAlertPermission: false,
      requestSoundPermission: false,
      requestBadgePermission: false,
      notificationCategories: [
        for (final set in _buttonSets)
          DarwinNotificationCategory(
            _categoryFor(set)!,
            actions: [
              for (final a in set)
                DarwinNotificationAction.plain(
                  a.name,
                  _actionTitles[a]!,
                  // Every button opens the app, which then runs the action
                  // with the user's normal sign-in. Running it in the
                  // background would need auth in a separate isolate.
                  options: {DarwinNotificationActionOption.foreground},
                ),
            ],
          ),
      ],
    );

    await _plugin.initialize(
      settings: InitializationSettings(
        android: const AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: darwin,
        macOS: darwin,
      ),
      onDidReceiveNotificationResponse: (response) {
        final tap = _toTap(response);
        if (tap != null) _taps.add(tap);
      },
    );
  }

  @override
  Future<bool> requestPermission() async {
    await init();
    final granted = switch (defaultTargetPlatform) {
      TargetPlatform.iOS =>
        await _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, sound: true, badge: true),
      TargetPlatform.macOS =>
        await _plugin
            .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, sound: true, badge: true),
      TargetPlatform.android =>
        await _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.requestNotificationsPermission(),
      _ => false,
    };
    return granted ?? false;
  }

  @override
  Future<void> replaceAll(List<PlannedNotification> planned) async {
    await init();
    for (final p in await _plugin.pendingNotificationRequests()) {
      final kind = NotificationTarget.parse(p.payload)?.kind;
      if (kind != NotificationKind.snoozed) await _plugin.cancel(id: p.id);
    }
    for (final n in planned) {
      await schedule(n);
    }
  }

  @override
  Future<void> clearAll() async {
    await init();
    await _plugin.cancelAllPendingNotifications();
  }

  @override
  Future<void> schedule(PlannedNotification n) async {
    await init();
    await _plugin.zonedSchedule(
      id: n.id,
      title: n.title,
      body: n.body,
      payload: n.payload,
      scheduledDate: tz.TZDateTime(
        _ist,
        n.when.year,
        n.when.month,
        n.when.day,
        n.when.hour,
        n.when.minute,
      ),
      notificationDetails: _details(n),
      // Exact alarms need an extra Android permission the user must grant in
      // system settings; a minute's slack is fine for a reminder.
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }

  @override
  Future<void> showNow(PlannedNotification n) async {
    await init();
    await _plugin.show(
      id: n.id,
      title: n.title,
      body: n.body,
      payload: n.payload,
      notificationDetails: _details(n),
    );
  }

  @override
  Future<int> pendingCount() async {
    await init();
    return (await _plugin.pendingNotificationRequests()).length;
  }

  @override
  Future<NotificationTap?> launchTap() async {
    await init();
    // The launch details stay the same for the life of the process; hand them
    // out once, or signing out and back in would replay the tap.
    if (_launchConsumed) return null;
    _launchConsumed = true;
    final details = await _plugin.getNotificationAppLaunchDetails();
    final response = details?.notificationResponse;
    if (details?.didNotificationLaunchApp != true || response == null) {
      return null;
    }
    return _toTap(response);
  }

  NotificationDetails _details(PlannedNotification n) {
    final channel = _channelFor(n.kind);
    final digest = channel.id == 'digest';
    final darwin = DarwinNotificationDetails(
      categoryIdentifier: _categoryFor(n.actions),
      // Groups them in Notification Center the same way as the Android channels.
      threadIdentifier: channel.id,
    );
    return NotificationDetails(
      iOS: darwin,
      macOS: darwin,
      android: AndroidNotificationDetails(
        channel.id,
        channel.name,
        channelDescription: channel.description,
        importance: digest ? Importance.defaultImportance : Importance.high,
        priority: digest ? Priority.defaultPriority : Priority.high,
        groupKey: 'saarthi.${channel.id}',
        actions: [
          for (final a in n.actions)
            AndroidNotificationAction(
              a.name,
              _actionTitles[a]!,
              showsUserInterface: true,
            ),
        ],
      ),
    );
  }

  static NotificationTap? _toTap(NotificationResponse response) {
    final target = NotificationTarget.parse(response.payload);
    if (target == null) return null;
    final action = NotificationAction.values
        .where((a) => a.name == response.actionId)
        .firstOrNull;
    return NotificationTap(target, action: action);
  }
}

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_planner.dart';

/// Which reminders the user wants, and how early.
///
/// Kept on the device, not the server: the server decides which deadline
/// reminders and completion checks exist, but whether and when the phone
/// shows them is up to this user on this device.
@immutable
class NotificationPrefs {
  const NotificationPrefs({
    this.sessionStart = true,
    this.leadMinutes = 5,
    this.checkIn = true,
    this.deadlines = true,
    this.missedStart = false,
    this.morningBriefing = true,
    this.briefingMinutes = 8 * 60,
    this.eveningWrapUp = false,
    this.wrapUpMinutes = 20 * 60 + 30,
    this.weeklyRecap = true,
    this.comeBack = true,
    this.quietStart = quietStartHour,
    this.quietEnd = quietEndHour,
    this.snoozeMinutes = 5,
  });

  /// "Starting soon", [leadMinutes] before each session.
  final bool sessionStart;

  /// How long before a session the "starting soon" reminder fires. Sessions
  /// the model thinks are likely to slip get double, at least 10.
  final int leadMinutes;

  /// "Done with …?" when a session ends. Its buttons answer the server's
  /// completion check, so "need more time" stretches the task there.
  final bool checkIn;

  /// The server's deadline reminders (1 day, 3 hours, 1 hour before) and
  /// "passed its deadline".
  final bool deadlines;

  /// "Still on for …?" 15 minutes into a session that has not been started.
  final bool missedStart;

  /// "Today: 3 sessions…" each morning at [briefingMinutes] past midnight.
  final bool morningBriefing;
  final int briefingMinutes;

  /// "How did today go?" each evening at [wrapUpMinutes] past midnight, on
  /// days that had sessions.
  final bool eveningWrapUp;
  final int wrapUpMinutes;

  /// Sunday 19:00: a look back at the week.
  final bool weeklyRecap;

  /// A nudge after two days without opening the app.
  final bool comeBack;

  /// Quiet hours, as whole hours: deadline reminders wait until [quietEnd].
  final int quietStart;
  final int quietEnd;

  /// How long Snooze waits on a session reminder.
  final int snoozeMinutes;

  /// The lead times offered in Settings.
  static const leadChoices = [0, 5, 10, 15];

  /// The snooze lengths offered in Settings.
  static const snoozeChoices = [5, 10, 15];

  DateTime outsideQuietHours(DateTime t) =>
      quietHoursApplied(t, start: quietStart, end: quietEnd);

  NotificationPrefs copyWith({
    bool? sessionStart,
    int? leadMinutes,
    bool? checkIn,
    bool? deadlines,
    bool? missedStart,
    bool? morningBriefing,
    int? briefingMinutes,
    bool? eveningWrapUp,
    int? wrapUpMinutes,
    bool? weeklyRecap,
    bool? comeBack,
    int? quietStart,
    int? quietEnd,
    int? snoozeMinutes,
  }) => NotificationPrefs(
    sessionStart: sessionStart ?? this.sessionStart,
    leadMinutes: leadMinutes ?? this.leadMinutes,
    checkIn: checkIn ?? this.checkIn,
    deadlines: deadlines ?? this.deadlines,
    missedStart: missedStart ?? this.missedStart,
    morningBriefing: morningBriefing ?? this.morningBriefing,
    briefingMinutes: briefingMinutes ?? this.briefingMinutes,
    eveningWrapUp: eveningWrapUp ?? this.eveningWrapUp,
    wrapUpMinutes: wrapUpMinutes ?? this.wrapUpMinutes,
    weeklyRecap: weeklyRecap ?? this.weeklyRecap,
    comeBack: comeBack ?? this.comeBack,
    quietStart: quietStart ?? this.quietStart,
    quietEnd: quietEnd ?? this.quietEnd,
    snoozeMinutes: snoozeMinutes ?? this.snoozeMinutes,
  );

  Map<String, dynamic> toJson() => {
    'session_start': sessionStart,
    'lead_minutes': leadMinutes,
    'check_in': checkIn,
    'deadlines': deadlines,
    'missed_start': missedStart,
    'morning_briefing': morningBriefing,
    'briefing_minutes': briefingMinutes,
    'evening_wrap_up': eveningWrapUp,
    'wrap_up_minutes': wrapUpMinutes,
    'weekly_recap': weeklyRecap,
    'come_back': comeBack,
    'quiet_start': quietStart,
    'quiet_end': quietEnd,
    'snooze_minutes': snoozeMinutes,
  };

  /// Missing keys take their defaults, so a setting added later does not reset
  /// the ones a user already chose.
  factory NotificationPrefs.fromJson(Map<String, dynamic> json) {
    const d = NotificationPrefs();
    return NotificationPrefs(
      sessionStart: json['session_start'] as bool? ?? d.sessionStart,
      leadMinutes: json['lead_minutes'] as int? ?? d.leadMinutes,
      checkIn: json['check_in'] as bool? ?? d.checkIn,
      deadlines: json['deadlines'] as bool? ?? d.deadlines,
      missedStart: json['missed_start'] as bool? ?? d.missedStart,
      morningBriefing: json['morning_briefing'] as bool? ?? d.morningBriefing,
      briefingMinutes: json['briefing_minutes'] as int? ?? d.briefingMinutes,
      eveningWrapUp: json['evening_wrap_up'] as bool? ?? d.eveningWrapUp,
      wrapUpMinutes: json['wrap_up_minutes'] as int? ?? d.wrapUpMinutes,
      weeklyRecap: json['weekly_recap'] as bool? ?? d.weeklyRecap,
      comeBack: json['come_back'] as bool? ?? d.comeBack,
      quietStart: json['quiet_start'] as int? ?? d.quietStart,
      quietEnd: json['quiet_end'] as int? ?? d.quietEnd,
      snoozeMinutes: json['snooze_minutes'] as int? ?? d.snoozeMinutes,
    );
  }

  List<Object> get _fields => [
    sessionStart, leadMinutes, checkIn, deadlines, missedStart,
    morningBriefing, briefingMinutes, eveningWrapUp, wrapUpMinutes,
    weeklyRecap, comeBack, quietStart, quietEnd, snoozeMinutes,
  ];

  @override
  bool operator ==(Object other) =>
      other is NotificationPrefs && listEquals(other._fields, _fields);

  @override
  int get hashCode => Object.hashAll(_fields);
}

/// Loads and saves [NotificationPrefs], and tells listeners when they change so
/// the scheduled reminders can be rebuilt.
class NotificationPrefsStore extends ChangeNotifier {
  static const _key = 'notification_prefs_v1';

  NotificationPrefs _prefs = const NotificationPrefs();
  NotificationPrefs get prefs => _prefs;

  Future<void> load() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null) return;
    try {
      _prefs = NotificationPrefs.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } on FormatException {
      return; // A corrupt value keeps the defaults rather than crashing.
    }
    notifyListeners();
  }

  static const _offeredKey = 'notification_permission_offered_v1';

  /// Whether the app has already asked "want reminders?". iOS shows its own
  /// permission prompt only once, so the app's lead-in is shown only once too;
  /// after that the switch lives in Settings.
  Future<bool> permissionOffered() async =>
      (await SharedPreferences.getInstance()).getBool(_offeredKey) ?? false;

  Future<void> markPermissionOffered() async =>
      (await SharedPreferences.getInstance()).setBool(_offeredKey, true);

  Future<void> update(NotificationPrefs next) async {
    if (next == _prefs) return;
    _prefs = next;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(
      _key,
      jsonEncode(next.toJson()),
    );
  }
}

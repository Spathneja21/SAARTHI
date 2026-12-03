import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// One account's calendar choices on this phone.
class CalendarPrefs {
  const CalendarPrefs({this.paired = false, this.calendarIds = const {}});

  /// The user switched calendar pairing on.
  final bool paired;

  /// The phone calendars Saarthi reads. Calendars added later start off.
  final Set<String> calendarIds;

  CalendarPrefs copyWith({bool? paired, Set<String>? calendarIds}) =>
      CalendarPrefs(
        paired: paired ?? this.paired,
        calendarIds: calendarIds ?? this.calendarIds,
      );

  Map<String, dynamic> toJson() => {
    'paired': paired,
    'calendarIds': calendarIds.toList()..sort(),
  };

  factory CalendarPrefs.fromJson(Map<String, dynamic> json) => CalendarPrefs(
    paired: json['paired'] as bool? ?? false,
    calendarIds: {
      for (final id in (json['calendarIds'] as List?) ?? const []) '$id',
    },
  );
}

/// Saves [CalendarPrefs] per signed-in account, so signing out and back in
/// keeps the pairing, and someone else signing in on the phone doesn't
/// inherit it (their calendar is not the one that was chosen).
class CalendarPrefsRepository {
  static const _key = 'calendar_prefs_v1';

  Future<Map<String, dynamic>> _all() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null) return {};
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } on FormatException {
      return {};
    }
  }

  Future<CalendarPrefs> load(String uid) async {
    final entry = (await _all())[uid];
    return entry is Map<String, dynamic>
        ? CalendarPrefs.fromJson(entry)
        : const CalendarPrefs();
  }

  Future<void> save(String uid, CalendarPrefs prefs) async {
    final all = await _all();
    all[uid] = prefs.toJson();
    await (await SharedPreferences.getInstance()).setString(
      _key,
      jsonEncode(all),
    );
  }
}

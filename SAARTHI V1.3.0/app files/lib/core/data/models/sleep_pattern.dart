import '../../api/dto/commitment_dto.dart';

/// When the user usually sleeps.
///
/// The planner can use the whole day, so sleep is what keeps tasks out of the
/// night. It is stored on the server as fixed commitments titled [title],
/// which CP-SAT and the time suggester already treat as busy, so server-side
/// re-plans respect it too.
///
/// A commitment cannot cross midnight (`end_minute` must be after
/// `start_minute`), so one night becomes two pieces: bedtime → 24:00 on the
/// evening, and 00:00 → wake on the next morning. A bedtime after midnight is a
/// single piece on the morning.
///
/// Times are minutes from midnight. A "weekend night" is Friday's and
/// Saturday's, so the late bedtime and the lie-in land on the right days.
class SleepPattern {
  const SleepPattern({
    required this.bedMinute,
    required this.wakeMinute,
    this.weekendBedMinute,
    this.weekendWakeMinute,
  });

  static const title = 'Sleep';

  /// What the sheet offers before the user has answered.
  static const suggested = SleepPattern(bedMinute: 23 * 60, wakeMinute: 7 * 60);
  static const suggestedWeekendBed = 0;
  static const suggestedWeekendWake = 9 * 60;

  /// The shortest and longest night the sheet accepts, so a slip of the
  /// picker (bedtime 7:00 AM, wake 7:00 AM) cannot block the whole day.
  static const minMinutes = 3 * 60;
  static const maxMinutes = 14 * 60;

  final int bedMinute;
  final int wakeMinute;

  /// Both set, or both null when weekends are the same as weekdays.
  final int? weekendBedMinute;
  final int? weekendWakeMinute;

  bool get hasWeekend => weekendBedMinute != null && weekendWakeMinute != null;

  /// Length of a night from [bed] to [wake], in minutes.
  static int lengthOf(int bed, int wake) => (wake - bed) % 1440;

  static bool isValidNight(int bed, int wake) {
    final len = lengthOf(bed, wake);
    return len >= minMinutes && len <= maxMinutes;
  }

  bool get isValid =>
      isValidNight(bedMinute, wakeMinute) &&
      (!hasWeekend || isValidNight(weekendBedMinute!, weekendWakeMinute!));

  /// Whether a commitment is one of the sleep pieces.
  /// A calendar event that happens to be called "Sleep" is not one.
  static bool isSleep(FixedCommitmentDto c) =>
      !c.fromCalendar && c.title.trim().toLowerCase() == title.toLowerCase();

  /// Backend weekdays (0 = Monday) whose *night* uses the weekend times.
  static const _weekendNights = {4, 5}; // Friday, Saturday

  /// The commitments that block this pattern's nights.
  List<FixedCommitmentCreateRequest> toRequests() {
    if (!hasWeekend ||
        (weekendBedMinute == bedMinute && weekendWakeMinute == wakeMinute)) {
      return _night(bedMinute, wakeMinute, null);
    }
    return [
      for (var d = 0; d < 7; d++)
        ..._night(
          _weekendNights.contains(d) ? weekendBedMinute! : bedMinute,
          _weekendNights.contains(d) ? weekendWakeMinute! : wakeMinute,
          d,
        ),
    ];
  }

  /// Pieces for one night starting on the evening of backend weekday [day],
  /// or for every night when [day] is null.
  static List<FixedCommitmentCreateRequest> _night(
    int bed,
    int wake,
    int? day,
  ) {
    FixedCommitmentCreateRequest piece(int? weekday, int start, int end) =>
        FixedCommitmentCreateRequest(
          title: title,
          recurrence: weekday == null
              ? CommitmentRecurrence.daily
              : CommitmentRecurrence.weekly,
          weekday: weekday,
          startMinute: start,
          endMinute: end,
        );
    final morning = day == null ? null : (day + 1) % 7;
    if (bed > wake) {
      return [piece(day, bed, 1440), if (wake > 0) piece(morning, 0, wake)];
    }
    // Bedtime at or after midnight: the whole night is on the morning's date.
    return [piece(morning, bed, wake)];
  }

  /// Reads a pattern back from the user's sleep commitments, or null when
  /// there are none (or they no longer form a night this app wrote).
  static SleepPattern? fromCommitments(Iterable<FixedCommitmentDto> all) {
    final sleep = all.where(isSleep).toList();
    if (sleep.isEmpty) return null;

    final daily = sleep
        .where((c) => c.recurrence == CommitmentRecurrence.daily)
        .toList();
    if (daily.isNotEmpty) {
      final night = _readNight(daily, daily);
      return night == null
          ? null
          : SleepPattern(bedMinute: night.$1, wakeMinute: night.$2);
    }

    List<FixedCommitmentDto> on(int weekday) => sleep
        .where(
          (c) =>
              c.recurrence == CommitmentRecurrence.weekly &&
              c.weekday == weekday,
        )
        .toList();
    // Monday night stands for weekdays, Saturday night for weekends.
    final weekday = _readNight(on(0), on(1));
    final weekend = _readNight(on(5), on(6));
    if (weekday == null) return null;
    final same = weekend == null || weekend == weekday;
    return SleepPattern(
      bedMinute: weekday.$1,
      wakeMinute: weekday.$2,
      weekendBedMinute: same ? null : weekend.$1,
      weekendWakeMinute: same ? null : weekend.$2,
    );
  }

  /// (bed, wake) from an evening's pieces and the next morning's.
  static (int, int)? _readNight(
    List<FixedCommitmentDto> evening,
    List<FixedCommitmentDto> morning,
  ) {
    final toMidnight = evening.where((c) => c.endMinute == 1440).firstOrNull;
    if (toMidnight != null) {
      final fromMidnight = morning.where((c) => c.startMinute == 0).firstOrNull;
      return (toMidnight.startMinute, fromMidnight?.endMinute ?? 0);
    }
    // A night that starts after midnight is one piece on the morning.
    final late = morning
        .where((c) => c.startMinute > 0 && c.endMinute < 1440)
        .firstOrNull;
    return late == null ? null : (late.startMinute, late.endMinute);
  }

  @override
  bool operator ==(Object other) =>
      other is SleepPattern &&
      other.bedMinute == bedMinute &&
      other.wakeMinute == wakeMinute &&
      other.weekendBedMinute == weekendBedMinute &&
      other.weekendWakeMinute == weekendWakeMinute;

  @override
  int get hashCode =>
      Object.hash(bedMinute, wakeMinute, weekendBedMinute, weekendWakeMinute);

  @override
  String toString() =>
      'SleepPattern($bedMinute-$wakeMinute, weekend $weekendBedMinute-$weekendWakeMinute)';
}

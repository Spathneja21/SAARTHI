import 'package:flutter/material.dart' show TimeOfDay;

/// How a fixed commitment repeats. Mirrors the backend's
/// `CommitmentRecurrence`; wire values are lowercase snake_case.
enum CommitmentRecurrence {
  oneTime('one_time', 'One time'),
  daily('daily', 'Daily'),
  weekly('weekly', 'Weekly');

  const CommitmentRecurrence(this.wire, this.label);
  final String wire;
  final String label;

  static CommitmentRecurrence fromWire(String value) =>
      CommitmentRecurrence.values.firstWhere(
        (e) => e.wire == value,
        orElse: () => CommitmentRecurrence.weekly,
      );
}

/// A recurring block of unavailable time — a class, a shift, a standing meeting.
///
/// CP-SAT treats these as immovable, so together they define the gaps that
/// tasks get scheduled into. They replace the old global `fixed_tasks.json`,
/// which applied one hardcoded university timetable to every account.
///
/// Times are minutes from midnight rather than timestamps, because a recurring
/// commitment has no single date — it is a wall-clock pattern projected onto
/// concrete days. This matches `ScheduleEntry.startMinutes` on the app side, so
/// neither end has to convert.
class FixedCommitmentDto {
  const FixedCommitmentDto({
    required this.id,
    required this.title,
    required this.recurrence,
    this.weekday,
    this.specificDate,
    required this.startMinute,
    required this.endMinute,
    required this.isActive,
    this.fromCalendar = false,
  });

  /// The title every block copied from the phone's calendar is saved under.
  ///
  /// Only times go to the server; the event's real title stays on the phone
  /// and is put back for display (see `CommitmentStore.calendarTitleOf`). The
  /// title is also how the app recognises these rows again after a reinstall
  /// or a sign-in on another phone, so it must never change.
  static const calendarBlockTitle = 'Busy (calendar)';

  final String id;
  final String title;
  final CommitmentRecurrence recurrence;

  /// 0 = Monday … 6 = Sunday, matching Python's `datetime.weekday()`.
  ///
  /// Careful: Dart's `DateTime.weekday` is 1 = Monday … 7 = Sunday, so a
  /// conversion is required in both directions. See [fromDartWeekday].
  final int? weekday;

  /// Set only for one-time commitments.
  final DateTime? specificDate;

  final int startMinute;
  final int endMinute;
  final bool isActive;

  /// Copied from the phone's calendar by `CalendarSyncStore`, not entered in
  /// Saarthi. Stays true when [withTitle] swaps in the event's real title.
  final bool fromCalendar;

  /// The same commitment under another title, for display only.
  FixedCommitmentDto withTitle(String newTitle) => FixedCommitmentDto(
    id: id,
    title: newTitle,
    recurrence: recurrence,
    weekday: weekday,
    specificDate: specificDate,
    startMinute: startMinute,
    endMinute: endMinute,
    isActive: isActive,
    fromCalendar: fromCalendar,
  );

  TimeOfDay get startTime =>
      TimeOfDay(hour: startMinute ~/ 60, minute: startMinute % 60);

  /// An end of exactly 1440 means midnight, which `TimeOfDay` cannot express as
  /// hour 24, so it is clamped to 23:59 for display purposes only.
  TimeOfDay get endTime => endMinute >= 1440
      ? const TimeOfDay(hour: 23, minute: 59)
      : TimeOfDay(hour: endMinute ~/ 60, minute: endMinute % 60);

  int get durationMinutes => endMinute - startMinute;

  /// Convert Dart's 1-7 weekday into the backend's 0-6.
  static int fromDartWeekday(int dartWeekday) => dartWeekday - 1;

  /// Convert the backend's 0-6 weekday into Dart's 1-7.
  static int toDartWeekday(int backendWeekday) => backendWeekday + 1;

  /// Does this commitment fall on the given day?
  bool occursOn(DateTime day) {
    switch (recurrence) {
      case CommitmentRecurrence.daily:
        return true;
      case CommitmentRecurrence.weekly:
        return weekday != null && weekday == fromDartWeekday(day.weekday);
      case CommitmentRecurrence.oneTime:
        final d = specificDate;
        return d != null &&
            d.year == day.year &&
            d.month == day.month &&
            d.day == day.day;
    }
  }

  factory FixedCommitmentDto.fromJson(Map<String, dynamic> json) {
    final rawDate = json['specific_date'] as String?;
    final title = json['title'] as String;
    final recurrence = CommitmentRecurrence.fromWire(
      json['recurrence'] as String,
    );
    return FixedCommitmentDto(
      id: json['id'] as String,
      title: title,
      recurrence: recurrence,
      fromCalendar:
          title == calendarBlockTitle &&
          recurrence == CommitmentRecurrence.oneTime,
      weekday: json['weekday'] as int?,
      // A plain `YYYY-MM-DD` date, not a timestamp — parse as a wall-clock day
      // with no timezone shifting.
      specificDate: rawDate == null ? null : DateTime.parse(rawDate),
      startMinute: json['start_minute'] as int,
      endMinute: json['end_minute'] as int,
      isActive: json['is_active'] as bool? ?? true,
    );
  }
}

/// Request body for `POST /schedule/commitments`.
///
/// The backend validates the shape and rejects a weekly commitment with no
/// weekday, a one-time one with no date, or `end_minute <= start_minute`.
class FixedCommitmentCreateRequest {
  const FixedCommitmentCreateRequest({
    required this.title,
    required this.recurrence,
    this.weekday,
    this.specificDate,
    required this.startMinute,
    required this.endMinute,
  });

  FixedCommitmentCreateRequest.weekly({
    required this.title,
    required int dartWeekday,
    required TimeOfDay start,
    required TimeOfDay end,
  })  : recurrence = CommitmentRecurrence.weekly,
        weekday = FixedCommitmentDto.fromDartWeekday(dartWeekday),
        specificDate = null,
        startMinute = start.hour * 60 + start.minute,
        endMinute = end.hour * 60 + end.minute;

  /// A weekly slot given as a start and a length. Unlike an end [TimeOfDay],
  /// this can run exactly to midnight (`end_minute` 1440), which the backend
  /// accepts and a time of day cannot express.
  FixedCommitmentCreateRequest.weeklyFor({
    required this.title,
    required int dartWeekday,
    required TimeOfDay start,
    required int durationMinutes,
  })  : recurrence = CommitmentRecurrence.weekly,
        weekday = FixedCommitmentDto.fromDartWeekday(dartWeekday),
        specificDate = null,
        startMinute = start.hour * 60 + start.minute,
        endMinute = start.hour * 60 + start.minute + durationMinutes;

  /// A block for one day only: `end_minute` may be 1440 (midnight).
  FixedCommitmentCreateRequest.oneTime({
    required this.title,
    required DateTime date,
    required this.startMinute,
    required this.endMinute,
  })  : recurrence = CommitmentRecurrence.oneTime,
        weekday = null,
        specificDate = DateTime(date.year, date.month, date.day);

  final String title;
  final CommitmentRecurrence recurrence;
  final int? weekday;
  final DateTime? specificDate;
  final int startMinute;
  final int endMinute;

  Map<String, dynamic> toJson() => {
        'title': title,
        'recurrence': recurrence.wire,
        if (weekday != null) 'weekday': weekday,
        if (specificDate != null)
          'specific_date':
              '${specificDate!.year.toString().padLeft(4, '0')}-'
              '${specificDate!.month.toString().padLeft(2, '0')}-'
              '${specificDate!.day.toString().padLeft(2, '0')}',
        'start_minute': startMinute,
        'end_minute': endMinute,
      };
}

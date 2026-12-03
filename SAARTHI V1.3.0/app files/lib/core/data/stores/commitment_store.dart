import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show TimeOfDay;

import '../../api/api_client.dart';
import '../../api/dto/commitment_dto.dart';
import '../models/sleep_pattern.dart';
import '../repositories/schedule_repository.dart';

/// The user's recurring fixed commitments — classes, shifts, standing meetings.
///
/// Replaces the local `ScheduleStore`, which kept weekly entries in
/// `SharedPreferences` where the scheduler could never see them. On the server
/// these are what CP-SAT treats as immovable, so together they define the gaps
/// tasks get placed into.
class CommitmentStore extends ChangeNotifier {
  CommitmentStore(this._repo, {this.onChanged});

  final ScheduleRepository _repo;

  /// Called after a commitment was added or removed. A new commitment makes
  /// the server re-plan the sessions it lands on, so the app reloads them.
  Future<void> Function()? onChanged;

  List<FixedCommitmentDto> _commitments = const [];
  bool _isLoading = false;
  bool _hasLoaded = false;
  String? _error;

  /// Puts a calendar block's real title back for display; set by
  /// `CalendarSyncStore`. Null, or a null answer, leaves the stored title.
  String? Function(FixedCommitmentDto)? calendarTitleOf;

  /// The commitments as the user should see them: calendar blocks carry their
  /// event's title rather than the stored "Busy (calendar)".
  List<FixedCommitmentDto> get commitments => _display ??= [
    for (final c in _commitments)
      if (c.fromCalendar)
        c.withTitle(calendarTitleOf?.call(c) ?? 'Busy')
      else
        c,
  ];
  List<FixedCommitmentDto>? _display;

  /// Blocks copied from the phone's calendar, as stored on the server.
  List<FixedCommitmentDto> get calendarBlocks =>
      _commitments.where((c) => c.fromCalendar).toList();

  /// Call when [calendarTitleOf] would now answer differently.
  void titlesChanged() => notifyListeners();

  @override
  void notifyListeners() {
    _display = null;
    super.notifyListeners();
  }

  bool get isLoading => _isLoading;
  bool get hasLoaded => _hasLoaded;
  String? get error => _error;

  /// Onboarding requires at least one commitment before it will finish, so the
  /// scheduler has some shape of a week to work around. Sleep does not count:
  /// it is asked for after onboarding, on Home.
  /// Calendar blocks don't count either: they aren't the user's routine.
  bool get hasAny =>
      _commitments.any((c) => !SleepPattern.isSleep(c) && !c.fromCalendar);

  /// The user's sleep, read back from its commitments; null until answered.
  SleepPattern? get sleep => SleepPattern.fromCommitments(_commitments);
  bool get hasSleep => _commitments.any(SleepPattern.isSleep);

  /// Replace the user's sleep commitments with [pattern]'s. New pieces are
  /// created before the old ones go, so a failure part-way never leaves the
  /// night unblocked. Returns false and sets [error] on failure.
  Future<bool> saveSleep(SleepPattern pattern) async {
    _error = null;
    final old = _commitments.where(SleepPattern.isSleep).toList();
    final created = <FixedCommitmentDto>[];
    try {
      for (final r in pattern.toRequests()) {
        created.add(await _repo.createCommitment(r));
      }
      for (final c in old) {
        await _repo.deleteCommitment(c.id);
      }
      final oldIds = {for (final c in old) c.id};
      _commitments = [
        ..._commitments.where((c) => !oldIds.contains(c.id)),
        ...created,
      ];
      notifyListeners();
      await onChanged?.call();
      return true;
    } catch (e) {
      // Whatever got through is real on the server; reload to match it.
      _error = _describe(e);
      try {
        _commitments = await _repo.listCommitments();
      } catch (_) {}
      notifyListeners();
      return false;
    }
  }

  /// Commitments that fall on a given day, in start order — what the timeline
  /// draws as fixed blocks.
  List<FixedCommitmentDto> forDate(DateTime date) {
    final list = commitments.where((c) => c.occursOn(date)).toList()
      ..sort((a, b) => a.startMinute.compareTo(b.startMinute));
    return list;
  }

  /// Weekly commitments for one Dart weekday (1 = Monday … 7 = Sunday), for the
  /// weekly-setup editor.
  List<FixedCommitmentDto> weeklyForDartWeekday(int dartWeekday) {
    final backendWeekday = FixedCommitmentDto.fromDartWeekday(dartWeekday);
    final list =
        _commitments
            .where(
              (c) =>
                  c.recurrence == CommitmentRecurrence.weekly &&
                  c.weekday == backendWeekday &&
                  !SleepPattern.isSleep(c),
            )
            .toList()
          ..sort((a, b) => a.startMinute.compareTo(b.startMinute));
    return list;
  }

  Future<void> load() async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _commitments = await _repo.listCommitments();
      _hasLoaded = true;
    } catch (e) {
      _error = _describe(e);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Add a weekly commitment. Returns false and sets [error] on failure.
  Future<bool> addWeekly({
    required String title,
    required int dartWeekday,
    required TimeOfDay start,
    required int durationMinutes,
  }) async {
    _error = null;
    try {
      final created = await _repo.createCommitment(
        FixedCommitmentCreateRequest.weeklyFor(
          title: title,
          dartWeekday: dartWeekday,
          start: start,
          durationMinutes: durationMinutes,
        ),
      );
      _commitments = [..._commitments, created];
      notifyListeners();
      await onChanged?.call();
      return true;
    } catch (e) {
      _error = _describe(e);
      notifyListeners();
      return false;
    }
  }

  /// Brings the calendar blocks in line with the phone's calendar: adds
  /// [create], then deletes [deleteIds]. One request at a time, since each
  /// new block can make the server re-plan sessions, and [onChanged] runs
  /// once at the end rather than per block. Returns false and sets [error]
  /// on failure; whatever got through is kept.
  Future<bool> applyCalendarChanges({
    List<FixedCommitmentCreateRequest> create = const [],
    List<String> deleteIds = const [],
  }) async {
    if (create.isEmpty && deleteIds.isEmpty) return true;
    _error = null;
    var ok = true;
    try {
      for (final r in create) {
        _commitments = [..._commitments, await _repo.createCommitment(r)];
      }
      for (final id in deleteIds) {
        try {
          await _repo.deleteCommitment(id);
        } on ApiException catch (e) {
          // Already gone, e.g. removed from another phone.
          if (!e.isNotFound) rethrow;
        }
        _commitments = _commitments.where((c) => c.id != id).toList();
      }
    } catch (e) {
      _error = _describe(e);
      ok = false;
    }
    notifyListeners();
    await onChanged?.call();
    return ok;
  }

  Future<bool> remove(String id) async {
    _error = null;
    try {
      await _repo.deleteCommitment(id);
      _commitments = _commitments.where((c) => c.id != id).toList();
      notifyListeners();
      await onChanged?.call();
      return true;
    } catch (e) {
      _error = _describe(e);
      notifyListeners();
      return false;
    }
  }

  void clear() {
    _commitments = const [];
    _hasLoaded = false;
    _error = null;
    notifyListeners();
  }

  void clearError() {
    if (_error == null) return;
    _error = null;
    notifyListeners();
  }

  static String _describe(Object e) {
    if (e is ApiUnreachableException) {
      return 'Cannot reach the server. Is the backend running?';
    }
    if (e is ApiException) {
      if (e.isServerMisconfigured) {
        return 'The server is not fully configured yet.';
      }
      if (e.isUnauthorized) {
        return 'Your session expired. Please sign in again.';
      }
      return e.message;
    }
    return 'Something went wrong: $e';
  }
}

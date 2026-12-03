import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../api/api_client.dart';
import '../../api/backend_time.dart';
import '../../api/dto/slot_dto.dart';
import '../schedule_diff.dart';
import '../repositories/schedule_repository.dart';
import '../repositories/task_repository.dart' show MoveConflict;

/// The scheduled blocks for whichever day the timeline is showing, plus the
/// "Plan my day" action.
///
/// This is what replaces the app's old idea that a task carries the day it
/// belongs to. The day now comes from the server's `scheduled_slots`, so the
/// timeline asks this store what to draw for a date rather than filtering a
/// local task list.
class ScheduleSlotStore extends ChangeNotifier {
  ScheduleSlotStore(
    this._repo, {
    Duration retryDelay = const Duration(seconds: 8),
    bool Function(String taskId)? isTaskOpen,
    DateTime Function() clock = istNow,
  }) : _retryDelay = retryDelay,
       _isTaskOpen = isTaskOpen ?? ((_) => true),
       _clock = clock;

  final ScheduleRepository _repo;

  /// Whether a task still needs doing, so a task that lost its sessions
  /// because it was finished or dropped is not reported as "couldn't fit".
  final bool Function(String taskId) _isTaskOpen;
  final DateTime Function() _clock;

  /// How far ahead the change check looks (the backend's maximum).
  static const changeWindowDays = 14;

  /// The upcoming sessions as the user last saw them. Null until the first
  /// check, which only records a starting point.
  ScheduleSnapshot? _seen;

  /// The server's upcoming sessions at the last check.
  ScheduleSnapshot? _latest;

  List<ScheduleChange> _changes = const [];

  /// Every session still ahead in the next [changeWindowDays], as of the last
  /// change check: what the week view lists.
  List<ScheduledSlotDto> _upcoming = const [];
  bool _hasUpcoming = false;

  /// How long a day that failed to load waits before it may be asked for again.
  ///
  /// Injectable so a test does not have to sit through it.
  final Duration _retryDelay;

  bool _disposed = false;

  DateTime? _loadedDate;

  /// Day schedules already fetched, keyed `yyyy-mm-dd`.
  ///
  /// The timeline now scrolls continuously across days, so it renders several
  /// dates at once and re-asks as the user moves. Holding only a single
  /// "current" day would leave every neighbouring column blank and refetch the
  /// same dates on each change of direction.
  final Map<String, DayScheduleDto> _cache = {};

  /// Dates already asked for: cached, in flight, or cooling off after a
  /// failure.
  ///
  /// The timeline requests any day it draws without data on every build, so
  /// this gate is what stops a failing date being re-asked once per frame. A
  /// failure re-opens it after [_retryDelay] rather than leaving it shut — see
  /// [ensureDay].
  final Set<String> _attempted = {};

  /// Bumped on invalidation, so a response already in flight cannot repopulate
  /// a cache that was cleared while it was travelling.
  int _generation = 0;

  bool _isLoading = false;
  bool _isPlanning = false;
  String? _error;

  /// The most recent plan run, so the UI can report what the solver did —
  /// including anything it could not fit.
  CpsatResultDto? _lastPlan;

  /// The focused day — whatever the dashboard and the day-scoped actions are
  /// talking about. Derived from the cache rather than stored separately, so
  /// there is only ever one copy of a day's schedule in memory.
  DayScheduleDto? get day =>
      _loadedDate == null ? null : _cache[_key(_loadedDate!)];
  List<ScheduledSlotDto> get slots => day?.bookedSlots ?? const [];
  List<FreeGapDto> get freeGaps => day?.freeGaps ?? const [];
  int get totalBookedMinutes => day?.totalBookedMinutes ?? 0;
  bool get isLoading => _isLoading;
  bool get isPlanning => _isPlanning;
  String? get error => _error;
  CpsatResultDto? get lastPlan => _lastPlan;

  /// What moved since the user last looked: plan runs, and the backend's own
  /// stretches and re-plans. Empty when nothing did.
  List<ScheduleChange> get changes => _changes;

  /// The server's upcoming sessions at the last change check, if any.
  ScheduleSnapshot? get latestSnapshot => _latest;

  /// Tasks whose time the planner has proposed and the user hasn't kept yet.
  ///
  /// The planner saves as it plans (there is no preview mode), so a proposal
  /// is a real session the app treats as tentative: drawn as "Proposed", no
  /// reminders, and a Keep / Change question until answered. Kept in memory
  /// only: after a restart an unanswered proposal simply counts as kept.
  final Set<String> _proposed = {};

  Set<String> get proposed => Set.unmodifiable(_proposed);
  bool isProposed(String taskId) => _proposed.contains(taskId);

  /// Marks [taskIds]' new sessions as proposals.
  void propose(Iterable<String> taskIds) {
    final before = _proposed.length;
    _proposed.addAll(taskIds);
    if (_proposed.length != before) notifyListeners();
  }

  /// The user answered: kept, moved or left without a time.
  void settle(Iterable<String> taskIds) {
    final before = _proposed.length;
    _proposed.removeAll(taskIds);
    if (_proposed.length != before) notifyListeners();
  }

  /// Sessions ahead over the next two weeks, earliest first (see
  /// [checkForChanges], which keeps it current).
  List<ScheduledSlotDto> get upcomingSlots => _upcoming;

  /// False until the first fetch of [upcomingSlots] succeeded.
  bool get hasUpcoming => _hasUpcoming;

  /// Whether a starting point for [changes] has been taken this session.
  bool get hasBaseline => _seen != null;
  DateTime? get loadedDate => _loadedDate;

  /// Slots for one task, in start order.
  ///
  /// A long task is split by CP-SAT into several sessions that share a
  /// `taskId`, so this can legitimately return more than one.
  List<ScheduledSlotDto> slotsForTask(String taskId) {
    final list = slots.where((s) => s.taskId == taskId).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    return list;
  }

  /// Slots for any day the cache holds.
  ///
  /// Returns empty both for a day with nothing on it and for one not fetched
  /// yet; [isDayLoaded] is what separates the two.
  List<ScheduledSlotDto> slotsOn(DateTime date) =>
      _cache[_key(date)]?.bookedSlots ?? const [];

  bool isDayLoaded(DateTime date) => _cache.containsKey(_key(date));

  /// Fetch [date] unless it is already cached or already in flight.
  ///
  /// Safe to call on every build: the `_attempted` gate makes repeat calls for
  /// the same date free, which is what lets the timeline ask for whatever it is
  /// currently drawing without tracking requests itself.
  Future<void> ensureDay(DateTime date) async {
    final key = _key(date);
    if (_attempted.contains(key)) return;
    _attempted.add(key);
    final generation = _generation;
    try {
      final fetched = await _repo.getDaySchedule(date);
      if (generation != _generation) return;
      _cache[key] = fetched;
      notifyListeners();
    } catch (e) {
      if (generation != _generation) return;
      _error = _describe(e);
      // Re-open the gate, but on a delay.
      //
      // Leaving it shut — which is what this did originally — meant a day that
      // failed once was never asked for again: it stayed empty for the rest of
      // the session, and because a failed day and a day with nothing on it both
      // render as an empty column, nothing said so. Clearing it immediately is
      // the opposite failure, since the timeline would then re-ask on every
      // frame for as long as the backend stayed down.
      Timer(_retryDelay, () {
        if (_disposed || generation != _generation) return;
        _attempted.remove(key);
        // Nothing else would prompt the timeline to ask again.
        notifyListeners();
      });
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Point the day-scoped getters at [date] without forcing a refetch.
  ///
  /// This is what scrolling uses. Crossing midnight is now an ordinary gesture
  /// rather than a deliberate act, so routing it through [loadDay] would fire a
  /// request at every boundary even for days already in the cache.
  void focusDay(DateTime date) {
    if (_loadedDate != null && _key(_loadedDate!) == _key(date)) return;
    _loadedDate = date;
    notifyListeners();
    ensureDay(date);
  }

  Future<void> loadDay(DateTime date) async {
    _isLoading = true;
    _error = null;
    _loadedDate = date;
    notifyListeners();
    final key = _key(date);
    _attempted.add(key);
    final generation = _generation;
    try {
      final fetched = await _repo.getDaySchedule(date);
      // No same-date guard needed any more: each response writes its own key,
      // so an answer that arrives after the user has moved on lands in the day
      // it belongs to instead of overwriting the visible one.
      if (generation != _generation) return;
      _cache[key] = fetched;
    } catch (e) {
      if (generation != _generation) return;
      _error = _describe(e);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Drop every fetched day so the next render re-asks.
  ///
  /// Planning and clearing move sessions *between* days, so invalidating only
  /// the focused date would leave the columns either side of it showing a
  /// schedule the server no longer has.
  void _invalidate() {
    _generation++;
    _cache.clear();
    _attempted.clear();
  }

  Future<void> refresh() async {
    _invalidate();
    final date = _loadedDate;
    if (date != null) {
      await loadDay(date);
    } else {
      notifyListeners();
    }
  }

  /// Run the CP-SAT scheduler over every pending task, then reload the day.
  ///
  /// The reload is not optional: the solver's response carries no slot ids, so
  /// the timeline needs a fresh `GET /schedule/day` before a block can be moved.
  ///
  /// Returns the plan result so the caller can surface `dropped` — tasks the
  /// solver could not fit must be reported rather than silently missing.
  /// [taskIds] limits the run to those tasks (e.g. one sent back by a
  /// reschedule); null plans everything pending.
  ///
  /// Afterwards [changes] lists what moved. Tasks in [quiet] are left out of
  /// it: use that when the caller reports them itself (a task placed as it is
  /// added, say).
  Future<CpsatResultDto?> planDay({
    List<String>? taskIds,
    DateTime? notBefore,
    Set<String> quiet = const {},
  }) async {
    _isPlanning = true;
    _error = null;
    notifyListeners();
    // A starting point, so this run's changes can be told apart.
    if (_seen == null) await checkForChanges();
    try {
      final result = await _repo.planSchedule(
        taskIds: taskIds,
        notBefore: notBefore,
      );
      _lastPlan = result;
      if (!result.solved && !result.hadNothingToDo) {
        _error =
            'The scheduler could not fit these tasks '
            '(${result.solveStatus.toLowerCase()}).';
      }
      return result;
    } catch (e) {
      _error = _describe(e);
      return null;
    } finally {
      _isPlanning = false;
      notifyListeners();
      await refresh();
      await checkForChanges(expected: quiet, refreshDays: false);
    }
  }

  /// Move a block, which also records a preference signal the scheduler learns
  /// from over time.
  Future<bool> moveSlot({
    required String slotId,
    required DateTime newStart,
    required DateTime newEnd,
  }) async {
    _error = null;
    final taskId = _taskOfSlot(slotId);
    try {
      await _repo.moveSlot(slotId: slotId, newStart: newStart, newEnd: newEnd);
      await refresh();
      // The user put it there: not a change to report.
      await checkForChanges(expected: {?taskId}, refreshDays: false);
      return true;
    } catch (e) {
      _error = _describe(e);
      notifyListeners();
      return false;
    }
  }

  Future<int> clearAll() async {
    _error = null;
    try {
      final n = await _repo.clearAllSlots();
      await refresh();
      // Asked for: every task losing its time is the point, not news.
      await checkForChanges(refreshDays: false);
      acknowledgeChanges();
      return n;
    } catch (e) {
      _error = _describe(e);
      notifyListeners();
      return 0;
    }
  }

  void clear() {
    _invalidate();
    _loadedDate = null;
    _lastPlan = null;
    _error = null;
    _seen = null;
    _latest = null;
    _changes = const [];
    _upcoming = const [];
    _hasUpcoming = false;
    _proposed.clear();
    notifyListeners();
  }

  // ── What changed ───────────────────────────────────────────────────────────

  /// Compares the server's upcoming sessions with what the user last saw.
  ///
  /// Call it after anything that can re-plan: a plan run, a snoozed check-in,
  /// a chat command, and every background sync (which is when the backend's
  /// unanswered-check stretches show up). [expected] are tasks the user just
  /// moved on purpose; their new times are taken as seen. With [refreshDays]
  /// the timeline's days are refetched when the server's sessions differ from
  /// the last check, since nothing else would tell the timeline.
  ///
  /// A failed fetch keeps the previous state: a missed check is caught by the
  /// next one.
  ///
  /// Returns whether the server's sessions differ from the previous check
  /// (false on the first check and on a failed fetch).
  Future<bool> checkForChanges({
    Set<String> expected = const {},
    bool refreshDays = true,
  }) async {
    final ScheduleSnapshot latest;
    final List<ScheduledSlotDto> rows;
    try {
      rows = await _repo.getUpcoming(days: changeWindowDays);
      latest = ScheduleSnapshot.fromSlots(rows, _clock());
    } catch (_) {
      return false;
    }
    if (_disposed) return false;
    final firstFetch = !_hasUpcoming;
    _upcoming = [...rows]..sort((a, b) => a.start.compareTo(b.start));
    _hasUpcoming = true;
    final previous = _latest;
    _latest = latest;
    final serverChanged =
        previous != null &&
        _signature(
          diffSchedules(previous, latest, isOpen: (_) => true),
        ).isNotEmpty;
    final seen = _seen;
    if (seen == null) {
      _seen = latest;
      if (firstFetch || serverChanged) notifyListeners();
      return serverChanged;
    }
    _seen = seen.adopt(latest, expected);
    final changes = diffSchedules(_seen!, latest, isOpen: _isTaskOpen);
    final changed = _signature(changes) != _signature(_changes);
    _changes = changes;
    if (refreshDays && serverChanged) {
      await refresh();
    } else if (changed || serverChanged || firstFetch) {
      notifyListeners();
    }
    return serverChanged;
  }

  /// The user changed [taskIds]' sessions themselves: picked a time, finished,
  /// dropped or edited the task. Reloads the timeline and takes those tasks'
  /// new times as seen, so the banner never reports the user's own change
  /// back to them. Anything else that moved meanwhile is still reported.
  Future<void> userChanged(Set<String> taskIds) async {
    // Acting on a task answers any proposal for it.
    _proposed.removeAll(taskIds);
    await refresh();
    await checkForChanges(expected: taskIds, refreshDays: false);
  }

  /// The user has looked at [changes]: they become the new starting point.
  void acknowledgeChanges() {
    final latest = _latest;
    if (latest != null) _seen = latest;
    if (_changes.isEmpty) return;
    _changes = const [];
    notifyListeners();
  }

  static String _signature(List<ScheduleChange> changes) => [
    for (final c in changes)
      '${c.taskId}:${c.kind.name}:'
          '${c.after?.spans.map((s) => '${s.start}-${s.end}').join(',')}',
  ].join('|');

  String? _taskOfSlot(String slotId) {
    for (final day in _cache.values) {
      for (final s in day.bookedSlots) {
        if (s.slotId == slotId) return s.taskId;
      }
    }
    return null;
  }

  void clearError() {
    if (_error == null) return;
    _error = null;
    notifyListeners();
  }

  static String _key(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  /// Every cached session of [taskId], earliest first, across all loaded days.
  List<ScheduledSlotDto> cachedSlotsForTask(String taskId) => [
    for (final day in _cache.values)
      ...day.bookedSlots.where((s) => s.taskId == taskId),
  ]..sort((a, b) => a.start.compareTo(b.start));

  Future<List<SlotSuggestionDto>> suggestTimes(
    String taskId, {
    DateTime? from,
  }) => _repo.suggestTimes(taskId, from: from);

  static String _describe(Object e) {
    if (e is MoveConflict) return '$e';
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

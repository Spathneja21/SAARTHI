import 'package:flutter/foundation.dart';

import '../../api/api_client.dart';
import '../../api/dto/task_event_dto.dart';
import '../../api/dto/task_dto.dart';
import '../repositories/task_repository.dart';

/// The user's tasks, mirroring the server.
///
/// Replaces the old `DailyTaskStore`, which kept tasks in `SharedPreferences`
/// keyed by nothing but the device. Two consequences of the move are worth
/// knowing:
///
///   * There is no local `date` field any more. A task's day is decided by the
///     scheduler and read from `scheduled_slots`, so "which tasks are on
///     Tuesday" is a question for [ScheduleSlotStore], not this one.
///   * Mutations are `Future`s that await the server and adopt its response,
///     rather than synchronous list edits. Counters like
///     `procrastinationCount` are computed server-side, so guessing locally
///     would drift.
class TaskStore extends ChangeNotifier {
  TaskStore(this._repo);

  final TaskRepository _repo;

  List<TaskDto> _tasks = const [];
  bool _isLoading = false;
  String? _error;

  List<TaskDto> get tasks => _tasks;
  bool get isLoading => _isLoading;
  String? get error => _error;
  bool get hasLoaded => _hasLoaded;
  bool _hasLoaded = false;

  /// Tasks the scheduler has not placed yet.
  ///
  /// These need somewhere to live in the UI: a task exists the moment it is
  /// created but has no slot until "Plan my day" runs, and since the user no
  /// longer picks a day, it would otherwise be invisible.
  List<TaskDto> get unplanned => _tasks.where((t) => t.needsPlanning).toList();

  List<TaskDto> get active =>
      _tasks.where((t) => !t.status.isResolved).toList();

  List<TaskDto> get completed =>
      _tasks.where((t) => t.status == TaskStatus.completed).toList();

  /// How many finished tasks actually have a measured duration to compare
  /// against their estimate.
  ///
  /// This mirrors the filter in the backend's `build_behavior_profile`, which
  /// averages `actual_duration - estimated_duration` over completed tasks whose
  /// actual duration is set. The profile reports that average but never the
  /// size of the set it came from — and the average is seeded at `0.0`, so a
  /// user who ticks tasks off without ever pressing Start gets a confident
  /// "0 minutes out" from an empty list. Counting the same set here is what
  /// lets the Insights page tell "accurate" from "nothing measured".
  ///
  /// Keep in step with `services/analytics_service.py` if that filter changes.
  int get timedCompletedCount => _tasks
      .where(
        (t) =>
            t.status == TaskStatus.completed &&
            (t.actualDuration ?? 0) > 0 &&
            t.estimatedDuration > 0,
      )
      .length;

  TaskDto? byId(String id) {
    for (final t in _tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  Future<void> load() async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _tasks = await _repo.listTasks();
      _hasLoaded = true;
    } catch (e) {
      _error = _describe(e);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Create a task. Returns it on success, or null when the call failed —
  /// in which case [error] holds a message worth showing.
  /// Null on failure, with [error] set — or, when the chosen time was taken,
  /// with [lastConflict] set instead so the caller can offer alternatives.
  Future<TaskDto?> create(TaskCreateRequest request) async {
    _error = null;
    lastConflict = null;
    try {
      final created = await _repo.createTask(request);
      _tasks = [created, ..._tasks];
      notifyListeners();
      return created;
    } on MoveConflict catch (e) {
      lastConflict = e;
      return null;
    } catch (e) {
      _error = _describe(e);
      notifyListeners();
      return null;
    }
  }

  /// Set by [create] when a "do it at" time clashed with something.
  MoveConflict? lastConflict;

  /// Mark a task done.
  ///
  /// Note that `actualDuration` comes back null unless the task was actually
  /// started — see [start]. That is intentional on the server's part, not a bug
  /// to work around here.
  Future<bool> complete(String id) => _mutate(() => _repo.completeTask(id));

  /// Begin working on a task.
  ///
  /// This is the only path that produces a real `actualDuration`, because
  /// `startedAt` is stamped on entering `in_progress` and the duration is
  /// derived from it at completion. Without it the behaviour profile's
  /// estimation-accuracy figures stay permanently empty, which is why the UI
  /// offers "Start" and not only "Done".
  Future<bool> start(String id) {
    final current = byId(id);
    return _mutate(() => _repo.startTask(id, currentStatus: current?.status));
  }

  Future<bool> skip(String id) => _mutate(() => _repo.skipTask(id));

  Future<bool> postpone(String id) => _mutate(() => _repo.postponeTask(id));

  /// "Let Saarthi handle it" — see [TaskRepository.rescheduleWithReason].
  /// The task comes back as a draft, so the caller should plan it again.
  Future<bool> rescheduleWithReason(String id, RescheduleReason reason) =>
      _mutate(() async => (await _repo.rescheduleWithReason(id, reason)).task);

  /// A new deadline; the task goes back to the planner (see
  /// [TaskRepository.rescheduleDeadline]).
  Future<bool> rescheduleDeadline(String id, DateTime deadline) =>
      _mutate(() async => (await _repo.rescheduleDeadline(id, deadline)).task);

  /// Some of it is done; [remainingMinutes] is what's left. See
  /// [TaskRepository.markPartlyDone].
  Future<bool> markPartlyDone(String id, int remainingMinutes) {
    final current = byId(id)?.status ?? TaskStatus.inProgress;
    return _mutate(
      () => _repo.markPartlyDone(
        id,
        current: current,
        remainingMinutes: remainingMinutes,
      ),
    );
  }

  /// Pins the task at [start]. Throws [MoveConflict] (not caught here, so the
  /// caller can offer another time) when the slot is taken.
  Future<void> moveTo(String id, DateTime start) async {
    _error = null;
    final updated = (await _repo.moveTo(id, start)).task;
    _tasks = _tasks.map((t) => t.id == updated.id ? updated : t).toList();
    notifyListeners();
  }

  /// Drops the task. Returns the server's question when it needs an answer
  /// first ("added by mistake?"), null when done. A mistaken task is deleted
  /// by the server, so the list is reloaded rather than patched.
  Future<String?> abandon(String id, {bool? mistaken}) async {
    _error = null;
    try {
      final result = await _repo.abandon(id, mistaken: mistaken);
      if (result.question != null) return result.question;
      await load();
      return null;
    } catch (e) {
      _error = _describe(e);
      notifyListeners();
      rethrow;
    }
  }

  /// Fetch one task's history.
  ///
  /// Returned rather than held on the store: history is read in a sheet, for
  /// one task at a time, and caching it would mean invalidating it on every
  /// transition for no benefit.
  Future<List<TaskEventDto>> history(String id) => _repo.getHistory(id);

  Future<bool> update(String id, TaskUpdateRequest request) =>
      _mutate(() => _repo.updateTask(id, request));

  Future<bool> delete(String id) async {
    _error = null;
    try {
      await _repo.deleteTask(id);
      _tasks = _tasks.where((t) => t.id != id).toList();
      notifyListeners();
      return true;
    } catch (e) {
      _error = _describe(e);
      notifyListeners();
      return false;
    }
  }

  /// Run a repository call that returns the task's new server state, then swap
  /// the local copy for it.
  Future<bool> _mutate(Future<TaskDto> Function() action) async {
    _error = null;
    try {
      final updated = await action();
      _tasks = _tasks.map((t) => t.id == updated.id ? updated : t).toList();
      notifyListeners();
      return true;
    } catch (e) {
      _error = _describe(e);
      notifyListeners();
      return false;
    }
  }

  /// Clear cached tasks — called on sign-out.
  ///
  /// Necessary because the previous local-storage keys were not namespaced by
  /// user, so signing in as someone else on the same device showed the previous
  /// person's data.
  void clear() {
    _tasks = const [];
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

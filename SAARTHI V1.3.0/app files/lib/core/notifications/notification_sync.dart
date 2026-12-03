import 'dart:async';

import 'package:flutter/widgets.dart';

import '../api/backend_time.dart';
import '../api/dto/notification_dto.dart';
import '../data/repositories/notification_repository.dart';
import '../data/repositories/schedule_repository.dart';
import '../data/stores/notification_inbox_store.dart';
import '../data/stores/schedule_slot_store.dart';
import '../data/stores/task_store.dart';
import 'notification_planner.dart';
import 'notification_prefs.dart';
import 'notification_service.dart';

/// Keeps the reminders on the device matching the user's schedule.
///
/// Whenever tasks, slots or preferences change — and whenever the app comes
/// back to the foreground — it fetches the coming week, runs the planner and
/// replaces every pending reminder with the result. Replacing wholesale, rather
/// than patching, is what keeps it simple: the planner is pure, so the newest
/// plan is always the right one.
class NotificationSync with WidgetsBindingObserver {
  NotificationSync({
    required NotificationService service,
    required ScheduleRepository schedule,
    required TaskStore tasks,
    required ScheduleSlotStore slots,
    required NotificationPrefsStore prefs,
    required bool Function() isSignedIn,
    NotificationRepository? notifications,
    NotificationInboxStore? inbox,
    DateTime Function() clock = istNow,
    this.debounce = const Duration(seconds: 2),
  }) : _service = service,
       _schedule = schedule,
       _tasks = tasks,
       _slots = slots,
       _prefs = prefs,
       _isSignedIn = isSignedIn,
       _notifications = notifications,
       _inbox = inbox,
       _clock = clock;

  final NotificationService _service;
  final ScheduleRepository _schedule;
  final TaskStore _tasks;
  final ScheduleSlotStore _slots;
  final NotificationPrefsStore _prefs;
  final bool Function() _isSignedIn;

  /// The server's own notifications (deadline reminders). Optional so the sync
  /// still works against a backend without them.
  final NotificationRepository? _notifications;

  /// Refreshed on every sync, so the bell's count follows the schedule.
  final NotificationInboxStore? _inbox;
  final DateTime Function() _clock;

  /// Several stores often change together (planning updates both tasks and
  /// slots); waiting this long collapses them into one sync.
  final Duration debounce;

  Timer? _pending;
  bool _running = false;
  bool _again = false;

  /// How many reminders the last sync left pending, for Settings.
  int lastScheduled = 0;

  void start() {
    _tasks.addListener(_changed);
    _slots.addListener(_changed);
    _prefs.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    _changed();
  }

  void dispose() {
    _pending?.cancel();
    _tasks.removeListener(_changed);
    _slots.removeListener(_changed);
    _prefs.removeListener(_changed);
    WidgetsBinding.instance.removeObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Coming back is when "now" has moved on and the server may have changed
    // underneath (planned on another device, say).
    if (state == AppLifecycleState.resumed) _changed();
  }

  void _changed() {
    _pending?.cancel();
    _pending = Timer(debounce, syncNow);
  }

  /// Replans now. A sync asked for while one is running runs once more after
  /// it, so the last change is never lost.
  Future<void> syncNow() async {
    _pending?.cancel();
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      await _sync();
    } finally {
      _running = false;
      if (_again) {
        _again = false;
        unawaited(syncNow());
      }
    }
  }

  Future<void> _sync() async {
    if (!_isSignedIn()) {
      // Signed out: nothing of the previous user's may fire for the next one,
      // snoozed reminders included.
      await _service.clearAll();
      _inbox?.clear();
      lastScheduled = 0;
      return;
    }

    // The launch's first sync takes the "what changed" starting point before
    // the load below. That load is when the server applies every stretch that
    // built up while the app was closed; a starting point taken after it
    // would quietly absorb them.
    if (!_slots.hasBaseline) await _slots.checkForChanges(refreshDays: false);

    // First, so the server has caught up (completion checks, auto-stretches)
    // before the schedule below is read.
    final inboxBefore = _inboxSignature();
    await _inbox?.load();
    // That load is also when the server stretches an unanswered session and
    // re-plans everything around it, so look for what moved now.
    final moved = await _slots.checkForChanges();
    // Stretches and holds change task statuses too (in progress, on hold),
    // which "Needs attention" reads. Only when something did change: the
    // reload notifies, which schedules another sync, which must find nothing
    // new and stop there.
    if (moved || _inboxSignature() != inboxBefore) await _tasks.load();

    final List<PlannedNotification> planned;
    try {
      final slots = await _schedule.getUpcoming();
      planned = planNotifications(
        // A proposed time isn't the user's plan until they keep it.
        slots: [
          for (final s in slots)
            if (!_slots.isProposed(s.taskId)) s,
        ],
        tasks: _tasks.tasks,
        prefs: _prefs.prefs,
        now: _clock(),
        serverReminders: await _serverReminders(),
      );
    } catch (e) {
      // Offline or the server is down: keep what is already scheduled, which
      // is still right more often than an empty set would be.
      debugPrint('Reminders not refreshed: $e');
      return;
    }
    await _service.replaceAll(planned);
    lastScheduled = planned.length;
  }

  String _inboxSignature() => [
    for (final n in _inbox?.due ?? const <ServerNotificationDto>[])
      '${n.id}:${n.status.wire}:${n.response}:${n.dueAt}:${n.title}',
  ].join('|');

  /// Null when the server can't say (offline, or an older backend without
  /// `/notifications`): the planner then falls back to its own deadline
  /// warnings rather than showing none.
  Future<List<ServerNotificationDto>?> _serverReminders() async {
    final repo = _notifications;
    if (repo == null) return null;
    try {
      return await repo.list(NotificationScope.upcoming);
    } catch (e) {
      debugPrint('Server reminders unavailable: $e');
      return null;
    }
  }
}

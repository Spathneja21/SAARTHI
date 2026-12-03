import 'dart:async';

import 'package:flutter/widgets.dart';

import '../api/backend_time.dart';
import '../api/dto/commitment_dto.dart';
import '../data/stores/commitment_store.dart';
import 'calendar_prefs.dart';
import 'calendar_source.dart';
import 'calendar_sync.dart';

/// Keeps the user's calendar blocks on the server in step with the phone's
/// calendar (Google Calendar, iCloud, Outlook: whatever the phone syncs), so
/// the planner works around those events. Read only: the calendar is never
/// changed.
///
/// Only times are saved, as one-time commitments titled
/// [FixedCommitmentDto.calendarBlockTitle]; event titles stay on the phone
/// and are put back for display through [CommitmentStore.calendarTitleOf].
///
/// Syncs when commitments first load after sign-in, when the app comes back
/// to the front (at most every 10 minutes), and when the user changes the
/// chosen calendars or taps "Sync now".
class CalendarSyncStore extends ChangeNotifier {
  CalendarSyncStore({
    required this.source,
    required CommitmentStore commitments,
    required this.currentUid,
    CalendarPrefsRepository? prefs,
    DateTime Function()? nowIst,
  }) : _commitments = commitments,
       _prefsRepo = prefs ?? CalendarPrefsRepository(),
       _nowIst = nowIst ?? istNow {
    _commitments.calendarTitleOf = _titleOf;
  }

  final CalendarSource source;
  final CommitmentStore _commitments;
  final CalendarPrefsRepository _prefsRepo;
  final String? Function() currentUid;
  final DateTime Function() _nowIst;

  static const staleAfter = Duration(minutes: 10);

  CalendarPrefs _prefs = const CalendarPrefs();
  String? _uid;
  CalendarAccess? _access;
  List<DeviceCalendarInfo> _calendars = const [];
  Map<String, String> _titles = const {};
  bool _syncing = false;
  bool _syncAgain = false;
  DateTime? _lastSynced;
  String? _error;
  AppLifecycleListener? _lifecycle;

  bool get paired => _prefs.paired;
  Set<String> get calendarIds => _prefs.calendarIds;

  /// Null until checked.
  CalendarAccess? get access => _access;
  List<DeviceCalendarInfo> get calendars => _calendars;
  bool get syncing => _syncing;
  DateTime? get lastSynced => _lastSynced;
  String? get error => _error;

  /// Starts listening for sign-ins and for the app coming back to the front.
  void start() {
    _commitments.addListener(_onCommitments);
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(syncIfStale()));
    _onCommitments();
  }

  @override
  void dispose() {
    _commitments.removeListener(_onCommitments);
    _lifecycle?.dispose();
    super.dispose();
  }

  String? _titleOf(FixedCommitmentDto c) =>
      c.specificDate == null ? null : _titles[commitmentKey(c)];

  /// Commitments loading means someone signed in; clearing means signed out.
  void _onCommitments() {
    if (!_commitments.hasLoaded) {
      if (_uid != null) {
        _uid = null;
        _prefs = const CalendarPrefs();
        _titles = const {};
        _calendars = const [];
        _lastSynced = null;
        _error = null;
        notifyListeners();
      }
      return;
    }
    final uid = currentUid();
    if (uid == null || uid == _uid) return;
    _uid = uid;
    unawaited(_startFor(uid));
  }

  Future<void> _startFor(String uid) async {
    final prefs = await _prefsRepo.load(uid);
    if (_uid != uid) return;
    _prefs = prefs;
    notifyListeners();
    if (prefs.paired) await sync();
  }

  Future<void> _savePrefs(CalendarPrefs next) async {
    _prefs = next;
    notifyListeners();
    final uid = _uid ?? currentUid();
    if (uid != null) await _prefsRepo.save(uid, next);
  }

  /// Asks for calendar access (the system prompt, the first time) and, once
  /// given, switches pairing on with each account's main calendar chosen.
  Future<CalendarAccess> pair() async {
    _error = null;
    _access = await source.requestAccess();
    if (_access != CalendarAccess.granted) {
      notifyListeners();
      return _access!;
    }
    _calendars = await source.calendars();
    final ids = {
      for (final id in _prefs.calendarIds)
        if (_calendars.any((c) => c.id == id)) id,
    };
    await _savePrefs(
      _prefs.copyWith(
        paired: true,
        calendarIds: ids.isEmpty ? defaultCalendarIds(_calendars) : ids,
      ),
    );
    await sync();
    return _access!;
  }

  /// Switches pairing off and deletes every calendar block, past ones too:
  /// the privacy policy promises the times go when pairing does.
  Future<bool> unpair() async {
    await _savePrefs(_prefs.copyWith(paired: false));
    _titles = const {};
    _lastSynced = null;
    final ok = await _commitments.applyCalendarChanges(
      deleteIds: [for (final c in _commitments.calendarBlocks) c.id],
    );
    _error = ok ? null : _commitments.error;
    notifyListeners();
    return ok;
  }

  /// Re-reads the access state and the phone's calendars, for Settings.
  Future<void> refreshCalendars() async {
    _access = await source.access();
    _calendars = _access == CalendarAccess.granted
        ? await source.calendars()
        : const [];
    notifyListeners();
  }

  Future<void> setCalendar(String id, bool on) async {
    final ids = {..._prefs.calendarIds};
    on ? ids.add(id) : ids.remove(id);
    await _savePrefs(_prefs.copyWith(calendarIds: ids));
    await sync();
  }

  Future<void> syncIfStale() async {
    final last = _lastSynced;
    if (last != null && DateTime.now().difference(last) < staleAfter) return;
    await sync();
  }

  /// Reads the chosen calendars and brings the server's blocks in line.
  /// A call while one is running queues one more run after it.
  Future<void> sync() async {
    if (_syncing) {
      _syncAgain = true;
      return;
    }
    if (!_prefs.paired || !_commitments.hasLoaded || currentUid() == null) {
      return;
    }
    _syncing = true;
    _error = null;
    notifyListeners();
    try {
      _access = await source.access();
      if (_access != CalendarAccess.granted) return;

      final now = _nowIst();
      // Midnight IST, as an instant, a fortnight back: titles for the recent
      // past too, so last week's blocks still read "Lab", not "Busy".
      final from = DateTime.utc(
        now.year,
        now.month,
        now.day - calendarKeepPastDays,
      ).subtract(istOffset);
      final to = DateTime.utc(
        now.year,
        now.month,
        now.day + calendarSyncDays,
      ).subtract(istOffset);
      final events = await source.events(from, to, _prefs.calendarIds);

      _titles = {
        for (final b in busyBlocksFrom(
          events,
          nowIst: now,
          pastDays: calendarKeepPastDays,
        ))
          b.key: b.label,
      };
      _commitments.titlesChanged();

      final plan = planCalendarSync(
        wanted: busyBlocksFrom(events, nowIst: now),
        saved: _commitments.calendarBlocks,
        nowIst: now,
      );
      final ok = await _commitments.applyCalendarChanges(
        create: [for (final b in plan.create) b.toRequest()],
        deleteIds: plan.deleteIds,
      );
      if (ok) {
        _lastSynced = DateTime.now();
      } else {
        _error = _commitments.error;
      }
    } catch (e) {
      _error = "Couldn't read your calendar. Try again in a moment.";
    } finally {
      _syncing = false;
      notifyListeners();
      if (_syncAgain) {
        _syncAgain = false;
        unawaited(sync());
      }
    }
  }
}

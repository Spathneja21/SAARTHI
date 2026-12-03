import '../../api/api_client.dart';
import '../../api/backend_time.dart';
import '../../api/dto/commitment_dto.dart';
import '../../api/dto/slot_dto.dart';
import 'task_repository.dart' show MoveConflict;

/// The calendar side of the backend: fixed commitments, scheduled slots, and
/// the CP-SAT planner.
class ScheduleRepository {
  ScheduleRepository(this._api);

  final ApiClient _api;

  // ── Fixed commitments ──────────────────────────────────────────────────────

  Future<List<FixedCommitmentDto>> listCommitments() async {
    final data = await _api.get('/schedule/commitments') as List<dynamic>;
    return data
        .map((e) => FixedCommitmentDto.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<FixedCommitmentDto> createCommitment(
    FixedCommitmentCreateRequest request,
  ) async {
    final data =
        await _api.post('/schedule/commitments', body: request.toJson())
            as Map<String, dynamic>;
    return FixedCommitmentDto.fromJson(data);
  }

  /// Soft-deletes the commitment. Deleting one that is already gone returns 404.
  Future<void> deleteCommitment(String id) =>
      _api.delete('/schedule/commitments/$id');

  // ── The day's schedule ─────────────────────────────────────────────────────

  /// Booked slots and free gaps for one day.
  ///
  /// [day] is interpreted as an IST calendar date; only the date part is sent.
  Future<DayScheduleDto> getDaySchedule(DateTime day) async {
    final date =
        '${day.year.toString().padLeft(4, '0')}-'
        '${day.month.toString().padLeft(2, '0')}-'
        '${day.day.toString().padLeft(2, '0')}';
    final data =
        await _api.get('/schedule/day', query: {'date': date})
            as Map<String, dynamic>;
    return DayScheduleDto.fromJson(data);
  }

  /// Every session still to finish in the next [days] days (1-14), earliest
  /// first — including one already under way. Reminders are scheduled from
  /// this, a week at a time.
  Future<List<ScheduledSlotDto>> getUpcoming({int days = 7}) async {
    final data =
        await _api.get('/schedule/upcoming', query: {'days': '$days'})
            as List<dynamic>;
    return data
        .map((e) => ScheduledSlotDto.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  // ── Planning ───────────────────────────────────────────────────────────────

  /// Run the CP-SAT scheduler.
  ///
  /// With no [taskIds] it plans every pending task the user has (anything in
  /// draft, scheduled, postponed or partially-done). Existing AI-placed slots
  /// for the replanned tasks are superseded.
  ///
  /// The result carries no slot ids — call [getDaySchedule] afterwards if you
  /// need them, for instance to let the user drag a block.
  ///
  /// Always check `dropped` and surface it: those are tasks the solver could not
  /// fit, and letting them vanish silently is worse than saying so.
  ///
  /// [notBefore] keeps the run from placing anything earlier (Postpone, Skip);
  /// pair it with [taskIds], or every pending task is pushed back with it.
  Future<CpsatResultDto> planSchedule({
    List<String>? taskIds,
    DateTime? notBefore,
  }) async {
    final body = <String, Object>{
      'task_ids': ?taskIds,
      if (notBefore != null) 'not_before': formatBackendTime(notBefore),
    };
    final data =
        await _api.post('/schedule/cpsat', body: body.isEmpty ? null : body)
            as Map<String, dynamic>;
    return CpsatResultDto.fromJson(data);
  }

  /// The best free times for a task, best first, from [from]'s day (today
  /// when null).
  ///
  /// Anything that has already started, or starts within 15 minutes, is
  /// dropped here rather than trusted to the server: the suggest route can
  /// return the start of a free gap that is already behind us. [now] is for
  /// tests.
  Future<List<SlotSuggestionDto>> suggestTimes(
    String taskId, {
    DateTime? from,
    DateTime? now,
  }) async {
    final data =
        await _api.get(
              '/schedule/suggest/$taskId',
              query: from == null ? null : {'date': _date(from)},
            )
            as Map<String, dynamic>;
    final earliest = (now ?? istNow()).add(const Duration(minutes: 15));
    final dayStart = from == null
        ? earliest
        : DateTime(from.year, from.month, from.day);
    final floor = dayStart.isAfter(earliest) ? dayStart : earliest;
    return (data['suggestions'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(SlotSuggestionDto.fromJson)
        .where((s) => !s.start.isBefore(floor))
        .toList();
  }

  static String _date(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  /// Book a specific slot by hand. Throws [ApiException] with 409 on an overlap.
  Future<String> bookSlot({
    required String taskId,
    required DateTime start,
    required DateTime end,
  }) async {
    final data =
        await _api.post(
              '/schedule/book',
              body: {
                'task_id': taskId,
                'slot_start': formatBackendTime(start),
                'slot_end': formatBackendTime(end),
              },
            )
            as Map<String, dynamic>;
    return data['slot_id'] as String;
  }

  /// Record that the user moved a slot, and update it.
  ///
  /// This is also a reinforcement-learning signal: the backend stores the
  /// suggested time alongside the chosen one, and a nightly job turns the
  /// eventual outcome into a reward that biases future slot scoring. So moving a
  /// block is not just an edit — it is how the scheduler learns this user's
  /// preferences.
  ///
  /// The moved session is pinned: the planner leaves it where the user put
  /// it. Throws [MoveConflict] when the new time clashes with something.
  Future<void> moveSlot({
    required String slotId,
    required DateTime newStart,
    required DateTime newEnd,
  }) async {
    try {
      await _api.post(
        '/schedule/preference/move',
        body: {
          'slot_id': slotId,
          'new_start': formatBackendTime(newStart),
          'new_end': formatBackendTime(newEnd),
        },
      );
    } on ApiException catch (e) {
      final detail = e.body is Map ? (e.body as Map)['detail'] : null;
      if (e.statusCode == 409 && detail is Map) {
        throw MoveConflict([
          for (final c in (detail['conflicts'] as List<dynamic>? ?? const []))
            if (c is Map) (c['title'] ?? 'something else').toString(),
        ]);
      }
      rethrow;
    }
  }

  /// Wipe every scheduled slot for the user. Tasks themselves are untouched.
  Future<int> clearAllSlots() async {
    final data = await _api.delete('/schedule/slots') as Map<String, dynamic>?;
    return (data?['deleted'] as int?) ?? 0;
  }
}

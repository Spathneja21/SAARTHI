import '../../api/api_client.dart';
import '../../api/backend_time.dart';
import '../../api/dto/task_event_dto.dart';
import '../../api/dto/task_dto.dart';

/// Everything the app does with tasks, over the AURA backend.
///
/// The server is the source of truth: no local mutation happens here, and every
/// method returns the server's view of the task after the change. Callers should
/// replace their local copy with what comes back rather than assuming what the
/// change did — counters such as `procrastinationCount` are computed server-side.
class TaskRepository {
  TaskRepository(this._api);

  final ApiClient _api;

  Future<List<TaskDto>> listTasks() async {
    final data = await _api.get('/tasks') as List<dynamic>;
    return data
        .map((e) => TaskDto.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<TaskDto> getTask(String id) async {
    final data = await _api.get('/tasks/$id') as Map<String, dynamic>;
    return TaskDto.fromJson(data);
  }

  /// Throws [MoveConflict] when the request's `fixedStart` is already taken;
  /// nothing is saved in that case.
  Future<TaskDto> createTask(TaskCreateRequest request) async {
    try {
      final data =
          await _api.post('/tasks', body: request.toJson())
              as Map<String, dynamic>;
      return TaskDto.fromJson(data);
    } on ApiException catch (e) {
      throw _conflictOr(e);
    }
  }

  /// A 409 with the server's `conflicts` list becomes a [MoveConflict].
  static Object _conflictOr(ApiException e) {
    final detail = e.body is Map ? (e.body as Map)['detail'] : null;
    if (e.statusCode == 409 && detail is Map) {
      return MoveConflict([
        for (final c in (detail['conflicts'] as List<dynamic>? ?? const []))
          if (c is Map) (c['title'] ?? 'something else').toString(),
      ]);
    }
    return e;
  }

  Future<TaskDto> updateTask(String id, TaskUpdateRequest request) async {
    if (request.isEmpty) {
      // The backend answers 422 for an empty patch; failing here avoids a
      // pointless round trip and gives a clearer message.
      throw ApiException(422, 'No fields to update.');
    }
    final data =
        await _api.patch('/tasks/$id', body: request.toJson())
            as Map<String, dynamic>;
    return TaskDto.fromJson(data);
  }

  Future<void> deleteTask(String id) => _api.delete('/tasks/$id');

  /// Mark a task done.
  ///
  /// Goes through the dedicated endpoint rather than a status transition,
  /// because the state machine forbids `draft -> completed` and the server walks
  /// the intermediate steps itself. It also decides whether a real duration can
  /// be recorded: a task that was never actually started keeps a null
  /// `actualDuration` instead of a fabricated zero.
  ///
  /// Idempotent — completing an already-completed task returns it unchanged.
  Future<TaskDto> completeTask(String id) async {
    final data = await _api.post('/tasks/$id/complete') as Map<String, dynamic>;
    return TaskDto.fromJson(data);
  }

  /// Push a task out. Increments `procrastinationCount` server-side.
  Future<TaskDto> postponeTask(String id) async {
    final data = await _api.post('/tasks/$id/postpone') as Map<String, dynamic>;
    return TaskDto.fromJson(data);
  }

  /// Skip a task. Increments both `skipCount` and `procrastinationCount`.
  Future<TaskDto> skipTask(String id) async {
    final data = await _api.post('/tasks/$id/skip') as Map<String, dynamic>;
    return TaskDto.fromJson(data);
  }

  /// Move a task to an explicit status.
  ///
  /// Low-level: the server rejects illegal transitions with 422. Prefer
  /// [completeTask], [postponeTask] and [skipTask]. The one case that needs
  /// this is starting work — see [startTask].
  Future<TaskDto> transition(String id, TaskStatus to, {String? reason}) async {
    final data =
        await _api.patch(
              '/tasks/$id/transition',
              body: {'to_status': to.wire, 'reason': ?reason},
            )
            as Map<String, dynamic>;
    return TaskDto.fromJson(data);
  }

  /// Begin working on a task, moving it to `in_progress`.
  ///
  /// This is the *only* way the system ever learns how long a task really took.
  /// `started_at` is stamped on entering `in_progress`, and `actualDuration` is
  /// derived from it on completion; without a start there is nothing to measure,
  /// so `avg_estimation_error_minutes` in the behaviour profile stays empty.
  ///
  /// A `draft` task cannot go straight to `in_progress`, so schedule it first.
  Future<TaskDto> startTask(String id, {TaskStatus? currentStatus}) async {
    if (currentStatus == TaskStatus.draft) {
      await transition(id, TaskStatus.scheduled);
    }
    return transition(id, TaskStatus.inProgress);
  }

  /// "Let Saarthi handle it": frees the task's time and sends it back to the
  /// planner, recording why. The reason is a learning signal for the slot
  /// model: `notFeeling` costs that hour -5, `unknown` -2.5, `newTask` nothing.
  ///
  /// The task comes back as a draft; plan it again to give it a new time.
  Future<RescheduleResult> rescheduleWithReason(
    String id,
    RescheduleReason reason,
  ) => _reschedule(id, {'reason': reason.wire});

  /// Pins the task at [start] (an IST wall clock). The planner never moves a
  /// pinned task. Throws [MoveConflict] when that time is already taken.
  Future<RescheduleResult> moveTo(String id, DateTime start) =>
      _reschedule(id, {'new_start': formatBackendTime(start)});

  /// A new deadline. The server sends the task back to the planner (draft)
  /// with no penalty; plan it again to give it a time.
  Future<RescheduleResult> rescheduleDeadline(String id, DateTime deadline) =>
      _reschedule(id, {'deadline': formatBackendTime(deadline)});

  /// Some of it is done: moves the task to `partially_done`, walking the
  /// state machine from [current] (the server allows partly done only from
  /// in progress), then sets [remainingMinutes] as its length. The planner
  /// places `partially_done` tasks, and a plan run marks it scheduled again.
  ///
  /// The order matters: changing the length of a *scheduled* task sends it
  /// back to draft, which can't reach partly done without a fake start.
  Future<TaskDto> markPartlyDone(
    String id, {
    required TaskStatus current,
    required int remainingMinutes,
  }) async {
    final steps = switch (current) {
      TaskStatus.partiallyDone => const <TaskStatus>[],
      TaskStatus.inProgress => const [TaskStatus.partiallyDone],
      TaskStatus.paused || TaskStatus.scheduled => const [
        TaskStatus.inProgress,
        TaskStatus.partiallyDone,
      ],
      TaskStatus.draft || TaskStatus.postponed || TaskStatus.skipped => const [
        TaskStatus.scheduled,
        TaskStatus.inProgress,
        TaskStatus.partiallyDone,
      ],
      TaskStatus.completed || TaskStatus.abandoned => throw StateError(
        'A ${current.wire} task cannot be partly done.',
      ),
    };
    for (final step in steps) {
      await transition(id, step, reason: 'partly done');
    }
    return updateTask(
      id,
      TaskUpdateRequest(estimatedDuration: remainingMinutes),
    );
  }

  Future<RescheduleResult> _reschedule(
    String id,
    Map<String, Object?> body,
  ) async {
    try {
      final data =
          await _api.post('/tasks/$id/reschedule', body: body)
              as Map<String, dynamic>;
      return RescheduleResult(
        TaskDto.fromJson(data['task'] as Map<String, dynamic>),
        penalty: (data['penalty'] as num?)?.toDouble() ?? 0,
        needsPlanning: data['next'] == '/schedule/cpsat',
      );
    } on ApiException catch (e) {
      throw _conflictOr(e);
    }
  }

  /// Drop a task for good. Within 15 minutes of adding it the server first
  /// asks whether it was a mistake: the result then has a [AbandonResult.question]
  /// and nothing has changed; call again with [mistaken] answered.
  Future<AbandonResult> abandon(String id, {bool? mistaken}) async {
    final data =
        await _api.post('/tasks/$id/abandon', body: {'mistaken': ?mistaken})
            as Map<String, dynamic>;
    if (data['needs_answer'] == true) {
      return AbandonResult.question(data['question'] as String);
    }
    final task = data['task'];
    return AbandonResult.done(
      task is Map<String, dynamic> ? TaskDto.fromJson(task) : null,
    );
  }

  /// A task's transition history, newest first.
  ///
  /// The server returns oldest-first; reversed here so callers do not each
  /// have to remember to, and because every display of this is a feed.
  Future<List<TaskEventDto>> getHistory(String id) async {
    final data = await _api.get('/tasks/$id/history') as List<dynamic>;
    final events =
        data.cast<Map<String, dynamic>>().map(TaskEventDto.fromJson).toList()
          ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    return events;
  }
}

/// Why a task is being moved, for "let Saarthi handle it" (intents.md).
enum RescheduleReason {
  /// Something else came up at that time. No penalty.
  newTask('new_task'),

  /// The user didn't feel like it then. That hour scores -5 for this kind of task.
  notFeeling('not_feeling'),

  /// No reason given. -2.5.
  unknown('unknown');

  const RescheduleReason(this.wire);
  final String wire;
}

class RescheduleResult {
  const RescheduleResult(
    this.task, {
    this.penalty = 0,
    this.needsPlanning = false,
  });

  final TaskDto task;
  final double penalty;

  /// The task went back to the planner and needs a plan run to get a time.
  final bool needsPlanning;
}

/// The chosen time is already taken; [clashesWith] names what is there.
class MoveConflict implements Exception {
  const MoveConflict(this.clashesWith);
  final List<String> clashesWith;

  @override
  String toString() => clashesWith.isEmpty
      ? 'That time is already taken.'
      : 'That time clashes with ${clashesWith.join(', ')}.';
}

class AbandonResult {
  const AbandonResult.question(String this.question) : task = null;
  const AbandonResult.done(this.task) : question = null;

  /// Set when the server needs an answer first ("added by mistake?").
  final String? question;
  final TaskDto? task;
}

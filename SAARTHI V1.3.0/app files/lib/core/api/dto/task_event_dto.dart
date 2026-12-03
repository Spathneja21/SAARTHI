import '../backend_time.dart';
import 'task_dto.dart';

/// One entry in a task's history — a row of the backend's `task_events`.
///
/// The server records these on every transition, so this is the only account
/// of what actually happened to a task: when it was started, how often it was
/// pushed, what state each move came from. The counters on `TaskDto`
/// (`procrastinationCount`, `rescheduleCount`, `skipCount`) are the totals;
/// this is the working.
class TaskEventDto {
  const TaskEventDto({
    required this.eventType,
    required this.occurredAt,
    this.fromStatus,
    this.toStatus,
  });

  /// The backend's own label for the event, e.g. `created`, `postponed`.
  final String eventType;

  final DateTime occurredAt;

  /// Null on the first event, which comes from nowhere.
  final TaskStatus? fromStatus;
  final TaskStatus? toStatus;

  factory TaskEventDto.fromJson(Map<String, dynamic> json) => TaskEventDto(
        eventType: json['event_type'] as String? ?? 'unknown',
        occurredAt: parseBackendTime(json['occurred_at'] as String),
        fromStatus: _status(json['from_status']),
        toStatus: _status(json['to_status']),
      );

  /// `hour_of_day` and `day_of_week` are deliberately not parsed: they are
  /// redundant with `occurred_at` and exist for the ML feature set, not for
  /// display.
  static TaskStatus? _status(Object? wire) {
    if (wire is! String || wire.isEmpty) return null;
    return TaskStatus.fromWire(wire);
  }

  /// Sentence-cased event name, for a list that reads as prose.
  ///
  /// The backend writes `task_${status}` — `task_completed`, not `completed`
  /// (`services/task_service.py` builds it as `f"task_{to_status.value}"`, and
  /// creation as the literal `"task_created"`). The prefix is stripped here
  /// rather than baked into every case, so this keeps working if the backend
  /// ever drops it.
  ///
  /// Anything unrecognised is tidied rather than hidden: an event type added
  /// server-side later should show up as an odd-looking row, not vanish.
  String get label {
    final kind = eventType.startsWith('task_')
        ? eventType.substring('task_'.length)
        : eventType;
    return switch (kind) {
      'created' => 'Created',
      'draft' => 'Drafted',
      'scheduled' => 'Scheduled',
      'in_progress' => 'Started',
      'paused' => 'Paused',
      'completed' => 'Completed',
      'partially_done' => 'Partly done',
      'postponed' => 'Postponed',
      'skipped' => 'Skipped',
      'abandoned' => 'Abandoned',
      _ => _sentenceCase(kind),
    };
  }

  static String _sentenceCase(String wire) {
    final words = wire.replaceAll('_', ' ').trim();
    if (words.isEmpty) return 'Updated';
    return words[0].toUpperCase() + words.substring(1);
  }
}

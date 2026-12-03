import '../backend_time.dart';

/// What a voice command asks for. Mirrors `VoiceIntent` in the backend's
/// `schemas/schemas.py`.
enum VoiceIntent {
  addTask('add_task'),
  deleteTask('delete_task'),
  completeTask('complete_task'),
  showTasks('show_tasks'),
  rescheduleTask('reschedule_task'),
  unknown('unknown');

  const VoiceIntent(this.wire);
  final String wire;

  /// Intents that act on an existing task, so need a match to act on.
  bool get needsTask =>
      this == deleteTask || this == completeTask || this == rescheduleTask;

  static VoiceIntent fromWire(String value) => VoiceIntent.values.firstWhere(
        (e) => e.wire == value,
        orElse: () => VoiceIntent.unknown,
      );
}

/// One of the user's tasks that a spoken name might refer to.
class VoiceTaskMatch {
  const VoiceTaskMatch({
    required this.taskId,
    required this.title,
    required this.score,
  });

  final String taskId;
  final String title;

  /// 0-1; 1 is an exact match. Close scores mean the user should choose.
  final double score;

  factory VoiceTaskMatch.fromJson(Map<String, dynamic> json) => VoiceTaskMatch(
        taskId: json['task_id'] as String,
        title: json['title'] as String,
        score: (json['score'] as num).toDouble(),
      );
}

/// The words as spoken, before resolving — "friday", "3 PM", "high" — so the
/// confirm card can show what was heard beside what it was taken to mean.
class VoiceHeard {
  const VoiceHeard({this.date, this.time, this.deadline, this.priority});

  final String? date;
  final String? time;
  final String? deadline;
  final String? priority;

  factory VoiceHeard.fromJson(Map<String, dynamic> json) => VoiceHeard(
        date: json['date'] as String?,
        time: json['time'] as String?,
        deadline: json['deadline'] as String?,
        priority: json['priority'] as String?,
      );
}

/// Response of `POST /voice/parse`: the backend's reading of one command.
///
/// Nothing has been changed when this arrives. The app shows it for the user
/// to confirm, then applies it through the ordinary task endpoints.
class VoiceParseResult {
  const VoiceParseResult({
    required this.intent,
    required this.rawText,
    required this.heard,
    required this.matches,
    required this.reply,
    this.taskName,
    this.durationMinutes,
    this.priority,
    this.deadline,
    this.spokenAt,
    this.day,
  });

  final VoiceIntent intent;
  final String rawText;
  final String? taskName;
  final int? durationMinutes;

  /// Already on the app's 1-5 scale.
  final int? priority;

  /// IST wall clock, ready for the task editor.
  final DateTime? deadline;

  /// A start time the user named that is not the deadline ("on Monday at 5,
  /// before Wednesday"). The app has no start field, so it is only shown.
  final DateTime? spokenAt;

  /// The day "show my tasks for …" asked about.
  final DateTime? day;

  final VoiceHeard heard;

  /// Best first. Empty unless [intent] names an existing task.
  final List<VoiceTaskMatch> matches;

  /// The read-back for the phone to speak.
  final String reply;

  factory VoiceParseResult.fromJson(Map<String, dynamic> json) {
    final day = json['day'] as String?;
    return VoiceParseResult(
      intent: VoiceIntent.fromWire(json['intent'] as String),
      rawText: json['raw_text'] as String,
      taskName: json['task_name'] as String?,
      durationMinutes: json['duration_minutes'] as int?,
      priority: json['priority'] as int?,
      deadline: parseBackendTimeOrNull(json['deadline'] as String?),
      spokenAt: parseBackendTimeOrNull(json['spoken_at'] as String?),
      // A bare date: DateTime.parse reads it as local midnight, which is the
      // wall-clock day we want.
      day: day == null ? null : DateTime.parse(day),
      heard: VoiceHeard.fromJson(json['heard'] as Map<String, dynamic>),
      matches: (json['matches'] as List<dynamic>)
          .map((e) => VoiceTaskMatch.fromJson(e as Map<String, dynamic>))
          .toList(),
      reply: json['reply'] as String,
    );
  }
}

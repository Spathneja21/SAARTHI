import '../backend_time.dart';
import 'task_dto.dart';

/// The server's standing read on how the user works.
///
/// Rebuilt nightly by the backend's Celery beat and by
/// `POST /analytics/profile/build`. Every figure here is an aggregate over the
/// user's whole history, not a view of today.
///
/// **The central hazard: zero and "no data" are the same value on the wire.**
/// `services/analytics_service.py` seeds every average at `0.0` and only
/// overwrites it when there is something to average, so a user who has never
/// finished a task receives `avg_estimation_error_minutes: 0.0` — which reads
/// as "perfectly accurate" unless the caller knows better. The `has…` getters
/// below exist so no screen has to rediscover that.
class BehaviorProfileDto {
  const BehaviorProfileDto({
    required this.totalTasksCreated,
    required this.totalTasksCompleted,
    required this.totalTasksAbandoned,
    required this.completionRate,
    required this.avgEstimationErrorMinutes,
    required this.avgProcrastinationCount,
    required this.avgRescheduleCount,
    required this.avgSkipCount,
    this.peakFocusHourStart,
    this.mostProcrastinatedCategoryWire,
    this.lastUpdated,
  });

  final int totalTasksCreated;
  final int totalTasksCompleted;
  final int totalTasksAbandoned;

  /// 0..1, not a percentage. `completed / created`, rounded to 4dp server-side.
  final double completionRate;

  /// Mean of `actual_duration - estimated_duration` over completed tasks that
  /// have an actual duration. **Signed**: positive means tasks run longer than
  /// planned.
  final double avgEstimationErrorMinutes;

  /// Per-task means over *all* tasks, so they are meaningful as soon as one
  /// task exists — and a true `0.0` here is good news rather than missing data.
  final double avgProcrastinationCount;
  final double avgRescheduleCount;
  final double avgSkipCount;

  /// Hour of day with the most completions, or null when none are recorded.
  final int? peakFocusHourStart;

  /// Kept as the raw wire string as well as the decoded enum.
  ///
  /// `TaskCategory.fromWire` falls back to `deepWork` for anything it does not
  /// recognise, so decoding alone cannot tell "the user procrastinates on deep
  /// work" from "the backend sent a category this build has never heard of".
  /// The raw value is what makes that distinguishable.
  final String? mostProcrastinatedCategoryWire;

  final DateTime? lastUpdated;

  /// Null unless the wire value maps to a category this build knows.
  TaskCategory? get mostProcrastinatedCategory {
    final wire = mostProcrastinatedCategoryWire;
    if (wire == null) return null;
    if (!TaskCategory.values.any((c) => c.wire == wire)) return null;
    return TaskCategory.fromWire(wire);
  }

  /// End of the peak window, derived here rather than read from the wire.
  ///
  /// The backend stores `(peak_hour + 2) if peak_hour else None`, which has two
  /// faults: hour 0 is falsy in Python, so a genuine midnight peak loses its
  /// end entirely; and hour 23 yields 25. Deriving it client-side fixes both,
  /// at the cost of disagreeing with the stored column.
  int? get peakFocusEndHour {
    final start = peakFocusHourStart;
    return start == null ? null : (start + 2) % 24;
  }

  /// Nothing has happened yet, so every figure below is a seeded default rather
  /// than a measurement.
  bool get isEmpty => totalTasksCreated == 0;

  bool get hasPeakFocus => peakFocusHourStart != null;

  /// Whether the "most put off" category means anything.
  ///
  /// The backend's query is `ORDER BY sum(procrastination_count) DESC LIMIT 1`,
  /// which returns a row even when every category sums to zero — naming a
  /// category the user has never once postponed. A positive mean is an exact
  /// test that the largest group is positive too.
  bool get hasProcrastinationSignal =>
      avgProcrastinationCount > 0 && mostProcrastinatedCategory != null;

  /// True when the user has never postponed, rescheduled or skipped anything.
  bool get hasNoFriction =>
      avgProcrastinationCount == 0 &&
      avgRescheduleCount == 0 &&
      avgSkipCount == 0;

  /// Parse a populated profile, as returned by `POST /analytics/profile/build`.
  factory BehaviorProfileDto.fromJson(Map<String, dynamic> json) =>
      BehaviorProfileDto(
        totalTasksCreated: json['total_tasks_created'] as int? ?? 0,
        totalTasksCompleted: json['total_tasks_completed'] as int? ?? 0,
        totalTasksAbandoned: json['total_tasks_abandoned'] as int? ?? 0,
        // Every rate and average goes through `num` first: these are SQLAlchemy
        // Float columns, and a whole value serialises as a bare int.
        completionRate: (json['completion_rate'] as num?)?.toDouble() ?? 0,
        avgEstimationErrorMinutes:
            (json['avg_estimation_error_minutes'] as num?)?.toDouble() ?? 0,
        avgProcrastinationCount:
            (json['avg_procrastination_count'] as num?)?.toDouble() ?? 0,
        avgRescheduleCount:
            (json['avg_reschedule_count'] as num?)?.toDouble() ?? 0,
        avgSkipCount: (json['avg_skip_count'] as num?)?.toDouble() ?? 0,
        peakFocusHourStart: json['peak_focus_hour_start'] as int?,
        mostProcrastinatedCategoryWire:
            json['most_procrastinated_category'] as String?,
        lastUpdated: parseBackendTimeOrNull(json['last_updated'] as String?),
      );

  /// Parse the `GET /analytics/profile` body, which answers **200** either way.
  ///
  /// Returns null when no profile has ever been built — the backend replies
  /// `{"message": "No profile yet..."}` rather than a 404. Keyed on `user_id`
  /// rather than on the presence of `message`, because a future response could
  /// carry a message alongside a real profile, whereas `user_id` is the primary
  /// key and is always present on a real one.
  static BehaviorProfileDto? fromJsonOrNull(Map<String, dynamic> json) {
    if (json['user_id'] == null) return null;
    return BehaviorProfileDto.fromJson(json);
  }
}

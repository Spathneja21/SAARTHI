/// Which prediction source the backend is using, from `GET /ml/status`.
///
/// Until the backend has trained its own model on enough resolved tasks, the
/// completion prediction is a placeholder and procrastination risk is a
/// count-based estimate. This is what lets the app say so rather than present
/// either as a learned result.
class MlStatusDto {
  const MlStatusDto({
    required this.modelSource,
    required this.resolvedTasks,
    required this.minSamples,
    this.trainedOnSamples,
  });

  /// "personal" once an app-trained model is serving, else "fallback".
  final String modelSource;

  /// Finished, skipped, abandoned or partially-done tasks available to train
  /// on. The model is global, so this counts every account on the server.
  final int resolvedTasks;

  /// How many resolved tasks training needs before a model is used.
  final int minSamples;

  /// How many tasks the serving model was trained on, when there is one.
  final int? trainedOnSamples;

  bool get isPersonal => modelSource == 'personal';

  factory MlStatusDto.fromJson(Map<String, dynamic> json) {
    final model = json['completion_model'] as Map<String, dynamic>?;
    return MlStatusDto(
      modelSource: json['model_source'] as String? ?? 'fallback',
      resolvedTasks: json['resolved_tasks'] as int? ?? 0,
      minSamples: json['min_samples'] as int? ?? 50,
      trainedOnSamples: model?['samples'] as int?,
    );
  }
}

import '../../api/api_client.dart';
import '../../api/dto/behavior_profile_dto.dart';
import '../../api/dto/energy_curve_dto.dart';
import '../../api/dto/ml_status_dto.dart';

/// The behaviour-profile endpoints.
///
/// Its own repository rather than methods on `TaskRepository`, matching the way
/// `ScheduleRepository` owns everything under `/schedule`.
class AnalyticsRepository {
  AnalyticsRepository(this._api);

  final ApiClient _api;

  /// The user's profile, or null when the backend has never built one.
  ///
  /// Null rather than an exception because this is not an error: the endpoint
  /// answers 200 with `{"message": "No profile yet..."}` for a user whose
  /// profile has not been computed, and the caller's job is to build it.
  Future<BehaviorProfileDto?> getProfile() async {
    final data = await _api.get('/analytics/profile') as Map<String, dynamic>;
    return BehaviorProfileDto.fromJsonOrNull(data);
  }

  /// Recompute the profile from the user's whole task history.
  ///
  /// Not cheap — the server runs several aggregate queries including two full
  /// scans of the user's tasks, then commits. Callers should treat this as a
  /// deliberate action, not something to fire on every render.
  Future<BehaviorProfileDto> buildProfile() async {
    final data = await _api.post('/analytics/profile/build')
        as Map<String, dynamic>;
    return BehaviorProfileDto.fromJson(data);
  }

  /// The user's energy by hour, as the planner currently sees it.
  Future<EnergyCurveDto> getEnergyCurve() async {
    final data = await _api.get('/schedule/cpsat/energy-curve')
        as Map<String, dynamic>;
    return EnergyCurveDto.fromJson(data);
  }

  /// Which prediction source is live, and how close the app is to its own
  /// model. Cheap: one count query plus two small file reads.
  Future<MlStatusDto> getModelStatus() async {
    final data = await _api.get('/ml/status') as Map<String, dynamic>;
    return MlStatusDto.fromJson(data);
  }
}

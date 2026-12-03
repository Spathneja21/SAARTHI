import 'package:flutter/foundation.dart';

import '../../api/api_client.dart';
import '../../api/dto/behavior_profile_dto.dart';
import '../../api/dto/energy_curve_dto.dart';
import '../../api/dto/ml_status_dto.dart';
import '../repositories/analytics_repository.dart';

/// Holds the behaviour profile for the Insights page.
///
/// Loaded lazily — nothing fetches this until the user actually swipes to the
/// page, because a profile build is expensive and most sessions never look.
class BehaviorProfileStore extends ChangeNotifier {
  BehaviorProfileStore(this._repo);

  final AnalyticsRepository _repo;

  BehaviorProfileDto? _profile;
  MlStatusDto? _modelStatus;
  bool _isLoading = false;
  bool _hasLoaded = false;
  String? _error;

  /// When the last rebuild was requested, used to throttle pull-to-refresh.
  DateTime? _lastBuiltAt;

  /// A rebuild scans the user's whole task table twice and commits, so a
  /// repeated pull is worth swallowing rather than forwarding.
  static const Duration _rebuildCooldown = Duration(seconds: 5);

  BehaviorProfileDto? get profile => _profile;

  /// Which prediction source the backend is using. Null when it could not be
  /// fetched — secondary to the profile, so its failure is not surfaced.
  MlStatusDto? get modelStatus => _modelStatus;
  bool get isLoading => _isLoading;
  bool get hasLoaded => _hasLoaded;
  String? get error => _error;

  /// Fetch once. Safe to call on every reveal of the page.
  Future<void> ensureLoaded() async {
    if (_hasLoaded || _isLoading) return;
    await load();
  }

  /// Read the profile, building it first if the server has never done so.
  ///
  /// The guard matters: without it a swipe back and forth during the initial
  /// request could fire a second *build*, which is a write.
  Future<void> load() async {
    if (_isLoading) return;
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      var fetched = await _repo.getProfile();
      if (fetched == null) {
        fetched = await _repo.buildProfile();
        _lastBuiltAt = DateTime.now();
      }
      _profile = fetched;
      _hasLoaded = true;
      await Future.wait([_loadModelStatus(), _loadEnergy()]);
    } catch (e) {
      _error = _describe(e);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Recompute from scratch — what pull-to-refresh calls.
  ///
  /// Throttled: the gesture is easy to repeat and the work behind it is not
  /// cheap. A suppressed refresh is silent on purpose; the numbers on screen
  /// are already current to within seconds.
  Future<void> refresh() async {
    if (_isLoading) return;
    final last = _lastBuiltAt;
    if (last != null && DateTime.now().difference(last) < _rebuildCooldown) {
      return;
    }
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _profile = await _repo.buildProfile();
      _lastBuiltAt = DateTime.now();
      _hasLoaded = true;
      await Future.wait([_loadModelStatus(), _loadEnergy()]);
    } catch (e) {
      _error = _describe(e);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  EnergyCurveDto? _energy;
  EnergyCurveDto? get energyCurve => _energy;

  /// Best-effort, like the model status: no curve just hides its card.
  Future<void> _loadEnergy() async {
    try {
      _energy = await _repo.getEnergyCurve();
    } catch (_) {
      _energy = null;
    }
  }

  /// Best-effort: an older backend without `/ml/status`, or a transient
  /// failure, leaves the status null rather than failing the whole page.
  Future<void> _loadModelStatus() async {
    try {
      _modelStatus = await _repo.getModelStatus();
    } catch (_) {
      _modelStatus = null;
    }
  }

  /// Wipe on sign-out. Not optional: this is per-user data, and the next person
  /// to sign in on this device must not inherit it.
  void clear() {
    _profile = null;
    _modelStatus = null;
    _energy = null;
    _hasLoaded = false;
    _lastBuiltAt = null;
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
      if (e.isUnauthorized) return 'Your session expired. Please sign in again.';
      return e.message;
    }
    return 'Something went wrong: $e';
  }
}

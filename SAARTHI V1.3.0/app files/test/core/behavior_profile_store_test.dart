import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/api_client.dart';
import 'package:saarthi/core/api/dto/behavior_profile_dto.dart';
import 'package:saarthi/core/api/dto/ml_status_dto.dart';
import 'package:saarthi/core/data/repositories/analytics_repository.dart';
import 'package:saarthi/core/data/stores/behavior_profile_store.dart';

const _profile = BehaviorProfileDto(
  totalTasksCreated: 10,
  totalTasksCompleted: 6,
  totalTasksAbandoned: 1,
  completionRate: 0.6,
  avgEstimationErrorMinutes: 12,
  avgProcrastinationCount: 0.8,
  avgRescheduleCount: 1.2,
  avgSkipCount: 0.3,
);

/// Subclasses the real repository and gets its client from
/// `withTokenProvider`, the constructor that exists so a plain `flutter test`
/// never has to boot Firebase.
class _FakeRepository extends AnalyticsRepository {
  _FakeRepository({
    this.existing,
    this.throws = false,
    this.statusThrows = false,
  }) : super(ApiClient.withTokenProvider(() async => null));

  BehaviorProfileDto? existing;
  bool throws;
  bool statusThrows;

  int getCalls = 0;
  int buildCalls = 0;

  @override
  Future<BehaviorProfileDto?> getProfile() async {
    getCalls++;
    if (throws) throw Exception('backend down');
    return existing;
  }

  @override
  Future<BehaviorProfileDto> buildProfile() async {
    buildCalls++;
    if (throws) throw Exception('backend down');
    existing = _profile;
    return _profile;
  }

  @override
  Future<MlStatusDto> getModelStatus() async {
    if (statusThrows) throw Exception('no /ml/status on this backend');
    return const MlStatusDto(
      modelSource: 'fallback',
      resolvedTasks: 3,
      minSamples: 50,
    );
  }
}

void main() {
  test('builds the profile when the server has never built one', () async {
    final repo = _FakeRepository(existing: null);
    final store = BehaviorProfileStore(repo);

    await store.load();

    expect(repo.getCalls, 1);
    expect(repo.buildCalls, 1, reason: 'a missing profile must be built once');
    expect(store.profile, isNotNull);
    expect(store.hasLoaded, isTrue);
  });

  test('does not build when a profile already exists', () async {
    final repo = _FakeRepository(existing: _profile);
    final store = BehaviorProfileStore(repo);

    await store.load();

    expect(repo.getCalls, 1);
    expect(repo.buildCalls, 0, reason: 'reading must not trigger a write');
  });

  test('ensureLoaded fetches once however often it is called', () async {
    final repo = _FakeRepository(existing: _profile);
    final store = BehaviorProfileStore(repo);

    await store.ensureLoaded();
    await store.ensureLoaded();
    await store.ensureLoaded();

    expect(repo.getCalls, 1);
  });

  test('concurrent loads fire a single build, not one each', () async {
    final repo = _FakeRepository(existing: null);
    final store = BehaviorProfileStore(repo);

    // Swiping onto the page and back during the first request must not double
    // up on what is a write.
    await Future.wait([store.load(), store.load(), store.load()]);

    expect(repo.buildCalls, 1);
  });

  test('a failure leaves an error and no profile, not a half state', () async {
    final repo = _FakeRepository(throws: true);
    final store = BehaviorProfileStore(repo);

    await store.load();

    expect(store.error, isNotNull);
    expect(store.profile, isNull);
    expect(store.isLoading, isFalse);
    expect(store.hasLoaded, isFalse);
  });

  test('refresh rebuilds even when a profile is already held', () async {
    final repo = _FakeRepository(existing: _profile);
    final store = BehaviorProfileStore(repo);
    await store.load();

    await store.refresh();

    expect(repo.buildCalls, 1);
  });

  test('a second refresh inside the cooldown is swallowed', () async {
    final repo = _FakeRepository(existing: _profile);
    final store = BehaviorProfileStore(repo);
    await store.load();

    await store.refresh();
    await store.refresh();

    // The rebuild scans the whole task table twice; a repeated pull should not
    // forward straight through.
    expect(repo.buildCalls, 1);
  });

  test('clear drops the profile so the next user cannot inherit it', () async {
    final repo = _FakeRepository(existing: _profile);
    final store = BehaviorProfileStore(repo);
    await store.load();
    expect(store.profile, isNotNull);
    expect(store.modelStatus, isNotNull);

    store.clear();

    expect(store.profile, isNull);
    expect(store.modelStatus, isNull);
    expect(store.hasLoaded, isFalse);
  });

  test('the model status loads alongside the profile', () async {
    final store = BehaviorProfileStore(_FakeRepository(existing: _profile));

    await store.load();

    expect(store.modelStatus?.isPersonal, isFalse);
    expect(store.modelStatus?.resolvedTasks, 3);
  });

  test('a failed status fetch does not fail the profile', () async {
    final store = BehaviorProfileStore(
      _FakeRepository(existing: _profile, statusThrows: true),
    );

    await store.load();

    // The status is secondary: the profile must still show, with no error.
    expect(store.profile, isNotNull);
    expect(store.error, isNull);
    expect(store.modelStatus, isNull);
  });
}

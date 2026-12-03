import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:saarthi/core/api/api_client.dart';
import 'package:saarthi/core/api/dto/notification_dto.dart';
import 'package:saarthi/core/api/dto/slot_dto.dart';
import 'package:saarthi/core/api/dto/task_dto.dart';
import 'package:saarthi/core/data/repositories/notification_repository.dart';
import 'package:saarthi/core/data/repositories/schedule_repository.dart';
import 'package:saarthi/core/data/repositories/task_repository.dart';
import 'package:saarthi/core/data/stores/notification_inbox_store.dart';
import 'package:saarthi/core/data/stores/schedule_slot_store.dart';
import 'package:saarthi/core/data/stores/task_store.dart';
import 'package:saarthi/core/notifications/notification_planner.dart';
import 'package:saarthi/core/notifications/notification_prefs.dart';
import 'package:saarthi/core/notifications/notification_service.dart';
import 'package:saarthi/core/notifications/notification_sync.dart';

final _now = DateTime(2026, 10, 29, 12);

ApiClient _noNetwork() => ApiClient.withTokenProvider(() async => null);

class _FakeSchedule extends ScheduleRepository {
  _FakeSchedule() : super(_noNetwork());

  List<ScheduledSlotDto> upcoming = [];
  bool offline = false;
  int fetches = 0;

  @override
  Future<List<ScheduledSlotDto>> getUpcoming({int days = 7}) async {
    fetches++;
    if (offline) throw ApiUnreachableException('http://test', 'offline');
    return upcoming;
  }
}

class _FakeServer extends NotificationRepository {
  _FakeServer() : super(_noNetwork());

  List<ServerNotificationDto> upcoming = [];
  List<ServerNotificationDto> due = [];

  /// An older backend without /notifications answers 404.
  bool missing = false;
  final asked = <NotificationScope>[];

  /// What the server does as it answers the inbox load: this is when it
  /// stretches unanswered sessions.
  void Function()? onDueLoad;

  @override
  Future<List<ServerNotificationDto>> list(NotificationScope scope) async {
    asked.add(scope);
    if (missing) throw ApiException(404, 'Not Found');
    if (scope == NotificationScope.due) onDueLoad?.call();
    return scope == NotificationScope.due ? due : upcoming;
  }
}

class _FakeTasks extends TaskRepository {
  _FakeTasks() : super(_noNetwork());

  @override
  Future<List<TaskDto>> listTasks() async => const [];
}

/// Records what would have been put on the device.
class _FakeNotifications implements NotificationService {
  final replaced = <List<PlannedNotification>>[];
  var cleared = 0;

  @override
  Future<void> clearAll() async => cleared++;

  @override
  Future<void> replaceAll(List<PlannedNotification> planned) async =>
      replaced.add(planned);

  @override
  Future<void> init() async {}
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<void> schedule(PlannedNotification n) async {}
  @override
  Future<void> showNow(PlannedNotification n) async {}
  @override
  Future<int> pendingCount() async => replaced.lastOrNull?.length ?? 0;
  @override
  Stream<NotificationTap> get taps => const Stream.empty();
  @override
  Future<NotificationTap?> launchTap() async => null;
}

ScheduledSlotDto _gymAt3() => ScheduledSlotDto(
  slotId: 's1',
  taskId: 't1',
  title: 'Gym',
  category: TaskCategory.health,
  priority: 3,
  start: DateTime(2026, 10, 29, 15),
  end: DateTime(2026, 10, 29, 16),
  createdBy: 'ai',
  status: TaskStatus.scheduled,
  estimatedDuration: 60,
);

class _Rig {
  _Rig({bool signedIn = true, bool withServer = false})
    : _signedIn = signedIn {
    sync = NotificationSync(
      service: notifications,
      schedule: schedule,
      tasks: tasks,
      slots: slots,
      prefs: prefs,
      isSignedIn: () => _signedIn,
      notifications: withServer ? server : null,
      inbox: withServer ? inbox : null,
      clock: () => _now,
    );
  }

  final server = _FakeServer();
  late final inbox = NotificationInboxStore(server);

  final bool _signedIn;
  final schedule = _FakeSchedule();
  final notifications = _FakeNotifications();
  late final tasks = TaskStore(_FakeTasks());
  late final slots = ScheduleSlotStore(schedule, clock: () => _now);
  final prefs = NotificationPrefsStore();
  late final NotificationSync sync;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('schedules what the planner decides for the coming week', () async {
    final rig = _Rig()..schedule.upcoming = [_gymAt3()];
    await rig.sync.syncNow();

    final kinds = rig.notifications.replaced.single.map((n) => n.kind);
    expect(kinds, [
      NotificationKind.startingSoon,
      NotificationKind.checkIn,
      // On by default: Sunday's recap, then the safety net after the last
      // session reminder, and the two-day come-back nudge.
      NotificationKind.weeklyRecap,
      NotificationKind.safetyNet,
      NotificationKind.comeBack,
    ]);
    expect(rig.sync.lastScheduled, 5);
  });

  test('a proposed session gets no reminder until it is kept', () async {
    final rig = _Rig()..schedule.upcoming = [_gymAt3()];
    rig.slots.propose({'t1'});
    await rig.sync.syncNow();
    expect(rig.notifications.replaced.last.where((n) => n.when.hour == 14 || n.when.hour == 15), isEmpty);
    rig.slots.settle({'t1'});
    await rig.sync.syncNow();
    expect(rig.notifications.replaced.last, isNotEmpty);
  });

  test('signed out: every reminder is cleared, nothing is fetched', () async {
    final rig = _Rig(signedIn: false);
    await rig.sync.syncNow();

    expect(rig.notifications.cleared, 1);
    expect(rig.notifications.replaced, isEmpty);
    expect(rig.schedule.fetches, 0);
  });

  test('offline: what is already scheduled is left alone', () async {
    final rig = _Rig()..schedule.offline = true;
    await rig.sync.syncNow();

    expect(rig.notifications.replaced, isEmpty);
  });

  test('turning a reminder type off takes it off the device', () async {
    final rig = _Rig()..schedule.upcoming = [_gymAt3()];
    await rig.prefs.update(const NotificationPrefs(sessionStart: false));
    await rig.sync.syncNow();

    expect(
      rig.notifications.replaced.single.map((n) => n.kind),
      isNot(contains(NotificationKind.startingSoon)),
    );
  });

  testWidgets('a burst of changes makes one sync, after the pause', (
    tester,
  ) async {
    final rig = _Rig()..schedule.upcoming = [_gymAt3()];
    rig.sync.start();
    await rig.tasks.load();
    await rig.prefs.update(const NotificationPrefs(missedStart: true));

    await tester.pump(const Duration(seconds: 1));
    expect(rig.notifications.replaced, isEmpty, reason: 'still debouncing');

    await tester.pump(const Duration(seconds: 2));
    expect(rig.notifications.replaced, hasLength(1));
    expect(
      rig.notifications.replaced.single.map((n) => n.kind),
      contains(NotificationKind.missedStart),
      reason: 'the sync used the latest preferences',
    );
    rig.sync.dispose();
  });

  group('with server notifications', () {
    ServerNotificationDto reminder() => ServerNotificationDto(
      id: 'n1',
      taskId: 't1',
      kind: ServerNotificationKind.deadlineReminder,
      title: "'Report' is due in 1 hour",
      dueAt: DateTime(2026, 10, 29, 17),
      status: ServerNotificationStatus.pending,
      actions: const ['done', 'snooze'],
    );

    test('the server\'s deadline reminders are put on the device', () async {
      final rig = _Rig(withServer: true)..server.upcoming = [reminder()];
      await rig.sync.syncNow();

      final server = rig.notifications.replaced.single
          .where((n) => n.kind == NotificationKind.server)
          .single;
      expect(server.serverId, 'n1');
      expect(server.when, DateTime(2026, 10, 29, 17));
    });

    test('the inbox is refreshed too, so the bell stays current', () async {
      final rig = _Rig(withServer: true)..server.due = [reminder()];
      await rig.sync.syncNow();

      expect(rig.server.asked, contains(NotificationScope.due));
      expect(rig.inbox.due.single.id, 'n1');
      expect(rig.inbox.unseenCount, 1);
    });

    test('an older backend falls back to the app\'s own warnings', () async {
      final rig = _Rig(withServer: true)..server.missing = true;
      await rig.sync.syncNow();

      // Still scheduled: a failed /notifications must not cost the reminders.
      expect(rig.notifications.replaced, hasLength(1));
      expect(rig.inbox.error, isNotNull);
    });

    test('a stretch applied as the app opens is still reported', () async {
      // The app was closed through the end of Gym's session; opening it loads
      // the inbox, and the server stretches Gym as it answers.
      final rig = _Rig(withServer: true)..schedule.upcoming = [_gymAt3()];
      rig.server.onDueLoad = () => rig.schedule.upcoming = [
        ScheduledSlotDto(
          slotId: 's1',
          taskId: 't1',
          title: 'Gym',
          category: TaskCategory.health,
          priority: 3,
          start: DateTime(2026, 10, 29, 15),
          end: DateTime(2026, 10, 29, 16, 30),
          createdBy: 'ai',
          status: TaskStatus.inProgress,
          estimatedDuration: 60,
        ),
      ];
      await rig.sync.syncNow();
      expect(rig.slots.changes.single.title, 'Gym');
    });

    test('signing out empties the inbox', () async {
      final rig = _Rig(signedIn: false, withServer: true)
        ..server.due = [reminder()];
      await rig.inbox.load();
      await rig.sync.syncNow();
      expect(rig.inbox.due, isEmpty);
    });
  });
}

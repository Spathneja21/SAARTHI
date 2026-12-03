import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:saarthi/core/api/api_client.dart';
import 'package:saarthi/core/api/dto/commitment_dto.dart';
import 'package:saarthi/core/calendar/calendar_source.dart';
import 'package:saarthi/core/calendar/calendar_sync_store.dart';
import 'package:saarthi/core/data/repositories/schedule_repository.dart';
import 'package:saarthi/core/data/stores/commitment_store.dart';
import 'package:saarthi/features/home/widgets/timeline_view.dart';
import 'package:saarthi/features/settings/calendar_settings_screen.dart';

class _EmptyRepository extends ScheduleRepository {
  _EmptyRepository() : super(ApiClient.withTokenProvider(() async => null));

  var _n = 0;

  @override
  Future<List<FixedCommitmentDto>> listCommitments() async => const [];

  @override
  Future<FixedCommitmentDto> createCommitment(
    FixedCommitmentCreateRequest r,
  ) async => FixedCommitmentDto.fromJson({...r.toJson(), 'id': 'c${_n++}'});

  @override
  Future<void> deleteCommitment(String id) async {}
}

class _Source implements CalendarSource {
  _Source(this.answer);

  final CalendarAccess answer;
  var state = CalendarAccess.notAsked;

  @override
  Future<CalendarAccess> access() async => state;

  @override
  Future<CalendarAccess> requestAccess() async => state = answer;

  @override
  Future<List<DeviceCalendarInfo>> calendars() async => const [
    DeviceCalendarInfo(id: 'me', name: 'me@gmail.com', account: 'me@gmail.com'),
    DeviceCalendarInfo(
      id: 'hol',
      name: 'Holidays in India',
      account: 'me@gmail.com',
    ),
  ];

  @override
  Future<List<DeviceEvent>> events(
    DateTime from,
    DateTime to,
    Set<String> ids,
  ) async => const [];

  @override
  Future<void> openSettings() async {}
}

Future<CalendarSyncStore> _pump(WidgetTester tester, _Source source) async {
  SharedPreferences.setMockInitialValues({});
  final commitments = CommitmentStore(_EmptyRepository());
  final store = CalendarSyncStore(
    source: source,
    commitments: commitments,
    currentUid: () => 'u1',
  );
  await tester.runAsync(commitments.load);
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: store,
      child: const MaterialApp(home: CalendarSettingsScreen()),
    ),
  );
  await tester.pump();
  return store;
}

void main() {
  testWidgets('connecting lists the calendars with the main one on', (
    tester,
  ) async {
    final store = await _pump(tester, _Source(CalendarAccess.granted));
    expect(find.text('Plan around your calendar'), findsOneWidget);
    await tester.tap(find.text('Connect my calendar'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(store.paired, isTrue);
    final main = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'me@gmail.com'),
    );
    final holidays = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'Holidays in India'),
    );
    expect(main.value, isTrue);
    expect(holidays.value, isFalse);
    expect(find.text('Stop using my calendar'), findsOneWidget);
  });

  testWidgets('a refusal points to Settings', (tester) async {
    final store = await _pump(tester, _Source(CalendarAccess.denied));
    await tester.tap(find.text('Connect my calendar'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(store.paired, isFalse);
    expect(find.text("Saarthi can't see your calendar"), findsOneWidget);
    expect(find.text('Open Settings'), findsOneWidget);
  });

  testWidgets('a calendar block shows its event title on the timeline', (
    tester,
  ) async {
    final n = DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    final block = FixedCommitmentDto(
      id: 'c',
      title: 'Physics lab',
      recurrence: CommitmentRecurrence.oneTime,
      specificDate: today,
      startMinute: 12 * 60,
      endMinute: 14 * 60,
      isActive: true,
      fromCalendar: true,
    );
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimelineView(
            selectedDate: today,
            scrollRequest: 0,
            commitmentsForDate: (d) => d == today ? [block] : const [],
            slotsForDate: (_) => const [],
            isDayLoaded: (_) => true,
            onDayNeeded: (_) {},
            onVisibleDateChanged: (_) {},
            onSlotTap: (_) {},
            onSlotLongPress: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Physics lab'), 200);
    expect(find.text('Physics lab'), findsOneWidget);
    expect(find.byIcon(Icons.event_outlined), findsWidgets);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:saarthi/core/notifications/notification_planner.dart';
import 'package:saarthi/core/notifications/notification_prefs.dart';
import 'package:saarthi/core/notifications/notification_service.dart';
import 'package:saarthi/features/settings/reminder_settings_screen.dart';
import 'package:saarthi/features/settings/settings_screen.dart';

class _FakeNotifications implements NotificationService {
  _FakeNotifications({this.allowed = true});

  final bool allowed;
  final shown = <PlannedNotification>[];

  @override
  Future<bool> requestPermission() async => allowed;
  @override
  Future<void> showNow(PlannedNotification n) async => shown.add(n);
  @override
  Future<int> pendingCount() async => 7;

  @override
  Future<void> init() async {}
  @override
  Future<void> replaceAll(List<PlannedNotification> planned) async {}
  @override
  Future<void> clearAll() async {}
  @override
  Future<void> schedule(PlannedNotification n) async {}
  @override
  Stream<NotificationTap> get taps => const Stream.empty();
  @override
  Future<NotificationTap?> launchTap() async => null;
}

Future<NotificationPrefsStore> _open(
  WidgetTester tester, {
  NotificationService? service,
  VoidCallback? onSignOut,
  bool reminders = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = NotificationPrefsStore();
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: prefs),
        Provider<NotificationService>.value(
          value: service ?? _FakeNotifications(),
        ),
      ],
      child: MaterialApp(
        home: reminders
            ? const ReminderSettingsScreen()
            : SettingsScreen(
                email: 'shabd@example.com',
                onSignOut: onSignOut ?? () {},
              ),
      ),
    ),
  );
  await tester.pump();
  return prefs;
}

void main() {
  testWidgets('a reminder switch is saved', (tester) async {
    final prefs = await _open(tester, reminders: true);
    expect(prefs.prefs.missedStart, isFalse);

    await tester.tap(find.text("If I haven't started"));
    await tester.pump();

    expect(prefs.prefs.missedStart, isTrue);
  });

  testWidgets('lead time follows the setting, and is locked when off', (
    tester,
  ) async {
    final prefs = await _open(tester, reminders: true);

    await tester.tap(find.text('10 min'));
    await tester.pump();
    expect(prefs.prefs.leadMinutes, 10);

    await tester.tap(find.text('Before each session'));
    await tester.pump();
    final buttons = tester.widget<SegmentedButton<int>>(
      find.byType(SegmentedButton<int>),
    );
    expect(buttons.onSelectionChanged, isNull);
  });

  testWidgets('shows how many reminders are lined up', (tester) async {
    await _open(tester, reminders: true);
    expect(find.text('7 reminders lined up'), findsOneWidget);
  });

  testWidgets('the test notification shows one right away', (tester) async {
    final service = _FakeNotifications();
    await _open(tester, service: service, reminders: true);

    await tester.tap(find.text('Send a test notification'));
    await tester.pump();

    expect(service.shown.single.kind, NotificationKind.test);
  });

  testWidgets('with notifications denied, it says where to fix it', (
    tester,
  ) async {
    final service = _FakeNotifications(allowed: false);
    await _open(tester, service: service, reminders: true);

    await tester.tap(find.text('Send a test notification'));
    await tester.pump();

    expect(service.shown, isEmpty);
    expect(find.textContaining('iOS Settings'), findsOneWidget);
  });

  testWidgets('shows the account and signs out from here', (tester) async {
    var signedOut = false;
    await _open(tester, onSignOut: () => signedOut = true);

    expect(find.text('shabd@example.com'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Sign out'), 100);
    await tester.tap(find.text('Sign out'));
    expect(signedOut, isTrue);
  });

  testWidgets('Reminders opens its own page and says how many are on', (
    tester,
  ) async {
    await _open(tester);
    // Defaults: everything but the "haven't started" nudge and the evening
    // wrap-up.
    expect(find.text('Reminders'), findsOneWidget);
    expect(find.text('6 of 8 on'), findsOneWidget);

    await tester.tap(find.text('Reminders'));
    await tester.pumpAndSettle();
    expect(find.text('Before each session'), findsOneWidget);
    expect(find.text('Send a test notification'), findsOneWidget);
  });

  testWidgets('a daily reminder shows its time only while it is on', (
    tester,
  ) async {
    final prefs = await _open(tester, reminders: true);
    await tester.scrollUntilVisible(find.text('Evening wrap-up'), 200);
    expect(prefs.prefs.eveningWrapUp, isFalse);
    expect(find.byKey(const ValueKey('Evening wrap-up-time')), findsNothing);

    await tester.ensureVisible(find.text('Evening wrap-up'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Evening wrap-up'));
    await tester.pumpAndSettle();
    expect(prefs.prefs.eveningWrapUp, isTrue);
    expect(
      find.byKey(const ValueKey('Evening wrap-up-time'), skipOffstage: false),
      findsOneWidget,
    );
  });

  testWidgets('the new reminder settings are saved', (tester) async {
    final prefs = await _open(tester, reminders: true);
    await tester.scrollUntilVisible(find.text('Evening wrap-up'), 200);
    await tester.ensureVisible(find.text('Evening wrap-up'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Evening wrap-up'));
    await tester.pump();
    expect(prefs.prefs.eveningWrapUp, isTrue);

    await tester.scrollUntilVisible(find.text('Weekly recap'), 200);
    await tester.ensureVisible(find.text('Weekly recap'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Weekly recap'));
    await tester.pump();
    expect(prefs.prefs.weeklyRecap, isFalse);
  });

  testWidgets('the fixed schedule editor opens from Settings', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => NotificationPrefsStore()),
          Provider<NotificationService>(create: (_) => _FakeNotifications()),
        ],
        child: MaterialApp(
          home: SettingsScreen(
            email: 'a@b.co',
            onSignOut: () {},
            onEditFixedSchedule: () => opened = true,
          ),
        ),
      ),
    );
    await tester.scrollUntilVisible(find.text('Fixed weekly schedule'), 200);
    await tester.ensureVisible(find.text('Fixed weekly schedule'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fixed weekly schedule'));
    expect(opened, isTrue);
  });

  testWidgets('contact support copies the address when there is no email app', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    await _open(tester);
    await tester.scrollUntilVisible(find.text('Contact support'), 200);
    expect(find.text(supportEmail), findsOneWidget);
    await tester.tap(find.text('Contact support'));
    // The email app check talks to the platform, outside the fake clock.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    expect(copied, supportEmail);
    expect(find.text('No email app found. Address copied.'), findsOneWidget);
  });
}

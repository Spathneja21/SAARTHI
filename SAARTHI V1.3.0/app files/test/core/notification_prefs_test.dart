import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:saarthi/core/notifications/notification_prefs.dart';

void main() {
  test('defaults: the Coach set on, missed-start off, 5 minutes', () {
    const p = NotificationPrefs();
    expect(
      [p.sessionStart, p.checkIn, p.deadlines, p.missedStart],
      [true, true, true, false],
    );
    expect(p.leadMinutes, 5);
  });

  test('a saved choice survives a restart', () async {
    SharedPreferences.setMockInitialValues({});
    await NotificationPrefsStore().update(
      const NotificationPrefs(missedStart: true, leadMinutes: 10),
    );

    final reopened = NotificationPrefsStore();
    await reopened.load();
    expect(reopened.prefs.missedStart, isTrue);
    expect(reopened.prefs.leadMinutes, 10);
    expect(reopened.prefs.checkIn, isTrue);
  });

  test('a setting missing from what was saved keeps its default', () {
    final p = NotificationPrefs.fromJson({'lead_minutes': 15});
    expect(p.leadMinutes, 15);
    expect(p.deadlines, isTrue);
  });

  test('a corrupt saved value falls back to defaults', () async {
    SharedPreferences.setMockInitialValues({'notification_prefs_v1': '{oops'});
    final store = NotificationPrefsStore();
    await store.load();
    expect(store.prefs, const NotificationPrefs());
  });

  test('listeners hear about a change, not about a no-op', () async {
    SharedPreferences.setMockInitialValues({});
    final store = NotificationPrefsStore();
    var calls = 0;
    store.addListener(() => calls++);
    await store.update(const NotificationPrefs());
    await store.update(const NotificationPrefs(checkIn: false));
    expect(calls, 1);
  });
}

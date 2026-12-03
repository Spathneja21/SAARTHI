import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/dto/slot_dto.dart';
import 'package:saarthi/core/api/dto/task_dto.dart';
import 'package:saarthi/features/home/widgets/timeline_view.dart';
import 'package:saarthi/shared/theme/accents.dart';

/// One session today at noon. Fixed rather than "the current hour": at
/// 00:30 that put it under the day header, where a press never reaches it.
ScheduledSlotDto _slotNow({TaskStatus status = TaskStatus.scheduled}) {
  final n = DateTime.now();
  final start = DateTime(n.year, n.month, n.day, 12);
  return ScheduledSlotDto(
    slotId: 's1',
    taskId: 't1',
    title: 'Gym',
    category: TaskCategory.health,
    priority: 3,
    start: start,
    end: start.add(const Duration(hours: 1)),
    createdBy: 'ai',
    status: status,
    estimatedDuration: 60,
  );
}

class _Calls {
  final moved = <DateTime>[];
  var edited = 0;
}

Future<_Calls> _pump(WidgetTester tester, ScheduledSlotDto slot) async {
  final calls = _Calls();
  final today = DateTime(slot.start.year, slot.start.month, slot.start.day);
  // Reduce Motion: the now marker's pulse stops, so pumpAndSettle can settle.
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TimelineView(
          selectedDate: today,
          scrollRequest: 0,
          commitmentsForDate: (_) => const [],
          slotsForDate: (d) =>
              d.year == today.year &&
                  d.month == today.month &&
                  d.day == today.day
              ? [slot]
              : const [],
          isDayLoaded: (_) => true,
          onDayNeeded: (_) {},
          onVisibleDateChanged: (_) {},
          onSlotTap: (_) {},
          onSlotLongPress: (_) => calls.edited++,
          onSlotMoved: (_, start) => calls.moved.add(start),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return calls;
}

/// Long-press the block, drag it [dy] pixels, and let go.
Future<void> _drag(WidgetTester tester, double dy) async {
  final block = find.byKey(const ValueKey('slot-s1'));
  await tester.ensureVisible(block);
  await tester.pumpAndSettle();
  final g = await tester.startGesture(tester.getCenter(block));
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
  // In small steps, like a finger, so the move updates arrive.
  for (var i = 1; i <= 10; i++) {
    await g.moveBy(Offset(0, dy / 10));
    await tester.pump();
  }
  await g.up();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('long-press and drag moves the session, snapped to 15 min', (
    tester,
  ) async {
    final slot = _slotNow();
    final calls = await _pump(tester, slot);

    // One hour's height down is one hour later.
    await _drag(tester, TimelineView.hourHeight);

    expect(calls.moved, [slot.start.add(const Duration(hours: 1))]);
    expect(calls.edited, 0);
  });

  testWidgets('a long-press that does not move still opens the editor', (
    tester,
  ) async {
    final calls = await _pump(tester, _slotNow());
    await _drag(tester, 3); // well under one 15-minute snap

    expect(calls.moved, isEmpty);
    expect(calls.edited, 1);
  });

  testWidgets('a finished session cannot be dragged', (tester) async {
    final calls = await _pump(tester, _slotNow(status: TaskStatus.completed));
    await _drag(tester, TimelineView.hourHeight);

    expect(calls.moved, isEmpty);
    expect(calls.edited, 1);
  });

  testWidgets('an on-hold session says so', (tester) async {
    await _pump(tester, _slotNow(status: TaskStatus.paused));
    await tester.ensureVisible(find.byKey(const ValueKey('slot-s1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('on-hold')), findsOneWidget);
  });

  // A 90-minute card with a two-line title, a long status pill and a
  // deadline overflowed its bottom edge (3 Dec, iPhone).
  for (final scale in [1.0, 1.3]) {
    testWidgets('a full 90-minute card fits at text size $scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1206, 2622);
      tester.view.devicePixelRatio = 3;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final n = DateTime.now();
      final start = DateTime(n.year, n.month, n.day, 12);
      final slot = ScheduledSlotDto(
        slotId: 's1',
        taskId: 't1',
        title: 'ABCD of duration and the energy needed is low and long',
        category: TaskCategory.health,
        priority: 3,
        start: start,
        end: start.add(const Duration(minutes: 90)),
        createdBy: 'ai',
        status: TaskStatus.paused,
        estimatedDuration: 90,
        deadline: start.add(const Duration(hours: 22)),
      );
      await _pump(tester, slot);
      await tester.ensureVisible(find.byKey(const ValueKey('slot-s1')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // The status pill wins the one row there's room for.
      expect(find.byKey(const ValueKey('on-hold')), findsOneWidget);
      expect(find.textContaining('Deadline:'), findsOneWidget);
    });
  }

  testWidgets('the session happening now keeps its colour and says "Now"', (
    tester,
  ) async {
    final n = DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    // Running now and about an hour long, kept inside today so the test
    // passes at any hour (just after midnight, or late in the evening).
    final endOfDay = today.add(const Duration(hours: 23, minutes: 59));
    var end = n.add(const Duration(minutes: 50));
    if (end.isAfter(endOfDay)) end = endOfDay;
    var start = n.subtract(const Duration(minutes: 10));
    final hourBefore = end.subtract(const Duration(minutes: 60));
    if (hourBefore.isBefore(start)) start = hourBefore;
    if (start.isBefore(today)) start = today;
    final slot = ScheduledSlotDto(
      slotId: 's1',
      taskId: 't1',
      title: 'Gym',
      category: TaskCategory.health,
      priority: 3,
      start: start,
      end: end,
      createdBy: 'ai',
      status: TaskStatus.scheduled,
      estimatedDuration: 60,
    );
    await _pump(tester, slot);
    await tester.ensureVisible(find.byKey(const ValueKey('slot-s1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('badge-Now')), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'no overflow');
    final card = tester.widget<Container>(
      find
          .descendant(
            of: find.byKey(const ValueKey('slot-s1')),
            matching: find.byWidgetPredicate(
              (w) => w is Container && w.foregroundDecoration != null,
            ),
          )
          .first,
    );
    final fill = (card.decoration! as ShapeDecoration).color;
    expect(fill, isNot(kNowAccent), reason: 'keeps its category colour');
    final outline = card.foregroundDecoration! as ShapeDecoration;
    expect((outline.shape as dynamic).side.color, kNowAccent);
  });
}

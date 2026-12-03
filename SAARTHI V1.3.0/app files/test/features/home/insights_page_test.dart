import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:saarthi/core/api/dto/behavior_profile_dto.dart';
import 'package:saarthi/core/api/dto/ml_status_dto.dart';
import 'package:saarthi/core/api/dto/task_dto.dart';
import 'package:saarthi/features/home/widgets/insights_page.dart';

/// Mon 30 Nov 2026, 6 PM IST.
final _now = DateTime(2026, 11, 30, 18);

BehaviorProfileDto _profile({
  int created = 10,
  int completed = 6,
  int abandoned = 1,
  double rate = 0.6,
  double estimationError = 12.4,
  double procrastination = 0.8,
  double reschedule = 1.2,
  double skip = 0.3,
  int? peakStart = 14,
  String? category = 'admin',
}) => BehaviorProfileDto(
  totalTasksCreated: created,
  totalTasksCompleted: completed,
  totalTasksAbandoned: abandoned,
  completionRate: rate,
  avgEstimationErrorMinutes: estimationError,
  avgProcrastinationCount: procrastination,
  avgRescheduleCount: reschedule,
  avgSkipCount: skip,
  peakFocusHourStart: peakStart,
  mostProcrastinatedCategoryWire: category,
);

BehaviorProfileDto _empty() => _profile(
  created: 0,
  completed: 0,
  abandoned: 0,
  rate: 0,
  estimationError: 0,
  procrastination: 0,
  reschedule: 0,
  skip: 0,
  peakStart: null,
  category: null,
);

TaskDto _done(String title, DateTime at) => TaskDto(
  id: title,
  title: title,
  category: TaskCategory.admin,
  energyRequirement: EnergyLevel.medium,
  estimatedDuration: 60,
  priority: 5,
  status: TaskStatus.completed,
  procrastinationCount: 0,
  rescheduleCount: 0,
  skipCount: 0,
  createdAt: at,
  updatedAt: at,
  completedAt: at,
);

Future<void> _pump(
  WidgetTester tester, {
  required BehaviorProfileDto? profile,
  int measuredTaskCount = 5,
  bool isLoading = false,
  String? error,
  MlStatusDto? modelStatus,
  List<TaskDto> tasks = const [],
  Future<void> Function()? onRefresh,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: InsightsPage(
          profile: profile,
          measuredTaskCount: measuredTaskCount,
          isLoading: isLoading,
          error: error,
          onRefresh: onRefresh ?? () async {},
          onRetry: () {},
          modelStatus: modelStatus,
          tasks: tasks,
          now: _now,
        ),
      ),
    ),
  );
  await tester.pump();
}

/// Scrolls the page until [finder] is on screen.
Future<void> _reveal(WidgetTester tester, Finder finder) => tester
    .scrollUntilVisible(finder, 200, scrollable: find.byType(Scrollable).first);

void main() {
  testWidgets('a user with no tasks is told so, not shown zeroes', (
    tester,
  ) async {
    await _pump(tester, profile: _empty(), measuredTaskCount: 0);

    expect(find.text('Nothing to learn from yet'), findsOneWidget);
    // Every figure would be a seeded default, so none of them may appear.
    expect(find.text('0%'), findsNothing);
    expect(find.text('Finishing'), findsNothing);
    expect(find.byKey(const ValueKey('insights-finding')), findsNothing);
  });

  testWidgets('the finding leads, built from the same counts as the cards', (
    tester,
  ) async {
    await _pump(tester, profile: _profile(created: 5, completed: 4));

    expect(
      find.text(
        "You've finished 4 of the 5 tasks you added, most of them between "
        '2 PM and 4 PM.',
      ),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
    expect(find.text('80%'), findsOneWidget);
    expect(find.text('4 finished'), findsOneWidget);
    expect(find.text('5 added'), findsOneWidget);
  });

  testWidgets('still open is computed from the parts, so they add up', (
    tester,
  ) async {
    await _pump(
      tester,
      profile: _profile(created: 10, completed: 6, abandoned: 1),
    );
    // 10 added − 6 finished − 1 dropped.
    expect(find.text('Still open'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('a midnight peak renders a real window, never null', (
    tester,
  ) async {
    await _pump(tester, profile: _profile(peakStart: 0));

    expect(find.textContaining('between 12 AM and 2 AM'), findsOneWidget);
    expect(find.textContaining('null'), findsNothing);
  });

  testWidgets('no peak hour yet: the finding claims no window', (tester) async {
    await _pump(tester, profile: _profile(peakStart: null));

    expect(find.textContaining('most of them between'), findsNothing);
    expect(find.textContaining("You've finished 6 of the 10"), findsOneWidget);
  });

  group('estimates', () {
    testWidgets('no measured tasks means no accuracy claim', (tester) async {
      // The backend reports 0.0 minutes of error from an empty set, which
      // naively reads as "perfectly accurate".
      await _pump(
        tester,
        profile: _profile(completed: 3, estimationError: 0),
        measuredTaskCount: 0,
      );
      await _reveal(tester, find.text('Your estimates'));

      expect(
        find.textContaining('Start a task when you begin it'),
        findsOneWidget,
      );
      expect(find.textContaining('within a minute'), findsNothing);
      expect(find.text('On time'), findsNothing);
    });

    testWidgets('one measured task is still not enough to call it a trait', (
      tester,
    ) async {
      await _pump(
        tester,
        profile: _profile(estimationError: 30),
        measuredTaskCount: 1,
      );
      await _reveal(tester, find.text('Your estimates'));

      expect(find.textContaining('1 of 3 timed so far'), findsOneWidget);
      expect(find.textContaining('+30 min'), findsNothing);
    });

    testWidgets('running over is reported with its sign and sample size', (
      tester,
    ) async {
      await _pump(tester, profile: _profile(estimationError: 12.4));
      await _reveal(tester, find.text('Your estimates'));

      expect(find.text('+12 min'), findsOneWidget);
      expect(
        find.textContaining('longer than you plan, across 5 timed'),
        findsOneWidget,
      );
    });

    testWidgets('finishing early is reported the other way round', (
      tester,
    ) async {
      await _pump(tester, profile: _profile(estimationError: -12.4));
      await _reveal(tester, find.text('Your estimates'));

      expect(find.text('−12 min'), findsOneWidget);
      expect(find.textContaining('sooner than you plan'), findsOneWidget);
    });

    testWidgets(
      'an average skewed by a task left running for weeks is not quoted',
      (tester) async {
        // Shabd's real profile, 30 Nov: 17,697 minutes, from one task marked
        // done five weeks after it was started.
        await _pump(tester, profile: _profile(estimationError: 17697.33));
        await _reveal(tester, find.text('Your estimates'));

        expect(find.textContaining('17697'), findsNothing);
        expect(find.textContaining('Not reliable yet'), findsOneWidget);
      },
    );
  });

  group('what gets in the way', () {
    testWidgets('a category is not blamed when nothing has been put off', (
      tester,
    ) async {
      await _pump(
        tester,
        profile: _profile(procrastination: 0, reschedule: 0, skip: 0),
      );
      await _reveal(tester, find.text('What gets in the way'));

      expect(find.textContaining('put off most'), findsNothing);
      expect(find.textContaining('never pushed back'), findsOneWidget);
    });

    testWidgets('a real procrastination signal names the category', (
      tester,
    ) async {
      await _pump(tester, profile: _profile(procrastination: 0.8));
      await _reveal(tester, find.text('What gets in the way'));

      expect(find.text('Admin is what you put off most.'), findsOneWidget);
      expect(find.text('1.2× per task'), findsOneWidget);
    });
  });

  group('this week', () {
    testWidgets('counts finished tasks per day and lists the picked day', (
      tester,
    ) async {
      await _pump(
        tester,
        profile: _profile(),
        tasks: [
          _done('Essay', DateTime(2026, 11, 30, 10)),
          _done('Reading', DateTime(2026, 11, 30, 15, 30)),
          // Last week: not counted.
          _done('Old', DateTime(2026, 11, 27, 9)),
        ],
      );
      await _reveal(tester, find.text('This week'));

      expect(find.text('2 finished'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Essay'), findsOneWidget);
      expect(find.text('Reading'), findsOneWidget);
      expect(find.text('Old'), findsNothing);

      await tester.tap(find.bySemanticsLabel('Tuesday, 0 finished'));
      await tester.pump();
      expect(find.text('Still to come.'), findsOneWidget);
    });

    testWidgets('an empty week keeps its frame and says so', (tester) async {
      await _pump(tester, profile: _profile());
      await _reveal(tester, find.text('This week'));

      expect(find.text('Nothing finished yet'), findsOneWidget);
      expect(find.text('Nothing finished.'), findsOneWidget);
    });
  });

  testWidgets('a load failure offers a retry rather than an empty page', (
    tester,
  ) async {
    await _pump(tester, profile: null, error: 'Cannot reach the server.');

    expect(find.text("Couldn't load your insights"), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('pulling down refreshes even on a short page', (tester) async {
    // A scroll view shorter than its viewport will not scroll without
    // AlwaysScrollableScrollPhysics, so the RefreshIndicator never fires.
    // The empty state is exactly that short.
    var refreshed = false;
    await _pump(
      tester,
      profile: _empty(),
      measuredTaskCount: 0,
      onRefresh: () async => refreshed = true,
    );
    await tester.fling(find.byType(ListView), const Offset(0, 300), 1000);
    await tester.pumpAndSettle();

    expect(refreshed, isTrue);
  });

  testWidgets('before the app has its own model, planning says "Learning"', (
    tester,
  ) async {
    await _pump(
      tester,
      profile: _profile(),
      modelStatus: const MlStatusDto(
        modelSource: 'fallback',
        resolvedTasks: 3,
        minSamples: 50,
      ),
    );
    await _reveal(tester, find.text('Learning'));

    expect(find.textContaining('After 50 finished'), findsOneWidget);
    expect(find.text('3 so far'), findsOneWidget);
    expect(find.text('50'), findsOneWidget);
  });

  testWidgets('a personal model is named, with its training size', (
    tester,
  ) async {
    await _pump(
      tester,
      profile: _profile(),
      modelStatus: const MlStatusDto(
        modelSource: 'personal',
        resolvedTasks: 64,
        minSamples: 50,
        trainedOnSamples: 60,
      ),
    );
    await _reveal(tester, find.textContaining('trained on 60'));

    expect(find.textContaining('trained on 60 finished'), findsOneWidget);
  });

  testWidgets('no status, no planning card', (tester) async {
    await _pump(tester, profile: _profile());
    expect(find.text('Planning'), findsNothing);
  });
}
